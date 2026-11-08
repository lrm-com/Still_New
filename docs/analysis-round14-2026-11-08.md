# 第十四轮分析（2026-11-08）：全屏歌词布局 / 桌面歌词悬停 / 版本号 / GPU 占用 / 设置页分栏

> **本轮只分析，不改代码。** 文中标注「代码确认」的结论来自逐行读源码；标注「推测」的需要你在 Windows 上用 DevTools 或任务管理器复核一次。
> 参照物：`jayfunc/BetterLyrics`（dev 分支）、`SPlayer-Dev/SPlayer`（dev 分支）的真实源码，不是凭印象。

---

## 0. 结论速览

| # | 你提的问题 | 根因（一句话） | 优先级 | 主要落点 |
|---|---|---|---|---|
| 1 | 全屏歌词布局不如 BetterLyrics；上下留白割裂 | ① 用 `SingleChildScrollView` 的 **441px 顶部 padding** 冒充「焦点行锚点」；② 模糊只在 `distance<=1` 且固定 0.85px，不是 BetterLyrics 的「距离比例 × 最大 5px」；③ 没有边缘羽化、没有间奏指示 | P1 | `lyrics_view.dart` |
| 2 | 桌面歌词解锁后悬停应有淡淡背景 | 现在只有「解锁后 3 秒自动展示一次」或「鼠标进入」才显示**整窗 42% 黑 + 18px 背板模糊**的面板；鼠标移入移出与锁定态耦合，且没有「悬停即淡入、1s 无移动即淡出」的状态机 | P1 | `desktop_lyrics_window.dart` |
| 3 | 版本号 → `v1.1.0-dev.1` | `kAppVersion` / `pubspec` / Windows 资源 / README 四处硬编码 | P0（5 分钟） | 见 §3 |
| 4 | 全屏歌词 GPU 50%（纯色）/ 80%（渐变、封面） | **整窗每帧重绘**：全屏频谱 60Hz `setState` 没有任何 `RepaintBoundary` 拦住，离它最近的边界是 `RenderView` → 整个 8.3M 像素的窗口（含背景、列表页、底栏）每帧重新录制 + 重新栅格化；封面样式再叠一次**全屏分辨率**高斯模糊 | P0 | `shell.dart` / `spectrum.dart` / `fullscreen_lyrics.dart` |
| 5 | 全屏后切其他页面也 70% | ① 同 #4 的整窗重绘（此时频谱仍在新窗口上跑）；② 全屏覆盖层打开时**下层库页面仍然每帧在画**（Stack 不做遮挡剔除）；③ 页面切换 220ms 全内容区 `FadeTransition` = 全区域 `saveLayer` | P0 | `shell.dart:118-241` |
| 6 | 设置页分栏要像截图 | 现在是 4 行「纯文字」列表；截图是「图标在上 + 文字在下 + 选中态胶囊只包图标」的竖向 rail | P2 | `settings_page.dart:44-105` |

---

## 1. 全屏歌词布局（对照 BetterLyrics）

### 1.1 逐项对照

| 维度 | BetterLyrics（源码） | 本项目（现状） | 差距 |
|---|---|---|---|
| 焦点行定位 | `CalculateTargetScrollOffset = -currentLine.Center.Y`，整个画布平移（`HorizontalLyricsLayoutStrategy.cs`）；锚点比例 `PlayingLineTopOffset` % | `topSpacer = vh * alignment` 塞进滚动内容里（`lyrics_view.dart:302-307`），再用 `animateTo` 滚过去 | 数学等价，但**留白归属不同**：我们在内容里放了空白，BetterLyrics 是画布在动 |
| 上下留白 | 无 padding；用「边缘羽化」把超出可视区的行淡掉（`EdgeFadeMaskRenderer`，`IsEdgeFeatheringEnabled`） | 顶部 `vh*0.5`、底部 `clamp(160,520)` 的**真空 padding** + 上下硬切 | 这就是「割裂」的来源，见 §1.2 |
| 非当前行模糊 | `blur = 5 * distanceFactor`，`distanceFactor = clamp(该行与锚点的像素距离 / spaceBefore-After, 0, 1)`，全可见行都算；模糊量随滚动用**同一条 transition（duration+delay）**过渡 | 只有 `distance<=1` 的两行，固定 `0.85 * intensity`（`lyrics_view.dart:456-465`），换行瞬间硬跳 | 观感几乎看不出模糊；也没有「随滚动渐入渐出」 |
| 非当前行缩放 | `scale = 1 - distanceFactor*(1-0.75)`（默认 0.75→1.0），按行 stagger 延迟（Apple Music 式指数延迟，`LyricsAnimator.cs`） | 按**整数行号** `1 - distance*0.02`，最多缩 6%，420ms 同时开始 | 没有波次感；幅度过小 |
| 非当前行透明度 | `CalculateTargetOpacity(base, playing, distanceFactor, …)`，按距离比例 | 按整数行号线性 `drop = distance*(0.06+0.08*intensity)`，再 `clamp(0.24,0.86)`（`lyrics_view.dart:440-455`） | 可用，但和模糊/缩放用的是两套距离度量，三者不同步 |
| 逐字 | `WordByWordEffectMode = Auto/Never/Always`；Auto 只在「有真实音节时间」时启用；逐音节 `ProgressPlayed`（`BaseRenderLyricsChar`），可选 glow/scale/float 三种逐字特效，且特效带 in/out keyframe | `LyricWordAnimation.auto/off`；`ComputeWordSweepProgress` 硬边裁剪，`glow` 固定开（`karaoke_text.dart:466-487`） | 缺 `Always`（无逐字源也能按行内等分扫动）；glow 无 keyframe，淡入淡出靠 clip 硬切 |
| 字号 | `LyricsLayoutHelper`：宽度 300→14 字/行、>1000→30 字/行；高度按 5 行可见；夹 14–80px | `(vh/800).clamp(0.72,1.18) * 48px`（`lyrics_view.dart:276-290`），宽 860 固定 | 大窗口时字偏小、单行信息量偏少（4K 全屏只有 860px 歌词列） |
| 间奏/前奏 | `LyricsGapHelper.FindGaps` + `UpdateGapIndicator`：无歌词间隙显示指示器 | 无（只有桌面歌词的「前奏显示歌名」） | 空白时间轴上什么都没有 |
| 行距 | `LyricsLineOverallSpacingFactor` 可调 | 固定 `Padding(vertical: 3)` + `height: 1.26` | 不可调 |

### 1.2 「上下留白」精确成因（代码确认）

`lyrics_view.dart:302-339`：

```dart
final topSpacer = widget.compact ? 80.0 : (vh * alignment).clamp(0.0, vh);
final bottomSpacer = widget.compact ? 100.0 : (vh * (1.0 - alignment) * 0.78).clamp(160.0, 520.0);
...
padding: EdgeInsets.fromLTRB(sidePad, topSpacer, sidePad, bottomSpacer),
```

- 默认 `lyricScrollPosition = 0.5`（`settings_service.dart:81`）。
- 1080p 最大化、底栏 94、标题栏 64 时歌词区 `vh ≈ 882`，于是 **顶部 441px、底部 344px 全是 `Padding`**。
- 歌曲第一句：歌词行只有 1 行，上面 441px 真空 → 视觉上「歌词被切在屏幕中间」，这就是你说的割裂。
- 歌曲最后一句同理，底部最大 520px 真空。
- 中间段看起来正常，是因为真空被前面的行填满了——所以问题**只在首尾和短歌词时最明显**。

BetterLyrics 不做 padding，画布整体平移；超出边界的确也是空的，但他们用「边缘羽化」把这层空白变成渐隐，并且在真正无词的时间段显示间奏指示器，所以不会读成"空洞"。

### 1.3 建议的新布局模型

**做法 A（推荐）：「无 padding + 边界吸附 + 边缘羽化」**

```
滚动物理（普通 ScrollView，0 padding）
offset = clamp(activeRowCenter - anchorY, 0, maxScrollExtent)
```

- 首句：`activeRowCenter - anchorY < 0` → 吸附到 0，首句贴着区域顶部（不再有 441px 空），后面几行继续往下排。
- 尾句：吸附到 `maxScrollExtent`，最后一行贴底。
- 中段：和现在完全一致，焦点行停在 `lyricScrollPosition`。
- 代价：首尾几句**不再严格停在锚点**。这与 BetterLyrics 不同，但正是你要的「不留白」。可用开关 `lyricAnchorClamp`（默认开）保留两种口味。

**做法 B：保留 padding，只做边缘羽化**（改动最小，但真空仍在，只是软化成渐变）。

我的建议：**A + 边缘羽化 + 可选行距**。

**边缘羽化实现（Flutter）**

- `ShaderMask` + 垂直 `LinearGradient(transparent → white → white → transparent)`，上下各 `feather% × height`（默认 10%，范围 0–25%）。成本是歌词区一次 `saveLayer` + blend；相比现在整窗重绘，这个代价可以接受，并给开关。
- 若某台机器仍然吃不消，降级方案（0 成本）：在歌词上下各叠一条 `surface` 色的透明渐变条（`IgnorePointer` + `DecoratedBox`），视觉近似「溶解进背景」。

**间奏指示器（BetterLyrics `LyricsGapHelper` 移植）**

- 在 `LyricSource` 上预算一次 `gaps`（`(startMs,endMs,prevIndex,nextIndex)`，过滤 < 4s 的短间隙）。
- 当 `position` 落在 gap 内且该 gap 有前后句时：把焦点行位置显示为一个三点呼吸指示器（`· · ·`，600ms 透明度呼吸），不再滚到任何一句；gap 结束后正常吸附。
- 好处：前奏/长间奏期间不再是「一片空白 + 上一句残留在屏幕外」。

### 1.4 模糊：改成「距离比例」而不是「相邻两行」

代码确认现状（`lyrics_view.dart:456-465`）：

```dart
final blurSigma = (!active && !widget.browsing && widget.autoBlur &&
        intensity > 0.05 && widget.distance <= 1)
    ? 0.85 * intensity
    : 0.0;
```

- 最大 0.85px，在 40px 字号上几乎不可见；而 `distance>=2` 立刻归零，切换时是**硬跳**。
- BetterLyrics：`5px * distanceFactor`，并且 `distanceFactor` 是**像素距离**比例，所以滚动过程中是连续变化的。

建议：

1. `distanceFactor` 由「行中心到锚点的像素距离 / (上下可用空间)」算，clamp 0..1。
2. `sigma = maxBlur(2.5~5，随动效强度) * distanceFactor`，只对 `distanceFactor > 0.02` 的行启用。
3. 用 `TweenAnimationBuilder<double>` 让 sigma 跟滚动同一条 450ms 曲线走；超时/暂停时不动画（避免每帧新建 filter）。
4. 仍然只在「可见 + 距锚点 ≤ 3 行」的行上应用（`ImageFiltered` 每次都要 `saveLayer`，行数必须封顶）。

> 注意：`ImageFiltered` 的 sigma 变化会让该行的位图缓存失效，所以**不要**把它包在 `AnimatedScale` 里（现有注释已经踩过这个坑，保留）。

### 1.5 逐字逻辑

现状可用，需补三点：

1. **`Always` 模式**：没有真实逐字时间时，把整行文本按「行时长 ÷ 字符数」等分合成 `LyricWord`，仍然给扫动。BetterLyrics 的 `WordByWordEffectMode.Always` 就是这个语义。你现在的 `自动/关闭` 里，「自动」实际上等价于 `Auto`，缺 `Always`。
2. **配色**：当前 `played = onSurface`、`pending = onSurface@30%`（`lyrics_view.dart:495-500`）；BetterLyrics 用「已播放/未播放/非当前行」三种颜色。建议在设置里加「歌词已唱色 / 未唱色」（默认跟随主题：`onSurface` / `onSurface@45%`），并把当前行的未唱色从 30% 提到 45%，避免"整行发灰"。
3. **glow 的 keyframe**：现在是「未唱完的词整块加 blur 14 阴影」，唱完立刻变纯色；建议给正在唱的那个词做 120ms 的阴影淡入/淡出（`CustomPainter` 里按 `t` 插值 `glowOpacity`），而不是二值。

另外两个已知小问题（顺带修）：

- `KaraokeText` 每词一个 `TextPainter`，词与词之间没有 kerning；对中文无影响，英文长词会出现「每个词单独排版」的缝隙。可在 `_KaraokeLayout.build` 里对同一行内相邻的拉丁词做一次合并测量，再按比例切分。
- 译文用 `AnimatedAlign(heightFactor)` 展开，当前行变高会导致整表滚动位置抖动 1 帧；建议把译文高度并入行高计算后一次性提交。

### 1.6 顺带建议（BetterLyrics 有、你没有）

| 设置项 | 说明 | 默认 |
|---|---|---|
| 边缘羽化 | 0–25% 歌词区高度 | 10% |
| 边界吸附 | 首尾句不留白（§1.3 做法 A） | 开 |
| 歌词行间距 | 0–40px | 6 |
| 间奏指示 | 长间奏显示呼吸圆点 | 开 |
| 逐字模式 | 自动 / 始终 / 关闭 | 自动 |
| 已唱/未唱颜色 | 拾色器 | 跟随主题 |

---

## 2. 桌面歌词：解锁后悬停的淡背景（对照 SPlayer）

### 2.1 现状（代码确认）

- `desktop_lyrics_window.dart:308`：`_chromeVisible = _chrome || (_revealing && !_locked)`。
- `:669`：`showPanel = (_chromeVisible && !_locked) || _opaque`。
- `:690-730`：面板 = `ClipRRect` + **`BackdropFilter(sigma: 18)`** + `AnimatedContainer`（`_kPanelBase` @ `_panelOpacity` 默认 0.42 + 白色 16% 描边），180ms。
- 鼠标：`MouseRegion(onEnter/onHover: _poke)` → `_chrome = true`；`onExit: _hideChrome`。锁定态另有 160ms 的 `screenRetriever` 轮询（`:576`）。
- 也就是说：**解锁后鼠标进入 = 整个 760px 宽面板变暗 + 背板 18px 模糊**；鼠标一离开就整块消失；而「3 秒自动展示」又让它自己闪一下。

问题：

1. 这不是「淡淡的背景」，是**整窗玻璃面板**。
2. `BackdropFilter` 在透明、置顶、无边框的子窗口上，等于每帧对**桌面**做一次全窗模糊（即使 `sigma: 0` 也仍然建层）。这是子进程 GPU 的最大单点。
3. 悬停状态和「工具条可见」「锁定」三个概念耦合在一个 `_chrome` 里。

### 2.2 SPlayer 的真实实现（`src/views/DesktopLyric/index.vue`）

```scss
.desktop-lyric{ padding:12px; border-radius:12px; background-color:transparent;
                transition: background-color .3s; }
.desktop-lyric.hovered:not(.locked){ background-color: rgba(0,0,0,.6); }  // 整窗淡背景
.header .song-name,.menu-btn{ opacity:0; transition:opacity .3s; }        // 工具条随悬停淡入
```

```ts
const isHovered = ref(false);
const { start } = useTimeoutFn(() => isHovered.value = false, 1000); // 1s 无移动即淡出
const handleMouseMove = () => { isHovered.value = true; start(); };  // 锁定/解锁都响应
const handleMouseLeave = () => isHovered.value = false;
```

要点：
- 背景是**纯色淡背景**（无 `backdrop-filter`），0.3s 过渡；
- 悬停靠 `mousemove` + **1 秒空闲超时**，不是 `mouseenter` 一次性；
- 锁定时同样响应 hover，但只有解锁按钮可点（`pointer-events` 只放开锁按钮）；
- 工具条和背景是同一套 hover 状态，一起淡入。

### 2.3 建议改法

拆成三个正交状态，替换 `_chrome`：

```
_hovering    // 鼠标是否在窗口内（mousemove 续期，1s 空闲超时 + onExit 立即清）
_chrome      // 顶栏工具条是否显示（= _hovering || _revealing || _opaque）
_panelBg     // 歌词背景是否显示（= _hovering && !_locked  →  "淡淡的背景"）
```

具体参数（建议默认）：

| 项 | 值 |
|---|---|
| 背景色 | 深色 `Color(0xFF0A0D16).withOpacity(0.30)`（可在设置 0–100% 调，默认 30%）<br>浅色主题用 `Color(0xFFF6F8FF).withOpacity(0.35)` |
| 圆角 | 12（现在 18，偏大） |
| 描边 | `Colors.white.withOpacity(0.10)`，1px，仅 hover 时 |
| 过渡 | `AnimatedContainer 250ms easeOut` |
| 背板模糊 | **默认关闭**，保留设置项 `desktopLyricBackdropBlur`（0–24px，默认 0） |
| 空闲超时 | 1000ms（与 SPlayer 一致），`onExit` 立即清 |
| 锁定态 | 不显示面板；仅解锁按钮 + 顶栏在 hover 时出现（保持现有穿透挖洞逻辑） |

这样：

- 未锁定 + 鼠标悬停 → 淡淡的、圆角的小背景 + 顶栏，鼠标离开 1s 后淡出；
- 已锁定 + 鼠标悬停 → 仍然只在顶栏区域挖洞，桌面背景不变；
- 去掉 `BackdropFilter` 后子进程的每帧全窗模糊也一起消失。

> 附带：`_revealSeconds`（默认 3s）的「自动展示」建议保留，但改成只显示工具条、不显示背景，避免打开瞬间整块变暗。

---

## 3. 版本号 → `v1.1.0-dev.1`

需要改的地方（代码确认）：

| 文件 | 现状 | 目标 |
|---|---|---|
| `lib/main.dart:30` | `const String kAppVersion = '1.0.2';` | `'1.1.0-dev.1'` |
| `pubspec.yaml:4` | `version: 1.0.2+102` | `version: 1.1.0-dev.1+103`（Flutter 支持 prerelease + build） |
| `windows/runner/Runner.rc:66,72` | `1,0,2,0` / `"1.0.2"` | `1,1,0,1` / `"1.1.0-dev.1"`（`FILEVERSION` 只能是数字） |
| `README.md:1` | `# Still 1.0.2` | `# Still 1.1.0-dev.1` |
| `docs/branding.md:44-45`、`docs/alignment.md:21` | 说明性文字 | 顺手更新，避免文档自相矛盾 |

`kAppVersion` 已经是单一事实来源（标题栏 `shell.dart:312`、设置页 `settings_page.dart:522`、托盘 tooltip、窗口标题都读它），所以 Dart 侧只改一处。

注意：`window_manager` 的窗口标题用的是 `'$kAppName $kAppVersion'`（`main.dart:131`、`app.dart:137`），改完会显示 `Still 1.1.0-dev.1`；如果你希望标题栏显示 `v1.1.0-dev.1`（带 v），只在 UI 侧加 `v` 前缀，不要改常量本身。

---

## 4. GPU 占用（重点）

### 4.1 先排除掉"不是它"的

- **不是 mpv**：音频解码/FFT 走 CPU，且 `showSpectrum` 只在全屏和 EQ 弹层里画。
- **不是字体**：字形缓存命中后是纹理采样。
- **不是 `AnimatedOpacity` 常驻层**：`Opacity(1)` 不建层（Flutter 有快路径）。
- **不是"窗口透明"唯一责任**：`WindowOptions(backgroundColor: Colors.transparent)`（`main.dart:133`）会让 DWM 走逐像素 alpha，但 Flutter 每帧画满不透明 `Scaffold`，影响有限——**列为本轮验证项 C**，不是主因。

### 4.2 逐帧成本模型（代码确认 + 估算）

窗口 4K 最大化 = 3840×2160 ≈ **8.3M 像素**；60fps → **约 5 亿像素/秒**。

现在每帧被重绘的东西（`shell.dart:110-241` 的根 `Stack`，4 个子层都没有 `RepaintBoundary`）：

1. 主内容：侧栏 + 当前页面（列表/网格 + 几十张封面 `Image.file`）
2. 全屏歌词：背景（纯色 / 3 段渐变 / 封面图 + 全屏高斯模糊）+ 歌词区（滚动列表 + 逐字 `CustomPaint`）+ HUD
3. 底栏（`BottomBar` + 进度条 + 时间标签）
4. 共享封面（阴影 + `ClipRRect` + 图片）

触发重绘的"每帧/每 100ms"源：

| 源 | 频率 | 代码 | 有没有 RepaintBoundary 拦住 |
|---|---|---|---|
| 全屏 `SpectrumView` | **60Hz**（`setState` 全量） | `spectrum.dart:83-105`，`fullscreen_lyrics.dart:183-206` | ❌ → 逃到 `RenderView` |
| 底栏 `_FooterProgress`（`StillSlider`） | 每个 position 回调（约 10Hz） | `bottom_bar.dart:106-127` | ❌ |
| 底栏 `_PositionLabel`（`Text`） | 约 10Hz | `bottom_bar.dart:264-281` | ❌ |
| 歌词逐字 `CustomPaint` | 60Hz | `lyrics_view.dart:487-510` | ✅ 行级边界，但**外层**整块歌词区没有 |
| 歌词滚动动画 | 450ms/次 | `lyrics_view.dart:190-200` | ❌（整块 `AnimatedPositioned` 内容） |
| 设置页/库页的滚动、hover | 交互时 | 各页 | ❌ |

**结论（代码确认的机制）**：Flutter 只把「离脏节点最近的 `RepaintBoundary` 祖先」以上的内容重新录制。本工程只有 6 处 `RepaintBoundary`（`grep` 结果），根 `Stack` 的 4 个子层一个都没有 → 任何一个 60Hz/10Hz 源脏了，**整个窗口重新录制 + 重新栅格化**。

这正好解释你给的数字：

| 背景样式 | 每帧多出来的一次全窗绘制 | 实测占用 | 解释 |
|---|---|---|---|
| 纯色 | 铺满 8.3M px 的 `Container` + 全窗文字/图片重采样 | 50% | 纯 fill-rate + 采样 |
| 柔和渐变 | 上面 + 全屏 3-stop 线性渐变（逐像素插值 + dither） | 80% | 渐变着色器在 4K 上很贵 |
| 封面氛围 | 上面 + **全屏分辨率** `ImageFilter.blur(σ=14)` | 80% | 可分离高斯在 8.3M px 上跑多 pass |

封面样式的坑（`fullscreen_lyrics.dart:339-356`）：虽然解码时把封面 `ResizeImage(width: 160)` 降采样了，但 `ImageFiltered` 包在**按 `BoxFit.cover` 铺满全屏的 `Image` 外面**——模糊是在**上采样后的全屏图层**上做的，降采样并没有省下模糊成本。这点是目前注释里的一个误解（注释写"像素量减少 99.7%，模糊质感完全一致且零掉帧"，零掉帧只在背景 layer 不被重绘时成立）。

### 4.3 根因排序

| 级别 | 根因 | 证据 | 影响 |
|---|---|---|---|
| P0-A | 根 `Stack` 四层无 `RepaintBoundary`，60Hz 频谱/10Hz 进度导致**整窗每帧重绘** | `shell.dart:118-241` + `spectrum.dart` + `bottom_bar.dart` | 纯色 50% 的主因；也解释「切页面 70%」 |
| P0-B | 封面背景用**运行时全屏高斯模糊** | `fullscreen_lyrics.dart:339-356` | 封面样式与渐变的 30% 差额 |
| P0-C | 全屏覆盖层打开时**下层内容仍在画** | `Stack` 无遮挡剔除，`if (np.isOpen)` 只是叠一层 | 全屏时任何页面动画/滚动都在加倍成本 |
| P1-D | 背景 `AnimatedSwitcher(500ms)` 换歌时同时画两层全屏背景（含模糊） | `fullscreen_lyrics.dart:83-99` | 换歌瞬间尖峰、动画掉帧 |
| P1-E | 隐藏的 HUD 里的 ticker 不停（`HudVisibility` 只改 `opacity`） | `hud_visibility.dart:16-21` | 底栏隐藏时频谱仍在 60Hz 跑 |
| P2-F | 页面切换 220ms `FadeTransition` = 整个内容区 `saveLayer` | `shell.dart:151-160` | 切页瞬间尖峰 |
| P2-G | 透明窗口背景（待验证） | `main.dart:145` | 可能有 5–15% 额外合成成本 |

### 4.4 修复方案与预期

1. **加粗粒度边界（P0-A）**

   ```dart
   Stack(children: [
     RepaintBoundary(child: Offstage(offstage: np.isOpen,
         child: TickerMode(enabled: !np.isOpen, child: shellContent))),
     if (np.isOpen) RepaintBoundary(child: FullscreenLyrics()),
     RepaintBoundary(child: BottomBar()),
     RepaintBoundary(child: CoverLayer()),
   ])
   ```

   预期：整窗重绘 → **只剩被脏掉的那一层**。

2. **频谱/进度自己封边界（P0-A）**

   - `SpectrumView` 内部 `CustomPaint` 包 `RepaintBoundary`；
   - `_FooterProgress`、`_PositionLabel` 各自包 `RepaintBoundary`；
   - `HudVisibility` 里给 child 套 `TickerMode(enabled: visible)`，HUD 隐藏时直接停表。

3. **背景预烘焙（P0-B）**

   不再运行时 `ImageFiltered`。改为：解码到 48–64px → 一次性在离屏 `ui.Image` 上做高斯（`PictureRecorder` + `Paint()..imageFilter`）→ `RawImage(fit: cover, filterQuality: high)` 放大。缓存 key = `(path, size, sigma)`，容量 3。

   预期：封面样式从 80% → 15–25%，且模糊量可以真正调大（现在 14σ 是因为不敢加）。

4. **全屏时把下层关掉（P0-C）**：`Offstage` + `TickerMode`（见 1），库页不再参与绘制，切页动画也停了。

5. **背景切换不再交叉淡入（P1-D）**：`AnimatedSwitcher` → 保留旧图，新图 `fadeIn` 单层（或直接 `gaplessPlayback` 的 `Image` + 200ms 遮罩）；若保留 `AnimatedSwitcher`，把 `layoutBuilder` 换成 `Stack` 且 **只对新层做 opacity**。

6. **验证项 C（P2-G）**：把 `backgroundColor: Colors.transparent` 改成 `scheme.surface` 试一次；若无回归（圆角/阴影窗口），保留不透明。

**预期总量（4K 最大化，估算）**

| 场景 | 现在 | 改后 |
|---|---|---|
| 纯歌词 + 纯色背景 | 50% | 8–15% |
| 纯歌词 + 柔和渐变 | 80% | 12–20% |
| 纯歌词 + 封面氛围 | 80% | 15–25% |
| 全屏时切换页面 | 70% | ≈ 0（下层不画） |

### 4.5 怎么证明（本机 5 分钟）

1. Debug 构建里临时打开：

   ```dart
   debugRepaintRainbowEnabled = true;        // 每帧重绘的区域会闪色
   debugProfilePaintsEnabled = true;         // DevTools → Performance 里能看到 paint 次数
   ```

   预期：现在**整个窗口**每帧闪色；改后只有歌词行/进度条局部闪。
2. `SchedulerBinding.instance.addTimingsCallback` 打 `buildDuration` / `rasterDuration` 的 p50/p95，播放中采样 30s。
3. 任务管理器 → 性能 → GPU → 看「3D」曲线：改前应能看到 60Hz 的规律锯齿，改后应降到个位数。

---

## 5. 设置页分栏（按截图）

### 5.1 截图拆解

- 纵向 rail，深色（`surfaceContainerHigh` 系），大圆角（≈20），宽约 180（与现在一致）。
- **每个 item = 图标在上、文字在下**，整体居中成一列；
- 选中项：**只有图标外面套了一个胶囊**（宽 ≈ 84、高 ≈ 56、圆角 ≈ 18、`secondaryContainer`），文字在胶囊下方，颜色不变；
- 未选中：图标 `onSurfaceVariant`，文字同样在下方（13px）；
- item 之间约 24px 间距，rail 上下 padding ≈ 12；
- 标题「设置」是页面级大标题（现有 `PageHeader` 已提供）。

### 5.2 现状差异（`settings_page.dart:28-105`）

```dart
static const _tabs = ['个性化', '歌词设置', '音频', '关于'];
```

- 只有文字，没有图标；
- 每行是「整行胶囊」高亮（`secondaryContainer` 铺满 148×40）；
- 8px 内边距 + 4px 行距，看起来像"表单"而不是"分栏"。

### 5.3 规格 + 骨架

| 元素 | 规格 |
|---|---|
| rail | 180 宽 / `surfaceContainerHigh@0.6` / 圆角 20 / padding 12 |
| item | 76×84（图标胶囊 68×56 + 6 间距 + 文字 13px） |
| 选中胶囊 | `secondaryContainer`，圆角 18，1px `primary@0.18` 描边 |
| 图标 | 26px；选中 `onSecondaryContainer`，未选 `onSurfaceVariant` |
| 文字 | 13px，选中 `onSecondaryContainer` w600，未选 `onSurfaceVariant` w500 |
| 动效 | `AnimatedContainer 180ms easeOut`（胶囊）+ 图标 `AnimatedSwitcher` 不变（保持 4 个 tab 的图标稳定） |
| 图标建议 | 个性化 `palette_outlined`、歌词 `queue_music_rounded` / `lyrics_outlined`、音频 `graphic_eq_rounded`、关于 `info_outline_rounded` |

```dart
class _SettingsRail extends StatelessWidget {
  // items: (label, icon)
  // Column(children: [for i → _RailItem(selected: _tab==i, icon, label, onTap)])
}

class _RailItem extends StatelessWidget {
  // AnimatedContainer(250ms, width:76, height:84,
  //   child: Column(mainAxisSize.min, children:[
  //     AnimatedContainer(180ms, width:68, height:56, radius:18,
  //        color: selected ? secondaryContainer : transparent,
  //        child: Icon(icon, 26, color: ...)),
  //     SizedBox(6), Text(label, 13, ...),
  //   ]))
}
```

注意：截图里只有 3 个 tab（个性化 / 歌词 / 关于），本项目多一个「音频」（EQ + 频谱，历史文档标注为「用户明确追加」）。按截图风格排 4 个即可，不需要删。

---

## 6. 实施顺序

| 批次 | 内容 | 文件 | 风险 |
|---|---|---|---|
| **P0-1** | 版本号 ×4 | `main.dart` / `pubspec.yaml` / `Runner.rc` / `README.md` | 无 |
| **P0-2** | 粗粒度 `RepaintBoundary` + `Offstage/TickerMode` + 频谱/进度自封边界 + `HudVisibility` 停表 | `shell.dart`、`spectrum.dart`、`bottom_bar.dart`、`hud_visibility.dart` | 中：`Offstage` 会影响全屏时下层的焦点/滚动位置恢复，需要回归「开→关→滚动位置仍在」 |
| **P0-3** | 背景预烘焙（去运行时模糊） | 新增 `ui/now_playing/cover_blur.dart`，改 `fullscreen_lyrics.dart` | 中：需要处理解码失败/换歌竞态/缓存释放 |
| **P1-4** | 歌词布局：0 padding + 边界吸附 + 边缘羽化 + 行距 + 距离比例模糊 | `lyrics_view.dart`（+ `settings_service` 新键） | 中高：滚动/`browsing` 恢复要一起改 |
| **P1-5** | 间奏指示器 | `lyrics_view.dart` + `models.dart`（gap 计算） | 低 |
| **P1-6** | 逐字 `Always` + 颜色设置 + glow keyframe | `karaoke_text.dart`、`settings_page.dart`、`settings_service.dart` | 低 |
| **P1-7** | 桌面歌词悬停状态机 + 去 BackdropFilter + 透明度设置 | `desktop_lyrics_window.dart`（+ 主进程 style IPC） | 中：锁定/穿透/挖洞逻辑要一起回归 |
| **P2-8** | 设置页竖向图标 rail | `settings_page.dart` | 低 |
| **P2-9** | 换歌背景切换单层化；透明窗口验证 | `fullscreen_lyrics.dart` / `main.dart` | 低 |

每批完成后建议的验收：`python3 tools/check.py` + 上述 §4.5 的采样，Windows 上肉眼回归一次开合/换歌/切页。

---

## 7. 需要你拍板的 3 个点

1. **首尾句要不要"吸附"**（§1.3 做法 A）：接受「第一句不再停在中线、而是贴到区域顶部」来换取完全无留白？还是只做羽化、保留 padding？
2. **边缘羽化实现**：`ShaderMask`（正确但有 1 次歌词区 `saveLayer` 成本）还是两条渐变遮罩条（0 成本、观感略逊）？我倾向默认 `ShaderMask` + 开关。
3. **桌面歌词悬停背景**：默认 30% 深色 + 圆角 12、**默认关闭背板模糊**，行不行？还是你想保留一点玻璃模糊（8–12px）？

---

## 附：参照源码位置

- BetterLyrics
  - `BetterLyrics.Core/Helpers/Lyrics/LyricsAnimator.cs`（blur=5×distanceFactor、逐行 transition、逐音节动画）
  - `BetterLyrics.Core/Helpers/Lyrics/LyricsLayoutHelper.cs`（字号/行数/比例）
  - `BetterLyrics.Core/Helpers/Lyrics/LyricsGapHelper.cs`（间奏间隙识别）
  - `BetterLyrics.Core/Enums/WordByWordEffectMode.cs`（Auto/Never/Always）
  - `BetterLyrics.WinUI3/Helpers/Lyrics/LyricsLayoutStrategy/*`（画布平移 + 可见行范围）
  - `BetterLyrics.WinUI3/Renderer/EdgeFadeMaskRenderer.cs`（四边羽化百分比）
- SPlayer
  - `src/views/DesktopLyric/index.vue`（hover 状态机 + `background-color: rgba(0,0,0,.6)` + 0.3s 过渡）

---

## 8. 本版实现记录（v1.1.0-dev.1）

### 8.1 三个待拍板点的处理

| 问题 | 结论 | 对应开关 |
| --- | --- | --- |
| 首尾句是否吸附 | **做吸附**：默认开启，`top/bottomSpacer` 直接归零，用 `_scrollTo` 的 `clamp(min,max)` 让首句贴顶、末句贴底 | 设置 → 歌词 →「首尾边界吸附」(`lyricAnchorClamp`) |
| 边缘羽化实现 | `ShaderMask`（`BlendMode.dstIn`，四段 stop）**默认 10%**；关掉即完全不建层 | 「上下边缘羽化」(`lyricEdgeFeather`) |
| 桌面歌词悬停背景 | 默认 32% 深底 + 圆角 12 + `white@0.10` 描边，**背板模糊默认关闭**（0），需要玻璃感再开 | 「悬停背景不透明度」/「悬停背板模糊」 |

### 8.2 逐字（BetterLyrics `WordByWordEffectMode`）

- `LyricWordAnimation` 追加 `always`（**必须追加在末尾**，历史版本按 `index` 持久化）。
- 普通 LRC + `always`：`KaraokeText.synthesizeWords()` 按「行时长 ÷ 字符数」均分，
  CJK 按字、拉丁按字形簇（`package:characters`）；行尾时间缺失时按 4s 兜底。
- 全屏歌词与桌面歌词共用同一套合成逻辑。

### 8.3 GPU（对应第 4、5 条反馈）

1. **封面背景模糊改为离屏烘焙**（`lib/ui/now_playing/cover_blur.dart`）：
   解码即缩到 128px（`targetWidth`）→ 在 `PictureRecorder` 里跑一次 `ImageFilter.blur` →
   渲染期只有一次双线性放大。**运行时不再有全窗口径的高斯**，`RepaintBoundary` 也不会
   因为歌词滚动而被连带重算。缓存 4 张，换歌只多一次几毫秒的离屏绘制。
2. **隐藏的页面栈不再绘制**：`shell.dart` 主内容改为
   `RepaintBoundary → TickerMode(!isOpen) → Offstage(isOpen)`，全屏歌词打开时上面
   768px 宽的主内容既不布局也不画，页面自己的 Ticker 一起停掉。
3. **每个高频组件自成一层**：封面背景、全屏覆盖层、底栏、共享封面、进度条、
   时间标签、频谱 `CustomPaint`、每一行歌词都是 `RepaintBoundary`。
4. **HUD / 频谱隐藏即停表**：`HudVisibility` 内加 `TickerMode(enabled: visible)`。
5. **逐行模糊收窄**：只有离焦点行 `distance <= 3` 且 `sigma > 0.12` 才建
   `ImageFiltered`；模糊行同时跳过 `AnimatedScale`（避免每帧重采样），
   sigma 用 320ms `TweenAnimationBuilder` 过渡。
6. **逐字辉光改为 keyframe**：`saveLayer` 只覆盖单个词，`glowAlpha` 在 0→25% / 75%→100%
   之间淡入淡出，`<= 0.02` 直接不画。

### 8.4 桌面歌词（第 2 条：参考 SPlayer）

- 状态机从「`_chrome` 布尔」换成 `_hovering` + 1s 空闲 `Timer`：
  鼠标移动即显示「淡背景 + 顶栏」，静止 1 秒或离开就淡出（`_kHoverIdle`）。
- 底板：圆角 18→12、`_kPanelBase.withOpacity(0.32)`、`white@0.10` 描边、250ms 过渡。
- 锁定态不显示底板，只保留「悬停挖洞露出解锁按钮」的原有行为。
- `BackdropFilter` 只在 `desktopLyricBackdropBlur > 0.05` 时才挂载（透明置顶窗口里
  它是每帧一次全窗桌面模糊，默认必须关）。

### 8.5 设置页（第 6 条）

左侧分栏改为「图标在上、文字在下」的竖向 rail（180px、`surfaceContainerHigh@0.6`、
圆角 20、选中项 68×56 胶囊 + 文字加粗），标签「歌词设置」精简为「歌词」。

### 8.6 版本号（第 3 条）

`1.1.0-dev.1` 已同步到：`pubspec.yaml`(`1.1.0-dev.1+103`)、`lib/main.dart`(`kAppVersion`)、
`windows/runner/Runner.rc`(`1,1,0,1` + 字符串)、`windows/runner/main.cpp`(窗口标题)、
`README.md`、`docs/branding.md`、`docs/alignment.md`。

### 8.7 本地必须补跑

沙箱内没有 Flutter/Dart SDK，本次只做了 `python3 tools/check.py` 静态自检与人工走查。
请在本地执行：

```bash
dart format lib test        # 本次改动有几处缩进是手写的
flutter analyze
flutter test
flutter build windows --release
```

重点回归：全屏歌词首尾句贴边、逐字 `始终` 模式、间奏圆点、桌面歌词悬停 1s 淡出、
设置页 rail 选中态、以及任务管理器里「进/出全屏」与「切换页面」的 GPU 占用。

---

## 9. 回归事故复盘（v1.1.0-dev.1 打开即卡死 → v1.1.0-dev.2 修复）

### 9.1 现象

窗口能出来、有圆角、无标题栏、整屏一块均匀的暗褐底、正中间一个大号音符，**点什么都没反应**。

### 9.2 根因（代码确认 + 截图像素取证）

本版为了降低 GPU 占用，在 `shell.dart` 的根 `Stack` 里给四层各自加了 `RepaintBoundary`：

```dart
Stack(children: [
  Positioned.fill(child: RepaintBoundary(child: Offstage(child: …主内容…))),
  RepaintBoundary(child: FullscreenLyrics()),
  Positioned(child: RepaintBoundary(child: BottomBar())),
  const RepaintBoundary(                     // ← 致命
    child: CoverLayer(key: ValueKey('shared-cover')),
  ),
])
```

而 `CoverLayer` 的 `build` 最终产出的是 **`Positioned(...)`**（`cover_layer.dart:203`）。
`Positioned` 是 `ParentDataWidget<StackParentData>`，**必须直接是 Stack 的子节点**。
中间夹一个 `RepaintBoundary`（`RenderObjectWidget`）之后：

* `Positioned` 的 `ParentDataElement` 会沿**子树向下**找最近的 RenderObject 去写
  `StackParentData`（`ParentDataElement._applyParentData` → `renderObjectAttachingChild`），
  而它找到的是 `MouseRegion` 的 `RenderMouseRegion`（更上面一层已被 `RepaintBoundary` 截断）；
* `RenderStack` 真正布局的直接子节点是 `RenderRepaintBoundary`，它的父数据**从没被写过**，
  于是 `StackParentData.isPositioned == false`（`stack.dart:242`：`left/top/right/bottom/width/height`
  全为 null）；
* 结果：按「非 positioned 子节点」布局 —— `StackFit.loose` 的 `BoxConstraints()`（0..窗口尺寸）
  一路透传下去。`_Placeholder` 是 `Container(alignment: center)`，`Align` 在**有界**约束下
  直接撑满 `constraints.biggest` → 占位块铺满整个窗口；
* 图标尺寸 `(c.maxWidth * 0.42).clamp(16, 120)` 里 `c.maxWidth` 变成窗口宽 →
  恒等于 **120 上限**，正是截图里那个大音符；
* 它还是 `Stack` 的**最后一层**，所以把侧栏 / 标题栏 / 底栏全部盖住；
  `GestureDetector` 一并铺满 → 吃掉所有点击。点下去其实会调 `np.open()`，
  但歌词覆盖层在它**下面**（第 2 层 vs 第 4 层），所以依然什么都看不见 ——
  「完全不动」由此而来。

**为什么没有红屏、日志里也没有东西** —— 这里要分构建模式，两者表现不同：

| 构建模式 | 走到的代码 | 表现 |
|---|---|---|
| **debug**（用户截图就是这种） | `RenderObjectElement._updateParentData` 的 `assert(() { if (!debugIsValidRenderObject(...)) { applyParentData = false; throw FlutterError('Incorrect use of ParentDataWidget.'); } … }())` 命中；异常被**就地 catch** 后仅 `_reportException`（框架注释写明：故意不激活 `ErrorWidget`），并且 `applyParentData = false` 跳过了写入 | **没有红屏**，只往控制台打一行错误；布局按 §9.2 变形 → 就是截图那个满屏音符 |
| **release** | `assert` 整块被剥掉 → `applyParentData = true` → `Positioned.applyParentData` 里的 `renderObject.parentData! as StackParentData` 对 `BoxParentData` 强转 → **`TypeError`**，由上层 `ComponentElement.performRebuild` 的 `catch` 兜成 `ErrorWidget` | 封面整块变成错误占位 |

也就是说：**同一行代码，debug 下静默毁掉布局，release 下直接炸掉封面子树**。
用户截图是 debug 运行（开发时最常跑的就是这个），所以看到的是「安静地错」。
两种模式对用户来说都是「一打开就废了」，修复方式相同。

> 附带结论：`app.dart` 里 `darkTheme` 的 `surfaceContainerHighest` 在未开「纯黑」时来自
> `ColorScheme.fromSeed(effectiveSeed)`。截图底色 `#3D3230`（R>G>B、色相约 11° 的暖褐）
> 说明用户用的是「跟随封面 / 跟随系统」取色；默认种子 `#008B8B` 是青色，不会出现这个颜色。
> 这进一步确认那块底就是 `_Placeholder` 的 `surfaceContainerHighest`。

### 9.3 截图像素取证（闭环证据）

对用户截图（2226×1428）做测量：

| 观测量 | 实测 | 代码预期 | 结论 |
|---|---|---|---|
| 占位底主色占比 | `#3D3230` 占 **99.59%** | `_Placeholder` 的 `scheme.surfaceContainerHighest` | ✔ 是它 |
| 音符字形 bbox | 104 × 157 px，中心 (1113.5, 715.0) | `Icon(music_note_rounded)` | ✔ 是它 |
| 字形中心 vs 窗口中心 | (1113.5,715.0) vs (1113,714) | `_Placeholder` 用 `Alignment.center` | ✔ 居中 |
| 字形宽高比 | 104 : 157 = 1 : 1.51 | Material `music_note_rounded` 字形比例 | ✔ |
| 图标尺寸 | 高 157 px ÷ 缩放 | `clamp(16,120)` 上限 120 逻辑 px | 缩放 ≈ 1.31（125%，接近 130% DPI） |
| 圆角半径 | 拟合 38 px；38 ÷ 1.31 ≈ **29 逻辑 px** | cover 布局 `radius: 24` / 混合 `16–18` / 底栏 `10` | 与「满屏 cover 布局」相容 |
| 窗口内其它 UI | 侧栏 / 标题栏 / 底栏 / 进度条 **一个都没有** | 它们都该常驻 | 只能是被最后一层整块盖住 |

> 缩放比在两处独立测算下不完全一致（图标反推 ≈1.31，圆角反推 ≈1.6），
> 原因是截图经过了二次缩放（用户发到聊天工具里常被重采样），
> 以及窗口实际 DPI 与 `devicePixelRatio` 不完全相同。
> 但「主色 = surfaceContainerHighest、字形 = music_note_rounded、居中、120 逻辑 px 上限、
> 除它之外没有任何 UI」这五点同时成立，只可能是 `CoverLayer` 的 `_Placeholder`
> 被当成非 positioned 子节点铺满 Stack —— 也就是 §9.2 的那条链路。

### 9.4 修复

1. `shell.dart`：**移除** `CoverLayer` 外面的那层 `RepaintBoundary`，让它重新直接挂在 `Stack` 下，
   并加注释说明「任何 RenderObjectWidget 包住它都会让封面铺满全屏」。
2. `cover_layer.dart`：把这层重绘隔离**下沉到 `Positioned` 内部**（`Positioned → HudVisibility →
   GestureDetector → MouseRegion → RepaintBoundary → Container`），GPU 分层的收益保留，
   ParentData 链路不再被打断。
3. `hud_visibility.dart`：顺手修一个同源的隐藏 bug —— `TickerMode` 原本包在 `AnimatedOpacity`
   **外面**，会把它自己的淡出动画一起 mute，导致 HUD 永远停在半透明、从不真正消失。
   现在 `AnimatedOpacity → TickerMode → child`。
4. `tools/check.py` 新增第 8 项静态检查：**「`RepaintBoundary`/`Padding`/`TickerMode` 等
   RenderObjectWidget 不能包住会产出 `Positioned` 的组件」**。检测器先用 `State<T> → T`
   反查谁可能产出 `Positioned`，再扫描所有 `Wrapper(child: ThatWidget(...))` 形态。
   已用「回滚到 bug 版本」验证过它会报错并以 exit 1 退出（`lib/ui/shell.dart: 第 251 行…`），
   修复后通过 —— 不是空转的检查。
5. `main.dart` 启动加固（避免以后任何一步 `await` 挂死又变成「亮着不动的窗口」）：
   * `FlutterError.onError` / `PlatformDispatcher.onError` 全部落 `AppLog`；
   * 每个关键阶段（写日志 / 窗口管理器 / 读屏幕 / 读设置 / 扫描音乐库 / 读歌单 /
     音频引擎 / 托盘 / 媒体控制）各自 `.timeout(...)`，并 `enterStage()` 重置**分阶段看门狗**；
   * 任何超时或异常 → `_BootFailureApp` 显示阶段名 + 异常 + 日志路径（可复制），
     而不是留一个死窗口；
   * 看门狗预算按阶段重置，而不是一个固定总时长 —— 音乐库首次扫描本来就可能十几秒，
     固定总额会误伤正常启动。

### 9.5 教训

1. **`Positioned` 只能直接放在 `Stack` 下。** 给子树加 `RepaintBoundary` 时，要确认被包的
   组件**自身**产出的不是 `Positioned`（本项目里就是 `CoverLayer`：它的 `build` 返回
   `AnimatedBuilder`，但 `builder` 里返回的是 `Positioned` —— 只看 `return` 的第一层会漏掉）。
2. **这类错误在 debug 下静默、在 release 下炸子树。** debug 的 `assert` 会就地 catch 掉
   `FlutterError` 且**故意不激活 `ErrorWidget`**（`framework.dart` 里
   `RenderObjectElement._updateParentData`），所以日志之外没有任何提示 ——
   「没红屏」完全不能说明「没问题」。
3. **静态检查必须能被证伪。** `tools/check.py` 第 8 项一开始写错过两版（先只看 `build`
   顶层 `return`，后忘了 `State<T>` → `T` 的映射），两次都「通过」了 —— 也就是假通过。
   最终版本用「回滚到 bug 代码」验证：它会报出
   `lib/ui/shell.dart: 第 251 行 …` 并 `exit 1`，恢复修复后通过。**没被证伪过的检查等于没有**。
4. **「窗口亮着但不动」永远不能是最终状态。** 现在每个启动阶段都有超时 +
   分阶段看门狗，失败时弹 `_BootFailureApp`（阶段名 + 异常 + 日志路径，可复制），
   并且 `FlutterError.onError` / `PlatformDispatcher.onError` 全部落 `AppLog`。
5. **Windows runner 是 GUI 子系统程序**，`stdout/debugPrint` 没有落点。
   任何「为什么没反应却没报错」的问题，第一步都应该是确认异常有没有被写进日志文件。

---

## 10. dev.2 构建失败复盘（局部函数先用后声明）

### 10.1 报错

```
lib/main.dart(108,7): error G311314CC: Method not found: 'bootFail'.
lib/main.dart(108,7): error G7AA24C43: Local variable 'bootFail' can't be referenced before it is declared.
（137/211/240/247/256 行同样的 Method not found）
```

### 10.2 根因

`main()` 里为启动看门狗写了几个**局部函数**，声明的顺序写反了：

```dart
void armWatchdog() {                     // 108 行
  bootWatchdog = Timer(bootStageBudget, () {
    bootFail(bootStage, '…');            // ← 引用 bootFail
  });
}
…
void bootFail(String stage, Object? e) { // 117 行才声明
```

Dart 对**局部函数**（声明在函数体内部）的规则是：它在整个外层函数体内可见，
但**不能提前引用**。于是编译器报「找不到方法」。更要命的是：
一旦 `bootFail` 这个声明被判无效，后面 6 处 `bootFail(...)` 调用**全部**跟着报错
—— 所以错误列表看起来有 7 条，其实只有一个根因。

**顶层函数和类方法不受此约束**（前向引用合法），所以项目里其它地方
`_buildTheme()`、`_showMenu()` 之类的"后置声明"都没问题 —— 这也正是我一开始
误判为「到处都错」的原因。

### 10.3 修复

把 `bootFail` 移到 `armWatchdog` / `enterStage` **之前**，并加注释说明顺序不可换。
另外把 `runApp` 与 `booted = true` 的顺序调换：先摘看门狗再 `runApp`，
避免首帧构建慢被误判成「初始化超时」。

### 10.4 新增静态检查（tools/check.py 第 9 项）

禁止「局部函数先用后声明」。**这类错误本该在写代码时就被抓出来**，
但上次的静态检查完全没有覆盖语法层面。

难点在于必须精确区分作用域，否则全是误报。我的前四版都错了，逐版记录：

| 版本 | 做法 | 结果 |
|---|---|---|
| v1 | 只要文件中出现 `类型 名(` 就登记，任何更早的调用都算 | **112 处误报**（把类方法全算进去了） |
| v2 | 声明深度 ≥ 2 才算局部函数 | 报 0 处 —— 但连**故意做坏的样本都不报**（深度基准错了，实际是 1），**假通过** |
| v3 | 判「声明是否直接位于类体内」 | 真实仓库仍报 87 处（类方法体在深度 1，被当成局部函数） |
| v4 | 用「外层 `{` 的下标」当作用域 id | 对 bug 样本返回 0 —— 因为调用点在**内层**闭包里（scope 151 vs 106），**又假通过** |
| **v5（采用）** | 判「调用点是否落在声明所在的**外层函数体**范围内」 | ✔ |

**验证方法（关键）**：准备 4 个正负样本逐一跑：

```
mixed2.dart（main 内 bootFail 后置）   → 1 处 ✔
ok2.dart（正确顺序）                    → 0 处 ✔
sibling.dart（类方法 + 函数内本地 cmp）  → 0 处 ✔
top_fwd.dart（顶层函数前向引用）         → 0 处 ✔
```

然后把仓库里**真实的 `main.dart` 改回 bug 版本**跑：
输出 `lib/main.dart: 第 110 行先调用了局部函数 bootFail()，但它第 119 行才声明`，
且 `exit=1`；恢复修复后 `exit=0`。

> 教训：**没被证伪过的检查等于没有。** 我这一轮写了 4 版检测器，前 3 版
> 都会「安静地通过」，如果直接合进去，下次一模一样的问题还会漏过去。

### 10.5 仍未验证的部分

沙箱内没有 Flutter/Dart SDK，第 9 项检查只是**模式匹配**，不等于真正的类型检查。
`flutter analyze` 仍可能发现别的问题（比如泛型推断、`const` 上下文）。
本地请务必跑：

```bash
flutter analyze
flutter build windows --debug
```

---

## 11. analyze 清理（13 条 info）

`flutter build` 只剩 `LNK1168`（`still.exe` 被占用，非代码问题），
`flutter analyze` 从「0 error」进一步清到 **0 issue**。

| # | 规则 | 位置 | 处理 |
|---|---|---|---|
| 1 | `unnecessary_string_interpolations` | `desktop_integration.dart:150` | `'${cond ? a : '…'}'` → 直接三元表达式（仅为去掉一层无意义插值，逻辑等价） |
| 2–4 | `curly_braces_in_flow_control_structures` | `lyrics_view.dart:108/122/123` | `if/else` 单语句补大括号（**我上一轮写 `_reanchor` 时留下的**） |
| 5 | `unnecessary_const` | `color_picker_dialog.dart:141` | 列表已有 `const` 上下文，删掉元素上的 `const` |
| 6 | `unnecessary_import` | `karaoke_text.dart:3` | 删 `package:characters/characters.dart`。已核实 `flutter/widgets.dart` 第 15 行 `export 'package:characters/characters.dart'`，`material.dart` 又导出 `widgets.dart`，所以 `String.characters` 仍可用（**我上一轮加的 import**） |
| 7 | `unnecessary_import` | `native_slider_indicator.dart:2` | 删 `flutter/rendering.dart`（`material` 已覆盖 `RenderBox` / `TextPainter` 等） |
| 8 | `library_private_types_in_public_api` | `native_slider_indicator.dart:21` | `_NativeIndicatorRender` → `NativeSliderIndicatorRender`（公开）。`updateRenderObject` 是 public API，其参数类型不能是私有类；Flutter 自身的 `RenderXxx` 也都是公开的 |
| 9–13 | `prefer_const_declarations` | `test/audio_probe_test.dart:33-36,65` | `final` → `const`（字面量常量） |

### 11.1 没有删 `pubspec.yaml` 的 `characters` 依赖

`lib/core/search.dart` 与 `lib/core/sorting.dart` 也 import 了 `package:characters`，
但它们**没有** import `flutter`，`characters` 是 `.characters` 扩展的唯一来源
（这正是 analyzer 没有对这两个文件报 `unnecessary_import` 的原因）。
只有 `karaoke_text.dart` 因为同时 import 了 `material` 才是多余的。
