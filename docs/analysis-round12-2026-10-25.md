# 第十二轮问题分析（2026-10-25）

> 只分析，不改代码。基线：`717b812` + 当前未提交的小修（`audio_probe.dart` 的 `.toInt()`、`lyrics_channel.dart` 艺术家字段、生成插件注册）。
> 证据等级：**【代码确认】** = 当前源码可直接定位；**【日志实证】** = 用户机器上的 `still.log` / `run_*.log`；**【对照】** = 上游 `Still` / `SPlayer` / `coriander_player` 源码；**【推断】** = 由上述证据推导、待实机复验。

---

## 0. 结论速览

| # | 用户描述 | 最可能的根因（按概率） | 修复层级 |
|---|---|---|---|
| 1 | 底栏封面跑到标题栏 / 不在底栏 | 窗口尺寸变化后 `CoverLayer` 因 `const` 不重建；`_footerSlot` 是唯一位置来源且可能被旧值锁死 | 几何单源化 + 响应式布局 |
| 2 | 音轨信息内容/布局没对齐原项目；码率、位深显示不出来 | 数据层对 FLAC 已可用，但旧缓存回填条件、持久化失败、MP3/AAC 位深语义、UI 细节四处叠加 | 探测管线 + UI 精对齐 |
| 3 | 全屏歌词 1s1帧、动画卡 | 每行 `ImageFiltered` 模糊 + 全部可见行同时 420ms 缩放/淡出 + 滚动 450ms；激活行每帧重建每个词的 `Text`；窄窗口还有负宽度异常 | 去掉/降级模糊 + 单画布逐字 + 响应式夹紧 |
| 4 | 桌面歌词打开很慢或打不开 | 子窗口坐标落在屏幕外（日志 y=964、窗口底 1188 > 1080）；首帧 `_applyLock` 与 `setBounds/show/setAsFrameless` 并发导致 Windows 访问违例 `0xC0000005`；崩溃后无提示、每次冷启动 2.5s | 父进程夹紧坐标 + 原生建窗/穿透 + 串行启动 + 热复用 |
| 5 | 桌面歌词动画、双行、逐字没对齐 SPlayer | 整个舞台被 `ValueListenableBuilder` 包住，每帧重建两行；槽位是居中计算而非固定 `0 / 1.9em`；逐字是 80ms 预热 + 羽化，SPlayer 是 300ms 提前 + 硬边；缺 5vh 词间距 | 按 SPlayer 常量和结构重写舞台 |

---

## 1. 底栏封面不在底栏，而在标题栏

### 1.1 现象拆解
- 封面是根 `Stack` 上的唯一 `CoverLayer`，位置完全由 `NowPlayingController.placement` 决定（`lib/ui/now_playing/cover_layer.dart:15-23`、`lib/ui/now_playing/now_playing_controller.dart:143-193`）。
- 正常窗口下它是正确的：本次实跑渲染树里底栏 `BottomBar` 的 `Positioned` 偏移是 `y=1014`，封面 `Positioned` 是 `top=739.9`（当时根 Stack 高 815.4，`815.4-75.5=739.9`），说明固定槽位公式本身是对的。
- 在一次把窗口拉成窄高比例后的渲染树里，根 Stack 已是 `892.6×1108`、底栏已在 `y=1014`，封面却仍停在 `top=739.9`（旧窗口高度 815.4 对应的底栏位置）。该次实跑随后因窄窗口异常退出，但“底栏动了、封面没动”这一状态错位是可复现的。
- 出问题时只有两种可能：`_footerSlot` 是**旧的/错的**，或者 `CoverLayer` **没有重建**去读取新值。

### 1.2 根因 A：`const CoverLayer` 在窗口尺寸变化时不会重建【代码确认】
```dart
// lib/ui/shell.dart:216-224
const Positioned(left: 0, right: 0, bottom: 0, child: BottomBar()),
...
const CoverLayer(),
```
- `CoverLayer` 是 `const` 规范实例；父级 `LayoutBuilder` 因窗口 resize 重建时，Flutter 的 `Element.updateChild` 对**同一个 widget 实例**会短路，不会调用 `CoverLayer.build`。
- `CoverLayer` 唯一的依赖是 `context.watch<NowPlayingController>()`；而尺寸同步函数**刻意不 notify**：
```dart
// now_playing_controller.dart:98-113
void syncShellSize(Size size) {
  if (size.isEmpty || size == _shellSize) return;
  ...
  _shellSize = size;
  if (_footerSlot != null && prev.height > 0) {
    final bottomOffset = prev.height - _footerSlot!.top;
    if (bottomOffset > 0 && bottomOffset <= 160) {
      _footerSlot = Rect.fromLTWH(..., size.height - bottomOffset, ...);
    }
  }
}
```
- 结果：窗口变高时，`_shellSize` 更新了，但 `CoverLayer` 既没有重建、也没有收到 notify，于是继续画在旧 `y`。用户截图中封面 `y≈216` 正好对应窗口高 `291.5` 时的底栏位置（`291.5-75.5=216`）——即窗口曾较矮、后来被拉高/拉宽后封面留在旧底栏位置。

### 1.3 根因 B：槽位测量/守卫可以把错误值“锁死”【代码确认】
```dart
// now_playing_controller.dart:115-129
void updateFooterSlot(Rect rect) {
  if (_shellSize.height > 200 && rect.top < _shellSize.height - 160) return;
  ...
  _footerSlot = rect;
  notifyListeners();
}
```
- 守卫只挡“顶部 160px 内”的异常；如果某次报告发生在窗口很矮（`_shellSize.height <= 200`，守卫直接跳过）或 `_shellSize` 尚未初始化时，任意 `y` 都会被接受。
- `syncShellSize` 的修正只在 `bottomOffset <= 160` 时生效；一旦 `_footerSlot.top` 已经位于窗口上半部，`bottomOffset = prev.height - top` 可能为负/大于 160，**永远不会被修正**。
- `FooterCoverSlot._report` 是唯一的位置上报者（`cover_layer.dart:232-280`）；它依赖 `MediaQuery.sizeOf(context)` 触发重建。若该次重建没有发生、或 `rootStackKey` 不在/尺寸未就绪，封面就停在旧值，直到下一次任意 `notifyListeners` 才可能恢复——而 `syncShellSize` 恰恰不 notify。

### 1.4 根因 C：全屏 `_stage` 也是“后一帧才有值”
- `FullscreenLyrics` 在 build 里算 stage，再 `addPostFrameCallback(() => np.updateStage(stage))`（`fullscreen_lyrics.dart:34-37`）。
- `CoverLayer` 首帧用 `_stage == Rect.zero` 回退到底栏；下一帧才拿到 stage。窗口缩放/全屏切换时 stage 滞后一帧，封面可能先落在旧舞台位置。
- `titleRect` 在纯歌词布局下宽度为 `min(560, s.width - 320)`（`now_playing_controller.dart:239-241`）。**当窗口宽度 < 320 时宽度为负**，`AnimatedPositioned(width: -1)` 在 Debug 下每帧抛异常；用户截图正好是 319px 宽的窄窗口。

### 1.5 修复方向（不改代码，仅方案）
1. **删掉“测量 + 缓存”这条链**：底栏布局是固定的（`kBottomBarHeight=94`、封面 56、左边 14、垂直距底 75.5），直接用 `shellSize` 计算：
   `Rect.fromLTWH(14, h - 75.5, 56, 56)`。
2. **stage 同样直接计算**：`Rect.fromLTWH(0, 64, w, max(120, h - 64 - 94))`，删掉 `updateStage` 的 post-frame 同步。
3. **让 `CoverLayer` 依赖尺寸**：`MediaQuery.sizeOf(context)`（或传入 `shellSize`），并去掉 `const CoverLayer()`；`CoverLayer` 在 `!modeChanged` 时直接吸附到新目标，不播放过渡。
4. 若保留槽位测量，`updateFooterSlot` 必须校验 `rect` 是否在当前 shell 的底栏范围内，并在尺寸变化后**post-frame notify**；`syncShellSize` 不能只修正 160px 内的值。
5. 窄窗口先做 1.6 节的响应式夹紧，保证 `titleRect.width >= 1`。

### 1.6 窄窗口（截图为 319×1082）触发的连锁问题【日志实证 + 代码确认】
用户截图是极窄窗口；这类窗口会同时触发多个异常，让“封面/歌词”看起来随机坏掉：

| 位置 | 问题 | 证据 |
|---|---|---|
| `lib/ui/pages/artists_page.dart:57` | `GridView` 的 `maxCrossAxisExtent` 在 `crossAxisExtent=0` 时断言 | `run_new2.log:22-27, 186` |
| `lib/ui/widgets/grouped_song_list.dart:445` | `clamp(min, max)` 的 `min > max` → `Invalid argument(s): 28.0` | `run_latest.log:24-34` |
| `lib/ui/shell.dart:485` | 侧栏固定 256px；319px 窗口只剩 63px 内容区 | 代码 |
| `lib/ui/widgets/bottom_bar.dart:162` | 信息区固定 310px，再加传输键/工具键在 319px 下必然溢出 | 代码 |
| `lib/ui/now_playing/now_playing_controller.dart:240` | `titleRect` 宽度可为负 | 代码 |
| `lib/ui/shell.dart:269-355` | 标题栏 logo/名称/版本/4 个窗口钮在 319px 下溢出 | 用户截图 |
| `lib/ui/pages/page_header.dart:35-74` | 标题 + 操作按钮无 Wrap/折叠 | 代码 |

**建议**：窗口宽度 < 900 时侧栏收成 72px 图标栏；< 760 时底栏隐藏时间标签/工具或横向滚动；标题栏隐藏版本号和窗口标题文字；所有全屏 `Rect` 做正宽度夹紧；网格/滚动条做 0 宽度守卫。这是问题 1/3 的共同前置条件。

---

## 2. 音轨信息：内容、布局、码率/位深

### 2.1 先确认“数据到底有没有”
本次直接审计用户音乐库：

- `C:\Users\Administrator\AppData\Roaming\com.lrm\Still\Still\library.json` 里 **19 首 FLAC 全部有** `bitrate/sampleRate/bitsPerSample/channels/lossless/tagTypes`。
- 例：`Taylor Swift - Cruel Summer.flac` = `1,654,080 bps / 44,100 Hz / 24 bit / 2 ch / lossless=true / VorbisComment`。
- 用当前 `AudioProbe` 直接跑真实文件，19 首 FLAC 全部正确；另测：
  - `test.m4a`（AAC）：128 kbps / 44.1 kHz / 2 ch / **位深 0（AAC 无位深）** / lossless=false / iTunes；
  - `1.wav`（PCM）：705.6 kbps / 22.05 kHz / **16 bit** / 2 ch / lossless=true。

**结论**：对 FLAC/WAV/ALAC 这类有位深的格式，探测层是能提供的；用户看到“—”更可能是**旧缓存 + 回填条件 + 持久化失败 + 有损格式语义**，而不是解析器完全不会算。

### 2.2 为什么仍会显示“—”
| 原因 | 代码/证据 | 影响 |
|---|---|---|
| 回填条件漏判 | `scanner.dart:45-53`：只有 `channels<=0 / lossless==null / sampleRate<=0 / bitrate<=0 / createdAt==null / bitrate<5000 / (lossless==true && bps<=0)` 才回填；若旧记录 `lossless=false`、其余字段都有、`bps=0`，则**永远不回填** | 旧 FLAC 可能一直显示“位深 —” |
| 打开页面才回填，且失败被吞 | `track_info_page.dart:38-47` 的 `try { refresh } catch (_) {}`；`_loadLyrics` 继续执行 | 文件被占用/权限不足时用户看不到任何错误，只看到旧值 |
| 持久化失败 | 日志 `[Library] persist failed: PathAccessException ... library.json (拒绝访问)`（14:07） | 本次会话可能显示新值，重启又回旧值；本轮测试环境是沙箱 ACL 导致，普通环境需确认 |
| 有损格式没有“位深” | MP3/AAC/Vorbis/Opus 的 `bitsPerSample` 天生为 0（原项目 lofty 同样返回 `None`，UI 显示 `-`） | 用户误以为“无法提供”；需要明确“不适用（有损编码）” |
| 容器/编码/标签兜底 | `AudioProbe` 的 MP4/OGG/MP3 解析在少数变体上可能返回空；空时 `scanner` 回落到扩展名，但 `tagTypes/lossless` 可能为空 | 个别文件显示“—” |
| 没有运行时兜底 | `PlayerService` 只暴露 `sampleRate`（`player_service.dart:78-79`），没有把 mpv 的 `audio-params/audio-bitrate/audio-codec` 回填给音轨页 | 当前播放的歌即使文件探测失败，也无法用引擎值补 |

### 2.3 与原项目 `Still` 的真实差异（对照报告）
| 项 | 原项目 | 本项目当前 | 判断 |
|---|---|---|---|
| 数据来源 | Rust `lofty 0.22.4`，扫描时一次读取 | 纯 Dart `AudioProbe` + `audio_metadata_reader` | 本项目可支持更多格式（DSF/DFF/APE/WMA） |
| 容器/编码 | 都是扩展名大写（`metadata.rs:289-291`） | 真实容器/编码 | 本项目更准确，不必照抄 |
| 无损 | `overall_bitrate.is_some() && audio_bitrate.is_some()` → 几乎所有文件都“是”（含 MP3） | 按编码判断 | 本项目更准确；不要照抄这个 bug |
| 位深 | MP3/AAC/Vorbis 为 `None` → `-` | 同样为 0 → `-` | **语义一致**；需要 UI 解释 |
| 读取时机 | 打开页面不重读；只有“从文件重新读取”/重扫 | 打开页面自动回填 | 本项目体验更好，但失败要可见 |
| 失败兜底 | 探测失败时静默保留旧值 | 同一模式 + 吞异常 | 需要错误提示/重试 |
| 页面标题 | 36→42px，`font-black` | `displaySmall` 36px，`w700` | 需调 |
| 卡片栅格 | 外层仅 ≥1280 视口两列；内层 ≥768 两列；歌词 ≥768 四列 | 内容宽 ≥920 两列；内层恒两列；歌词 ≥640 四列 | 需调 |
| 值字号 | 16px/600 | 15px/600 | 需调 |
| 页面边距 | 左右 28 / 上 24 / 下 112 | 左右 32 / 上 8 / 下 32 | 需调 |
| 年份 0 | `year || "-"` → `-` | `year?.toString() ?? '-'` → `0` | 需修 |
| 码率格式 | bps → `/1000` 四舍五入 | `<5000` 当 kbps 的兼容分支 | 去掉兼容分支，避免二次缩放 |
| 时长 | `mm:ss (N ms)`，分钟可超过 59 | 有 `h:mm:ss` 分支 | 需按原项目 |
| 当前歌词源 | 任何 lrc 标签 → “本地 LRC” | 原始标签（LRC/TLRC/TXT） | 需映射 |
| 歌词卡异步 | 内存中同步 | `LyricsService.load` 异步，加载时显示 `-` | 可保留，但加载状态要可见 |

### 2.4 修复方向
1. **探测管线**：
   - `AudioProbe` 优先；空则 `audio_metadata_reader`；仍空则对当前播放曲使用 mpv 运行时属性（`audio-params` 的 `format/samplerate/channel-count`、`audio-bitrate`、`audio-codec-name`、`file-format`）。
   - 对当前播放曲，`audio-params.format` 可映射位深：`s16→16`、`s24→24`、`s32→32`、`float→32`、`u8→8`。
2. **缓存/回填**：
   - 给 `Song` 增加 `probeVersion`（与 `AudioProbe` 逻辑版本绑定），存入 `library.json`；版本落后强制重探。
   - `needsTechnicalBackfill` 改为“探测版本落后，或任一关键字段缺失，或已知无损扩展名 `bitsPerSample<=0`”，不再依赖 `lossless==true`。
   - 打开音轨页时：先显示缓存，同时后台重探（有 loading 指示）；重探失败显示“读取失败 + 重试”，不再静默。
   - 持久化失败写入日志并在页面提示“元数据已读取，但无法写入缓存”；不要把失败伪装成成功。
3. **有损格式语义**：
   - 位深列对 MP3/AAC/Vorbis/Opus/WMA 显示 `不适用（有损编码）` 或保留 `-` 但加 tooltip；不要显示 0。
   - 无损列按实际编码显示是/否；不要照抄原项目“MP3 也显示是”的 bug。
4. **UI 精对齐**：
   - 标题 42px / 900；值 16px / 600；标签 12px / 600；卡片 16px 间距、12px 圆角、16px 内边距；页面 28px 侧边距、24px 顶、112px 底。
   - 外层两列断点按窗口 ≥1280，内层 ≥768，歌词 ≥768 四列（用 `LayoutBuilder`，不要用内容宽近似）。
   - 年份 0 → `-`；码率去掉 `<5000` 分支；时长按 `mm:ss (N ms)`；当前歌词源按“本地 LRC/内嵌歌词”映射。
   - 顶部卡：封面 96、间距 20、标题 30/900、艺术家 16/600、专辑 14、时长 24/900、扩展名 12。
5. **测试**：真实 FLAC 16/24、WAV PCM、ALAC M4A、AAC M4A、MP3 CBR/VBR、OGG Vorbis、Opus、损坏/截断文件；断言值域和空值语义。
6. **基线测试现状**：`flutter analyze` 无 error（9 条 info）；`flutter test` 为 **84 passed / 1 failed**——`test/audio_probe_test.dart:114` 期望 MP3 的 `container='MPEG'`，当前实现返回 `'MP3'`（`audio_probe.dart:534-536`）。容器命名口径需要统一（`MPEG`/`MP3`/`MPEG Audio`），否则 CI 一直是红的。

---

## 3. 全屏歌词 1s1帧、动画卡

### 3.1 主因：非当前行的 `ImageFiltered` 模糊在换行时被整体重栅格化【代码确认 + 日志/历史实测】
```dart
// lyrics_view.dart:516-604（节选）
final blurSigma = (!active && !browsing && autoBlur && intensity > 0.05)
    ? 0.85 * intensity : 0.0;

Widget rowContent = AnimatedScale(          // 420ms
  scale: targetScale,
  child: AnimatedOpacity(                   // 420ms
    opacity: targetOpacity,
    child: ...,
  ),
);
if (blurSigma > 0.05) {
  rowContent = ImageFiltered(               // 高斯模糊 saveLayer
    imageFilter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
    child: rowContent,
  );
}
return RepaintBoundary(child: rowContent);
```
- `lyricAutoBlur` 默认 **true**（`settings_service.dart:190`），用户共享偏好里也是 `true`。
- 每次换行，所有可见行的 `distance` 都变化 → 所有行同时获得新的 `targetScale/targetOpacity`，同时开启 420ms 动画；同时 `scrollTo` 还在 450ms 滚动。
- 模糊层在 `AnimatedScale` **外层**：缩放每帧变化 → 模糊内容每帧重新 `saveLayer`/重采样。7~10 行同时发生，Impeller/OpenGLES 下会把帧率打到个位数；这与上一轮分析里“实测 1s/帧”一致。
- Debug 构建、DPR 1.8、窗口 2240×1435 物理（屏幕只有 1920×1080）进一步放大成本。

### 3.2 次因：激活行每帧重建每个词的 `Text`
- `LyricsView._onTick` 每帧更新 `_clock`（`lyrics_view.dart:133-155`）。
- 激活行的 `ValueListenableBuilder` 每帧重建 `KaraokeText`（`lyrics_view.dart:478-498`）。
- `KaraokeText` 对每个词生成一个 `_Word`，每个 `_Word` 里是 `_Filled` → `Text`/`ShaderMask`（`karaoke_text.dart:200-297`）。
- 一行 10~30 个词 = 每帧 10~30 次文本布局；中文逐字 LRC 还会更多。桌面歌词的 `KaraokeText` 同样每帧重建，见第 5 节。

### 3.3 次因：窄窗口的负宽度/零宽度异常
- `titleRect.width = min(560, s.width - 320)`，宽度 <320 时为负（`now_playing_controller.dart:240`）。
- 窄窗口下 `BottomBar`/页头/网格/滚动条还会持续抛异常（见 1.6）；Debug 下异常本身就会让帧时间爆掉。
- 用户截图是 319px 宽，这个条件很可能真实命中。

### 3.4 修复方向
1. **默认关闭 `lyricAutoBlur`**；若保留，改为：
   - 只对当前行 ±1 行模糊；
   - 模糊层不再参与 `AnimatedScale/Opacity`，或把整段歌词放进一个静态 `RepaintBoundary`，换行时用透明度而非缩放；
   - 动画期间临时关闭模糊，动画结束再恢复。
2. **逐字改为单画布**：
   - 用 `TextPainter` 布局整行一次，按词时间计算当前扫动到的 x，画两遍：待唱色整行 + 已唱色 `clipRect`；不再每词一个 `Text`。
   - 这样每帧只重绘一个 `RepaintBoundary`，不触发布局。
3. **行动画只做合成层属性**：`Transform.scale/translate + Opacity`，不要同时改字号/内边距/圆角；统一 360~420ms，滚动与行动画错峰。
4. **行级 `RepaintBoundary` + `ListView.builder`/`SliverList`**：不要把整首歌词的 `Column` 一次性建出来；至少给 `cacheExtent` 限制，避免长歌词全量布局。
5. **作用域收窄**：`LyricsView` 用 `context.select` 只订阅 `lyrics/activeIndex/关键设置`；`FullscreenLyrics` 不要 `watch` 整个 `PlayerService`。
6. **加帧时间测量**：`SchedulerBinding.addTimingsCallback` 记录 build/raster；在 Debug 和 Profile 下分别验证；目标 build < 4ms、raster < 8ms（60Hz）。

---

## 4. 桌面歌词打开慢 / 打不开

### 4.1 日志事实【日志实证】
`%APPDATA%\com.lrm\Still\logs\still.log`（2026-10-25 11:08）：

| 时刻 | 事件 |
|---|---|
| 11:08:22.210 | 父进程 `spawn ... --frame=580.0,964.5714,1100.0,224.0 --reveal=3.0` |
| 11:08:24.465 | 子进程 Dart `main` 才真正启动（**spawn→Dart 约 2.25s**） |
| 11:08:24.474 | 收到 args |
| 11:08:25.056 | `stage=ready（首帧已出）` |
| 11:08:25.098 | `frame=Rect.fromLTRB(580.0, 964.6, 1680.0, 1188.6)` |
| 11:08:25.404 | 控制通道断开 |
| 11:08:25.419 | 子进程退出 `code=-1073741819`（`0xC0000005` 访问违例） |

两个独立问题：
1. **窗口坐标在屏幕外**：`y=964.6`，高 224，底边 1188.6；1080p 屏幕只有 1080 高。窗口顶部还在屏幕内，但底部 108px 在屏幕外；`_safeFrame` 只检查“是否有重叠”，所以认为它可见，没有拉回。用户可能只看到一条边或完全看不到。
2. **首帧后 0.36s 访问违例**：`ready` 在 `frame` 日志之前就发出了，说明 Dart 首帧/`_applyLock` 与 `_configureLyricsWindow` 的窗口配置在并发执行。

### 4.2 根因 A：`_safeFrame` 没有“完全可见”约束，且工作区单位用错【代码确认】
```dart
// desktop_lyrics_window.dart:126-154
bool visible(Rect r) {
  for (final d in displays) {
    final area = (d.visiblePosition ?? Offset.zero) & d.size; // ← 用 d.size，不是 visibleSize
    if (area.overlaps(r.deflate(8))) return true;             // ← 只要求重叠
  }
  return false;
}
...
final area = (primary.visiblePosition ?? Offset.zero) &
    (primary.visibleSize ?? primary.size);
```
- 只要窗口与屏幕有 1px 重叠就返回原 rect；`y=964` 的 224px 窗口与 1080p 屏幕重叠 116px，于是被保留。
- 循环里用 `d.size`（含任务栏的整屏），不是 `d.visibleSize`（工作区）；主屏分支却用 `visibleSize`，两套口径。
- `screen_retriever` 的 Windows 实现返回的是**逻辑坐标**（`GetMonitorInfo` 的物理值 ÷ `scaleFactor`）；`window_manager.setBounds` 也是逻辑坐标。父进程用主窗口 DPI 计算、子进程用子窗口 DPI 计算，跨 DPI/多屏时容易再偏一次。
- 另一个诱因：`settings` 里持久化的 `desktopLyricY=964.57` 是**旧分辨率/旧 DPI 下拖出来的坐标**；启动时没有按当前屏幕重新夹紧，直接传给原生 `Create`，于是窗口一开始就在屏幕外。

### 4.3 根因 B：窗口样式调用与首帧 `_applyLock` 竞态，触发 Windows 访问违例【代码确认 + 推断】
- 原生 `windows/runner/main.cpp` 对桌面歌词使用 `WS_POPUP` + `WS_EX_TOOLWINDOW | WS_EX_TOPMOST`，并在 `Win32Window::Create` 里 `DwmExtendFrameIntoClientArea(-1,-1,-1,-1)`。
- Dart 侧 `_configureLyricsWindow` 在首帧后串行调用：
  `setAsFrameless → setBackgroundColor(transparent) → setHasShadow(false) → setMinimumSize → setBounds → setSkipTaskbar → setAlwaysOnTop → show`（`desktop_lyrics_window.dart:99-109`）。
- 同时 `initState` 的 post-frame 立刻 `_send('ready')` 并 `_applyLock()`（`:257-262`）；`_applyLock` 在锁定态会走 `LyricsNative.setInputRegion` → Windows 上 `windowManager.setIgnoreMouseEvents(true, forward: true)`（`lyrics_native.dart:37-55`），即给窗口加 `WS_EX_LAYERED | WS_EX_TRANSPARENT`。
- 也就是：**窗口还没 show/没完成 setBounds/没完成 DWM 样式时，就先被加上 layered 样式**；随后 `setAsFrameless`、`setBounds`、`show` 再改同一个 HWND。日志里 `ready` 早于 `frame` 正是这个顺序。Impeller + 自定义 `WS_POPUP` + DWM 扩展 + 运行时 layered 的组合，出现 `0xC0000005` 的可能性很高。
- 对照 `coriander_player` 的桌面歌词（依赖 `desktop_lyric@536be8d`）：它用**标准 Flutter runner**（`WS_OVERLAPPEDWINDOW`，没有 `WS_POPUP`/`DwmExtendFrameIntoClientArea(-1)`），只在用户点锁定时用 FFI 加 `WS_EX_LAYERED | WS_EX_TRANSPARENT`，且窗口已稳定显示。本项目却在首帧、窗口配置未完成时做同样的事——这是最可疑的差异。

### 4.4 根因 C：崩溃后没有错误面，且热复用被绕过
- `_openProcess` 等到 `ready` 就返回成功，`toggle` 随即 `settings.desktopLyricOpen = isOpen`（true）；0.3s 后子进程崩溃，`_onChildGone` 自动重启 2 次（`desktop_lyrics_controller.dart:298-342`），但 `lastError` 不会在 `toggle` 时展示（因为 open 已成功）。
- 用户看到的是：点了没反应 / 窗口闪一下 / 过几秒又没了；每次都是冷启动（2.25s），所以“很慢”。
- 热路径本来存在：隐藏子进程、再次点击 `<10ms` 恢复（`_openInternal:123-134`）；但崩溃让热进程永远不存在。

### 4.5 根因 D：冷启动本身就有 2.25s
- 子进程是同一个 `still.exe`，即使跳过音频插件，Flutter 引擎 + Impeller 初始化仍需 ~2.2s（Debug）。
- `_configureLyricsWindow` 里 `_safeFrame` 还要 `screenRetriever.getAllDisplays()`，再加 8 次 window_manager 串行调用，首帧到可见又被拉长。
- coriander 的“快”并不是因为它热复用（它没有），而是因为：子进程 `main()` 极简、argv 带首帧快照、首帧即显示、窗口样式由 stock runner/window_manager 一次完成；它仍然要付引擎冷启动，只是观感上不阻塞、不白屏。

### 4.6 修复方向（按优先级）
1. **父进程先夹紧坐标**（主进程 DPI 正确）：
   - 用 `screenRetriever` 的 `visiblePosition + visibleSize` 求工作区；
   - 要求窗口**完整包含**在工作区内（留 8px 边距），不满足则夹到 `x∈[area.left, area.right-w]`、`y∈[area.bottom-h-8, area.top+8]`；
   - 若 `w/h` 超过工作区则缩小；
   - 把修正后的值写回 `settings`，再传给子进程 `--frame`。
2. **子进程不再做危险的窗口样式组合**：
   - 方案 A（推荐，贴近 coriander）：改用 stock `WS_OVERLAPPEDWINDOW` runner，不 `DwmExtendFrameIntoClientArea(-1)`；透明/无边框/置顶/跳过任务栏全部交给 `window_manager` 的 `WindowOptions`；只在稳定显示后再切换 layered。
   - 方案 B：保留自定义 runner，但把 frameless/transparent/topmost/toolwindow 全部在原生 `Create` 里一次完成，Dart 不再调用 `setAsFrameless/setBackgroundColor/setBounds/setSkipTaskbar/setAlwaysOnTop`。
   - 两种方案都要求：**首帧不要 `_applyLock`**；等 `_configureLyricsWindow` 完成 + `show()` + 200ms 后再应用锁定/穿透。
3. **穿透改为原生命中测试**：
   - 在 runner 处理 `WM_NCHITTEST`：锁定态下，顶栏“挖洞”区域返回 `HTCLIENT`，其余返回 `HTTRANSPARENT`；
   - 这样不需要 `WS_EX_LAYERED`，避免 Impeller/layered 崩溃，还能保留悬停解锁；
   - 通过 method channel 把锁定状态和洞矩形传给原生。
4. **启动串行化 + 错误面**：
   - `ready` 只在窗口配置完成、首帧渲染后发送；父进程等待 `ready` 时显示“正在启动桌面歌词…”；
   - 子进程异常退出码 `0xC0000005` 不自动重启（或只重启 1 次），把 `lastError` 显示到 SnackBar/日志；
   - 保留热进程：崩溃修复后隐藏复用才有意义；隐藏/显示只 `ShowWindow`，不重复配置。
5. **缩短冷启动**：
   - 子进程只注册 `window_manager` + 自定义原生通道，移除 `screen_retriever`（坐标由父进程给）；
   - 原生创建窗口时直接 `ShowWindow(SW_SHOWNOACTIVATE)`，首帧用 `--init` 快照，先显示再握手；
   - 避免 `_ensureHeight` 在首帧 `setSize`；首次高度直接由父进程算好传入。

---

## 5. 桌面歌词动画、双行、逐字对齐 SPlayer

当前实现已经写了 SPlayer 的常量/结构，但有三类偏差：**每帧重建整舞台**、**槽位/过渡不是 SPlayer 的固定几何**、**逐字是另一套算法**。

### 5.1 最严重的性能问题：整个舞台每帧重建【代码确认】
```dart
// desktop_lyrics_window.dart:1138-1154
return ValueListenableBuilder<Duration>(
  valueListenable: clock,
  builder: (context, realPos, _) {
    final slots = _buildSlots(realPos: realPos, ...); // 每帧新建两行 widget
    return _SPlayerTransitionStage(slots: slots, ...);
  },
);
```
- `clock` 每帧变化 → `_buildSlots` 每帧创建新的 `_KaraokeOrPreviewLine`/`_StaticStrokedLine`；
- `_SPlayerTransitionStage._reconcile` 每帧把 `existing.child = t.child`（`:1532-1543`），于是两行都重建；
- `_reconcile` 还在 `build` 里改 `_entries`，属于 build 期副作用；`newlyInserted` 又 post-frame `setState`。
- 这不仅让逐字动画发虚，也会让“打开后”持续占满 UI 线程；与问题 3 同源。

**修法**：`ValueListenableBuilder` 只包**激活行的逐字绘制**，不要包舞台；舞台只在 `index` 变化时重建。`_reconcile` 移到 `didUpdateWidget` 或由 `AnimationController` 驱动。

### 5.2 几何：SPlayer 是固定两槽，当前是居中计算
| 项 | SPlayer（`src/views/DesktopLyric/index.vue:283-288, 930-947`） | 当前（`desktop_lyrics_window.dart:1474-1485`） |
|---|---|---|
| 第一行 top | `0` | `top0 = (maxH - totalH)/2`（居中） |
| 第二行 top | `fontSize * 1.9px` | `top0 + mainH + gap - ...`（按缩放算） |
| 行高 | `line-height: normal`，步进 `1.9em` | `rowHeight = fontSize * 1.36` |
| 第二行字号 | `0.8em` | `subScale * fontSize`（默认 0.8，接近） |
| 窗口高度 | 140–360，按字号 | `_ensureHeight` 算到 201+，实际 224 |
| 对齐 | `both` 按歌词 index 奇偶，翻译行同侧 | 同样按 index 奇偶（正确） |

**修法**：槽 0 固定 `top: 0`；槽 1 固定 `top: fontSize * 1.9`；行高按字体 metrics；窗口高度按 `fontSize*1.9 + fontSize*0.8*1.2 + padding`，不要居中留白。

### 5.3 过渡：缺少颜色/字号的 600ms 动画
- 当前只用 `AnimatedPositioned(top)` + `AnimatedOpacity` + `AnimatedScale`（`:1601-1625`）。
- SPlayer 同时动画 `top / font-size / color / opacity / transform`，600ms `Cubic(0.55,0,0.1,1)`；下一行**原位晋升**（同一个 DOM 节点从槽 1 到槽 0），旧行从 `translateY(-100%)` 淡出，新行从 `translateY(100%)` 淡入。
- 当前没有颜色动画：行晋升时 `playedColor/pendingColor` 直接切换；字号也没有 0.8→1.0 的字体动画（只用 scale 近似）。
- 进入/离开距离是 `step = rowHeight*0.82`，不是 100% 行高。

**修法**：用一个 `AnimationController(600ms)` 驱动 top/scale/color/opacity；`Color.lerp` 已播放/未播放色；进入从 `+rowHeight`，离开到 `-rowHeight`；保持稳定 key，下一行复用同一元素。

### 5.4 逐字：300ms 提前 + 硬边，当前是 80ms 预热 + 羽化
| 项 | SPlayer | 当前 |
|---|---|---|
| 提前量 | **300ms**（行索引和词进度都加） | 行索引 `_activeIndexAt` 加了 300ms（`:1104-1120`）；**词进度没有加**，只有 `preRoll = min(80ms, wordDur*0.3)`（`karaoke_text.dart:162`） |
| 边缘 | 硬边（`background-position-x` 扫过 200% 渐变） | 3px 羽化（`karaoke_text.dart:349-357`） |
| 逐字单位 | 解析出的 chunk（中文常一字，英文常一词/音节） | 同样 chunk，但每个 chunk 一个 `Text` |
| 词间距 | chunk 以空格结尾或 `startTime===0` → `margin-right: 5vh` | 没有；空格作为独立 word 保留，但失去 kerning |
| 唱完/未唱 | 纯色快路径 | 纯色快路径（正确） |
| 发光 | 两个 `drop-shadow`（1px/2px） | 全屏 `glow` shadow；桌面 `stroke` 2.5 + shadow |

**修法**：
- 进度公式改为 `p = clamp((t + 300 - word.start) / max(word.end-word.start, 1), 0, 1)`；行索引也 +300ms。
- 去掉羽化（或只留 0.5px 抗锯齿），用硬边。
- 翻译行当前用 `_StaticStrokedLine`（`:1334-1349`），没有横向滚动；SPlayer 的翻译行是带时序的合成行，同样参与 `getScrollStyle`。需要给翻译行也接入滚动。
- 用单画布绘制整行：待唱色整行、已唱色按当前词 x 裁剪；或缓存每个词的 `TextPainter` 后逐词画，不再每帧建 widget。
- 对 `end-with-space`/`start=0` 的 chunk 加 `5vh` 间距（或按窗口高度比例）。
- 默认 `strokeWidth` 改为 0（SPlayer 没有描边），保留设置项给需要的人。

### 5.5 长行滚动：结束点算法不同
- 当前：`delay = dur*0.30`，`tailHold = min(2000, dur*0.25)`，`travel = dur - delay - tailHold`，`easeInOut`（`:1686-1701`）。
- SPlayer：`end = max(start+0.001, endTime - 2s)`，`progress = clamp((t-start)/(end-start),0,1)`；`progress<=0.3` 不动；之后线性 `offset = overflow*(progress-0.3)/0.7`，整数 px。
- 当前是 `easeInOut`，SPlayer 是线性；当前尾部按比例，SPlayer 固定提前 2s。

### 5.6 文案/占位差异
| 场景 | SPlayer | 当前 |
|---|---|---|
| 前奏（idx<0） | 只显示 `歌名 - 歌手` | 显示 `歌名 - 歌手` + 第一句预显（`intro-banner` + `0-orig`） |
| 纯音乐 | 只显示 `纯音乐，请欣赏` | 显示 `歌名 - 歌手` + `纯音乐，请欣赏` |
| 无歌词 | 同“纯音乐，请欣赏” | `歌名 - 歌手` + `暂无歌词` |
| 空闲 | `SPlayer Desktop Lyric` | `Still 桌面歌词`（合理差异） |
| 翻译优先 | 有翻译 → 原文+翻译；否则当前+下一句 | 同样（正确） |

### 5.7 修复顺序
1. 先解决 5.1（每帧重建整舞台）和 5.2（固定槽位）——这两项决定流畅度和“双行”观感。
2. 再做 5.3（600ms 颜色/位移/缩放统一驱动）。
3. 最后做 5.4/5.5（300ms 硬边逐字 + 精确滚动）。
4. 用 SPlayer 的常量做 golden/时序测试：`300ms / 600ms / 0.8em / 1.9em / 30% / end-2s`。

---

## 6. 实施顺序与验收

### P0（先恢复可用性，预计 1 轮）
1. 底栏/全屏几何单源化：删 `_footerSlot`/`updateStage` 依赖，`CoverLayer` 依赖窗口尺寸；窄窗口夹紧。
2. 桌面歌词坐标父进程夹紧（完整可见）+ 子进程首帧不再 `_applyLock` + 窗口样式串行/原生化；崩溃错误可见。
3. 全屏歌词默认关模糊；窄窗口负宽度/零宽度守卫。

### P1（让数据与动画对齐，预计 1~2 轮）
4. 音轨信息探测版本/回填/错误面 + UI 精对齐。
5. 桌面歌词舞台改为“只在换行时重建 + 固定槽位 + 600ms 统一过渡”。

### P2（逐字/长行/性能收尾，预计 1 轮）
6. 单画布逐字 + 300ms 硬边 + 5vh 间距 + 精确滚动。
7. 全屏逐字同样改单画布，补帧时间测量。

### 验收命令/场景
- `flutter analyze`、`flutter test` 全绿；
- Windows Debug + Release 各跑：
  - 1280×820、319×1082、900×620 三种窗口；反复缩放/最大化；
  - 打开/关闭全屏四种布局；检查封面矩形 = `(14, h-75.5, 56, 56)`（底栏态）；
  - 打开音轨页对 FLAC/WAV/M4A/MP3 各一首，记录实际显示值；
  - 桌面歌词在 1080p/150%/180% 缩放下打开→锁定→解锁→关闭 20 次，记录 spawn→visible、spawn→ready、崩溃码；
  - 播放 30s 带逐字歌词，记录 frame build/raster p95；
  - 桌面歌词双行/翻译/纯音乐/前奏各截图，与 SPlayer 对照。

> 本文只分析，未改代码。确认后按 P0 → P1 → P2 落改。
