# 逐屏元素 diff 表（基准：原项目 `lrm-com/Still` 的 `src/App.tsx` 实现 + 用户上传运行截图）

> 方法：不再按 README 描述臆测，改为**逐行读 App.tsx 的 JSX** 对照本项目每个界面的元素清单。
> 原则：**原项目没有的东西默认删掉**，只有「用户明确追加的需求」（EQ / 均衡器 / 频谱 / 底栏翻译按钮）才作为有意超集保留。
> 状态列：✅=本轮已改齐 ｜ ⬜=原本就一致 ｜ ➕=有意超集（用户要求）｜ ❓=待你拍板

## 1. 侧栏（最先被你指出的两处）

| 元素 | 原项目 | 本项目（改前） | 本轮处理 | 状态 |
|---|---|---|---|---|
| 导航项 | 恰 6 项：歌曲 / 艺术家 / 专辑 / 文件夹 / 音乐库 / 设置 | Flutter 端已是 6 项；**网页预览仍是 8 项**（多「曲风」「歌单」） | 网页预览 `NAV` 改为 6 项并修正顺序（艺术家在专辑前） | ✅ |
| 「不可读文件」入口 | 侧栏**没有**；只在标题栏琥珀胶囊 `N 首无法读取` 时进入 | Flutter 端已移除；预览无 | 保持 | ✅ |
| 曲风页 | **全文件无 genre 概念** | 我自作主张加的「曲风」页 | **整页删除**（`genres_page.dart`、`MainSection.genres`、音乐库页入口、预览导航项） | ✅ |
| 「我的歌单」分区 | `text-xs text-dim` 小标题 + 右侧 `h-7 w-7` 描边 ＋ 圆钮；下面直接列歌单行（末首封面 32px + 名） | Flutter 端已对齐；**网页预览是一行「⭐ 新建歌单」按钮 + 3 条硬编码歌单** | 预览改为「我的歌单」标题 + ＋ 圆钮 + 歌单行，删掉「新建歌单」按钮行 | ✅ |
| 歌单右键菜单 | `w-[220px]`：重命名 / 删除(rose) | 一致 | — | ⬜ |

## 2. 标题栏

| 元素 | 原项目 | 本项目 | 处理 | 状态 |
|---|---|---|---|---|
| 左侧 | 图标 + `Still` + 版本小字 | 一致（1.0.2） | — | ⬜ |
| 扫描中 | spinner + 百分比胶囊 | 一致 | — | ⬜ |
| 不可读警告 | `warnOnMetaMissing && N>0` 时琥珀胶囊 | 一致 | — | ⬜ |
| 全局搜索按钮 | **没有**（搜索只在各列表页内） | 我加了标题栏 🔍 + Ctrl/⌘+F 全局搜索弹窗 | **删除**（按钮、快捷键、`global_search.dart`） | ✅ |
| 右侧窗口钮 | 4 个 `h-10 w-[46px]` | 一致 | — | ⬜ |

## 3. 歌曲列表页

| 元素 | 原项目 | 本项目 | 状态 |
|---|---|---|---|
| 页头 | 标题 + 总数 + 顺序/随机 + 搜索 `w-[min(320px,34vw)]` + 排序 + 多选 | 一致 | ⬜ |
| 列头行 | 封面 / 歌曲 / 专辑 / 年份 / 时长（时长右对齐） | 一致 | ⬜ |
| 行 | grid `[18px_64px_1.3fr_1fr_74px_68px]`，封面 56，年份缺省 `-`；艺术家/专辑可点跳转 | 一致 | ⬜ |
| 行内悬停按钮 | **没有**（只有右键菜单） | 我加了悬停 ♡ 喜欢 + ⋯ 更多 | ♡ 已删；⋯ 暂留（同一套右键菜单，仅为可发现性） | ✅ / ❓ |
| 字母索引 | 分组头 + 字母选择器 | 一致 | ⬜ |
| 定位按钮 | `fixed bottom-[104px] right-7 h-11 w-11` | 一致 | ⬜ |
| 排序菜单 | 8 项（标题/艺术家/专辑/年份/时长/文件名/修改时间/大小）+ 升降序 | 一致 | ⬜ |
| 右键菜单 | 320px，9 组条目 + 快捷键提示 | 一致 | ⬜ |

## 4. 艺术家 / 专辑 / 文件夹 / 音轨信息

| 元素 | 原项目 | 本项目 | 状态 |
|---|---|---|---|
| 艺术家卡片 | 64 封面 + `text-2xl` 名 + `N 首歌曲 · M 张专辑` | 一致 | ⬜ |
| 艺术家详情 | 封面 `max-w-[360px]` + 大标题 + 胶囊分段（歌曲 N / 专辑 M）+ 顺序/随机 | 一致（含滑动指示块分段控件） | ⬜ |
| 专辑卡片 | 封面 260 + 专辑名 + `年份 · N 首` | 一致 | ⬜ |
| 专辑详情 | 左 `min(360px,38vw)` 封面 + 音轨号列宽 48 + 参与艺术家可点 | 一致 | ⬜ |
| 文件夹 | 递归缩进 `min(depth*36,180)px`，行内 名/路径/`N 首歌曲`/› | 一致 | ⬜ |
| 音轨信息 | 独立页（非弹窗），封面 96 + 刷新按钮 + 元数据网格 | 一致 | ⬜ |

## 5. 底栏

| 元素 | 原项目 | 本项目 | 处理 | 状态 |
|---|---|---|---|---|
| 左槽 | 310px；封面 56；无歌曲时「静听 / 此刻有声」；封面飞走时文字左移 68px | 一致 | — | ⬜ |
| 喜欢按钮 | **没有** | 我加了 ♡ | **删除**（连带多选工具条「加入我喜欢的」） | ✅ |
| 中部 | 时间 + 播放模式 + 上一首 + 播放 + 下一首 + **停止** + 总时长 | 一致（原项目确有停止键） | — | ⬜ |
| 右侧 | 桌面歌词 → 倍速(`w-[560px]`,0.1–3) → 音量(`w-80`) → 播放列表 | 同序，另加「翻译」「频谱」 | 翻译/频谱为你明确要求 | ➕ |
| 队列面板 | `bottom-[104px] right-5 w-[min(420px,100vw-40px)]`，行 grid `[2.2ch_48px_1fr_56px_30px]` | 一致 | — | ⬜ |

## 6. 全屏歌词

| 元素 | 原项目 | 本项目 | 状态 |
|---|---|---|---|
| 四布局 | 纯歌词 / 纯封面 / 横排混合 / 竖排混合 | 一致 | ⬜ |
| HUD | 源、译（`h-9 w-9`，禁用 opacity-35，启用 ring-2）、复制、偏移、设置互斥 | 一致 | ⬜ |
| 歌词偏移 | `±X.Xs`，-5..5 step 0.1，刻度 -5s…+5s（见你 23:04 截图） | 一致 | ⬜ |
| 复制对话框 | `w-[min(860px,92vw)]` | 一致 | ⬜ |
| 点击行 seek / 逐词高亮 / 封面位移动画 | 有 | 一致 | ⬜ |

## 7. 设置页

| 元素 | 原项目 | 本项目（改前） | 处理 | 状态 |
|---|---|---|---|---|
| 左侧 tab | `grid-cols-[180px_1fr]`，**仅 3 个**：个性化 / 歌词设置 / 关于 | 5 个（多「音乐库」「音频」） | 删掉「音乐库」tab（文件夹增删本来就在 文件夹页 / 音乐库页）；保留「音频」tab 放 EQ | ✅ / ➕ |
| 个性化 | 主题模式循环钮 + 强调色卡片（手动 / 跟随封面 + 取色器 + `h-7 w-7` 预览点 + hex） | 一致 | — | ⬜ |
| 默认强调色 | `#008B8B` | `#00897B` | 改为 `#008B8B` | ✅ |
| 默认主题 | `system`（跟随系统） | `system` | — | ⬜ |
| 「使用系统强调色」开关 | **没有** | 我加的 | 暂留，见第 8 节 | ❓ |
| 「纯黑深色模式 (AMOLED)」开关 | **没有** | 我加的 | 暂留，见第 8 节 | ❓ |
| 歌词设置 | 自适应 / 字号 60(32-96) / 译文 36(18-72) / 字重 300-900 step50 / 位置 / 左边距 0-36% / 滚动位置 8-78% / 逐字高亮 / 桌面歌词一组 | 一致 | — | ⬜ |

## 8. 第四轮：「频谱做完整，其余全部靠齐原项目」（用户 2026-10-11 指示）

上一轮「保留」的四项全部推翻，只保留频谱 / EQ 这条线，并把它做成完整入口。

### 8.1 继续删除的自加内容

| 位置 | 原项目 | 本项目（改前） | 处理 |
|---|---|---|---|
| 歌曲行悬停 | 无任何按钮，只有右键菜单 | 悬停「⋯ 更多」 | 删除 |
| 设置-个性化 | 只有主题模式 + 强调色卡片 | 多「使用系统强调色」「纯黑深色模式 (AMOLED)」 | 两个开关都删，连带去掉 `dynamic_color` 依赖与 AMOLED 主题分支 |
| 音乐库页 | 页头只有标题 + 数量 | 页头有「添加文件夹」「重新扫描」钮 | 删除页头按钮 |
| 音乐库页 | 一张卡片内 5 列文字统计 + accent 文字「刷新音乐库」 | 5 张带图标的统计卡 + 一排 TextButton | 改成原项目版式 |
| 音乐库页 | 「查看无法读取的音轨」整行（右侧数字），仅在 >0 时出现 | TextButton | 改成整行条目 |
| 音乐库页 | 警告开关是整行 + 复选框 | SwitchListTile | 改成行 + Checkbox |
| 音乐库页 | 无「歌单管理」「最近添加」「全部歌单」 | 三者都有 | 全部删除 |
| 文件夹页 | 页头只有标题 + 数量；行内只有 名/路径/N 首歌曲/› | 页头两个按钮、行内「×移除」 | 删除；移除目录改为行右键菜单（零视觉差异） |
| 文件夹页空态 | 虚线框「暂无文件夹」 | 「还没有添加音乐文件夹」+ 添加按钮 | 改为原文案、无按钮 |
| 歌曲页 | 空态「暂无歌曲」，页头无刷新 | 空态带「添加文件夹」按钮 + 页头刷新钮 | 删除 |
| 不可读页 | 页头只有「返回音乐库」 | 多一个「重新检查」钮 | 删除 |
| 歌单页空态 | 纯文字 | 带「新建歌单」按钮 | 改为纯文字 |
| 网页预览 | — | 顶栏 🔍 全局搜索、Ctrl/⌘+F、曲风页、底栏 ♡、多选/队列「加入我喜欢的」、音乐库页最近添加 | 全部删除，音乐库页改成原项目版式 |

> 导入音乐的唯一例外：原项目只能拖放导入，本项目让「拖放文件或文件夹到此处可自动识别」那个虚线框**同时可点击**选择文件夹。外观与原项目完全一致，只是多了点击行为，否则禁用拖放的环境里无法添加音乐。

### 8.2 频谱 / EQ 入口完善（唯一有意超集）

| 入口 | 内容 |
|---|---|
| 底栏 🎚 按钮 | 从「跳转整页」改为**贴着按钮弹出的面板**（与倍速 / 音量同一套交互）：EQ 总开关、实时频谱、频谱样式分段（柱状 / 折线 / 镜像）、预设 chips、「打开完整均衡器」 |
| 全屏歌词页 | 底部实时频谱条，受设置项「在全屏歌词中显示频谱」控制（此前这个开关是死的，没有任何界面消费它） |
| 设置 → 音频 | 拆成「音频引擎」「频谱」两段：引擎选择 + 均衡器入口（显示当前预设）；频谱实时预览 + 显示开关 + 样式 + 频段数量 16–96 + 下落平滑 0.04–0.6 + 峰值保持 |
| 均衡器整页 | 维持 10 段 EQ + 前置增益 + 预设 + 大号实时频谱 |
| 渲染能力 | `SpectrumView` 新增三种样式、峰值小帽、可调柱数与下落平滑；引擎无 FFT（media_kit）时显示包络动画并明确标注，SoLoud 引擎走真实 FFT |

## 9. 本轮验证方式（非纸面）

重建了沙箱环境（Flutter SDK / clang+cmake+gtk+libmpv / Xvfb+openbox / 11 首测试曲库），
实际 `flutter analyze`（**No issues found**）→ `flutter build linux --debug`（**✓ Built**）→ 启动并整屏截图：

- `shots/v3_songs.png`：侧栏 6 项 + 「我的歌单 ＋」；标题栏无搜索钮；底栏无 ♡
- `shots/v3_settings.png`：设置只剩 4 个分页（个性化 / 歌词设置 / 音频 / 关于），强调色默认 `#008B8B`

第四轮（本轮）同样是实跑核对，`flutter analyze` 无问题、`flutter build linux --debug` 通过：

- `shots/v4_library.png`：音乐库页＝拖放框 + 5 列统计卡 + 刷新文字链 + 警告行，无最近添加/歌单管理
- `shots/v4_eqpanel_play.png`：底栏 🎚 弹出的均衡器面板（播放中频谱带峰值帽）
- `shots/v4_audio_tab.png`：设置 → 音频（引擎 + 均衡器入口 + 频谱预览/样式/频段/平滑/峰值）

未经真机验证的风险点仍是：Windows/macOS 打包、托盘与任务栏缩略图按钮、桌面歌词子窗口字形
（容器内 llvmpipe 下第二引擎画不出字，需要你在真机确认）。


## 10. 桌面歌词闪退修复（用户反馈：Windows / Linux 均可复现）

### 现象
点开桌面歌词 → 独立窗口全黑 → 歌词窗口与主窗口一起闪退。

### 根因（两条，叠加）
1. **同一进程里跑了两个 Flutter 引擎**（desktop_multi_window）。
   Linux 下第二个引擎创建 GL 上下文时与主引擎冲突，X 直接报
   `BadAccess (attempt to access private resource denied) … request_code 150 (GLX)`，
   该错误是致命的，GTK 会让**整个进程**退出 —— 所以是两个窗口一起没。
   容器日志里已抓到这条错误。
2. **子窗口里调用了 `window_manager`**（`ensureInitialized` / `setAsFrameless` /
   `setAlwaysOnTop` / `setBackgroundColor` / `setIgnoreMouseEvents`）。
   window_manager 的实现是「本进程主窗口」语义，在子窗口里它拿到的是**主窗口句柄**，
   于是主窗口被设成无边框 / 透明 / 置顶，Windows 上还会在 HWND 不匹配时崩。
   这解释了为什么 Windows 也能稳定复现。

### 修法：桌面歌词改为**独立进程**（新默认）
- 主程序用 `Process.start(Platform.resolvedExecutable, ['--desktop-lyrics', '--frame=x,y,w,h'])`
  再拉起一个自己的进程；该进程里只有一个引擎、一个窗口，
  `window_manager` 的无边框 / 置顶 / 跳过任务栏 / 透明 / 鼠标穿透全部回到常规用法。
- 两个进程走 **stdin / stdout 的 JSON 行协议**（前缀 `@@STILL_LYRICS@@` 以便从插件日志噪声中分离）：
  主 → 子推状态（60ms 一次，内容不变则跳过）；子 → 主回控制指令（播放/切歌/锁定/字号/翻译/关闭/几何）。
- 子进程崩溃或被用户关掉，只会让歌词窗口消失，**不再连累主窗口**；主窗口监听 `exitCode` 自动复位开关状态。
- 旧的同进程多窗口实现保留为兼容选项：设置 → 歌词设置 → 桌面歌词 → **窗口模式**（独立进程 / 多窗口），
  并在该模式下禁用子窗口里的所有 window_manager 调用，避免它再去动主窗口。

### 验证（容器内，之前必崩的场景）
`shots/v5_lyrics_play.png`：播放中打开桌面歌词 —— 独立窗口正常显示当前行并带逐字高亮，
主窗口继续播放，两个进程都在；再点一次关闭后子进程退出、主窗口存活（`shots/v5_after_close.png`）。
注意容器里没有合成器，所以歌词窗口背景显示为黑色而不是透明，这一项仍需你在真机确认。

## 11. 桌面歌词：不透明背景开关 + 退出清理（第六轮）

1. **不透明背景**：原先只有隐藏环境变量 `STILL_OPAQUE_LYRICS=1`，现改为正式设置项 `desktopLyricOpaque`（默认关闭 = 透明）。
   - 下发路径：主进程 `DesktopLyricsController._push` 的状态 JSON 增加 `opaque` 字段 → 子进程 `DesktopLyricsWindow` 用它决定 `Scaffold.backgroundColor`（`#101010` / `transparent`）。
   - 入口两处：设置 → 歌词 → 「不透明背景」开关；歌词窗口工具条新增 ◍ 按钮（子 → 主 `method=opaque` 取反后回推）。
   - 用途：Linux 下没有运行合成器（picom/mutter 等）时，透明窗口会被渲染成黑块，打开这项即可得到规整的深色面板。
2. **退出清理**：托盘「退出」在 `dispose(); windowManager.destroy();` 之前调用 `DesktopLyricsController.instance.close()`，避免歌词子进程成为孤儿（子进程本身在 stdin 关闭时也会 `exit(0)`，此为双保险）。
3. **验证**：`flutter analyze` 无问题；`flutter build linux --debug` 通过；Xvfb 实跑：开桌面歌词 → 工具条 ◍ → 背景由透明（无合成器下呈黑）切为深色面板且按钮高亮（`docs/shots/v6_lyrics_crop.png`、`v6_opaque_crop.png`）→ 再点底栏按钮关闭，`pgrep 'still --desktop'` = 0。
4. **网页预览同步**：设置页新增「桌面歌词窗口模式」分段与「桌面歌词不透明背景」开关，歌词面板工具条同样加 ◍。
5. **仍需真机确认**：Windows 置顶 / 鼠标穿透；有合成器环境下的真透明效果。

## 12. 歌词解析补齐 + 切歌竞态修复 + 单元测试（第七轮）

### 12.1 `[offset:±ms]` 标签
标准 LRC 的 `[offset:...]` 以前被当作普通元数据忽略。现在 `LyricsService.parseLrc` 识别它，并把位移应用到**行时间、行结束时间与逐字时间**（正数 = 歌词提前；位移后不会出现负时间）。这与设置里的「歌词时间偏移」是两套独立量：文件自带的偏移在解析期生效，用户偏好在播放期叠加。

### 12.2 切歌竞态：歌词贴错歌（实跑中发现的真 bug）
- **现象**：连续快速切歌 / 自动下一首时，底部标题已经是新歌，歌词区却显示另一首歌的词（证据 `docs/shots/v7_lyrics_mismatch_before.png`：标题 Faded，歌词「东风破」）。
- **根因**：`PlayerService._playAt` 里 `await _engine.open()` → `await _loadLyrics()` 全是异步，旧的一轮在 await 期间被新的一轮覆盖后仍会写回 `_lyrics`。
- **修法**：引入切歌序号 `_playToken`，每次 `_playAt` 自增；`open` / `setSpeed` / `_loadLyrics` / `_updateCoverAccent` 的每个 await 之后都比对 token，过期结果直接丢弃；`_loadLyrics` 另加 `_current.path` 二次校验。
- **验证**：同样的压力操作（连点 4 行不同歌曲 + 等自动切歌）下标题与歌词始终同源（`docs/shots/v7_race_fixed.png`）。

### 12.3 可测试性重构
`MediaKitEngine.applyEq` 里拼 mpv `af` 字符串的逻辑抽成纯函数 `buildMpvAudioFilterChain(enabled, gains, preamp)`（放在 `lib/audio/audio_engine.dart`），引擎只负责 `setProperty`。

### 12.4 单元测试（`flutter test` 48 passed）
- `test/lyrics_test.dart`（17）：多时间戳展开、毫秒 1/2/3 位、endTime、元数据过滤、纯文本歌词、同戳第二行=翻译、两种行内翻译标记、`mergeTranslation` 400ms 容差、增强 LRC 逐字拆分、`[offset:±ms]` 四例。
- `test/song_sorting_test.dart`（11）：**艺术家排序的二级规则（专辑年份旧→新，再按碟号/音轨号）**、降序严格逆序、`albumYears` 覆盖缺失年份、专辑内碟号+音轨号、排序不改入参、艺术家拆分与 `albumKey` 规则、字母索引适用字段。
- `test/eq_test.dart`（11）：预设频段数/范围/「关闭」全零、中心频率单调、滤镜链空链条件、单频段左右声道、带宽 0.7×f（下限 30Hz）、前置增益独立 `volume`、增益数组短于频段不越界。
- 既有 `test/sorting_test.dart`（9）：拼音分组与搜索。

命令与结果：`flutter analyze` → No issues found；`flutter test` → All tests passed (48)；`flutter build linux --debug` → 成功。

## 13. 歌单 / 音乐库测试 + CI + 歌单链路实跑（第八轮）

### 13.1 新增集成式单元测试 `test/library_playlist_test.dart`（15 条）
用 `PathProviderPlatform` 的假实现把数据目录指到临时目录，真实走 `init()` → 读 `library.json` → 建索引 → 落盘：
- **LibraryService**（7）：恢复歌曲并建出专辑/艺术家索引；`albumYears` 映射（艺术家排序的二级依据）；专辑年份取组内最早；按目录层级建文件夹树；`markUnreadable` / `recheckUnreadable` 进出「不可读文件」；`forget` 只移出库不删磁盘文件；改动落盘后重启一致。
- **PlaylistService**（8）：新建并解析歌曲对象；添加去重；移除/重命名/删除；`reorder` 的 ReorderableListView 下标语义；封面回落到首个有封面的歌；库中缺失路径安静跳过；收藏开关与收藏列表；歌单+收藏持久化后重启读回。

测试总数：**63 passed**（歌词 17 / 歌曲排序 11 / EQ 11 / 拼音 9 / 库与歌单 15）。

### 13.2 GitHub Actions CI（`.github/workflows/ci.yml`）
三个 job：`analyze-and-test`（`flutter analyze` + `flutter test`）、`build-linux`（装 GTK/mpv 依赖后 `flutter build linux --release`）、`build-windows`（`flutter build windows --release` 并上传 `still-windows-x64` 产物）。Windows 产物可直接下载，用来在真机验证此前标注为「未验证」的桌面歌词置顶 / 鼠标穿透 / 任务栏缩略图按钮。

### 13.3 歌单链路实跑（Xvfb）
侧栏「+」→ 新建歌单对话框 → 歌曲右键菜单（与原项目一致：专辑/艺术家 → 添加到歌单 → 插播三项 → 复制地址 Ctrl+C / 音轨信息 Alt+I → 从音乐库中移除）→「添加到歌单」子面板 → 歌单页显示 1 首并带「创建于 … · 可在列表中拖动排序」。证据：`docs/shots/v8_song_context_menu.png`、`docs/shots/v8_playlist_flow.png`。

> ⚠️ CI 文件的位置：当前 push 用的 PAT 没有 `workflow` 权限，GitHub 拒绝直接写入 `.github/workflows/`。工作流因此暂存为 **`docs/ci/ci.yml`**，在本地执行
> `mkdir -p .github/workflows && cp docs/ci/ci.yml .github/workflows/ci.yml` 并用带 `workflow` scope 的令牌（或网页端 UI）提交即可启用。

## 14. 第九轮：桌面歌词透明/穿透 + 歌词译文 + 列表交互（A–I）

对应分析文档 `docs/issues-round9.md`。本节只记**实际验证过**的结论。

| # | 问题 | 处理 | 验证 |
|---|---|---|---|
| A | Windows 桌面歌词露灰板 | 灰板来自自绘面板而非窗口：现在**只有鼠标悬停才上底色**，离开立刻全透明；浓淡由设置「悬停底板不透明度」(`desktopLyricPanelOpacity`，默认 0.42) 控制，`opaque` 回退时固定 `#101010` | Linux 下 hover/leave 两张截图 `docs/shots/v9_desktop_lyrics_hover.png` / `v9_desktop_lyrics_idle.png`；**Windows 未实机验证** |
| B | Linux 桌面歌词整块黑 | 根因：`fl_view_set_background_color("#000000")` + 从未给窗口设 RGBA visual。歌词进程（env `STILL_DESKTOP_LYRICS=1`）现在设 `gdk_screen_get_rgba_visual` + `app_paintable` + 无边框 + keep-above + skip taskbar/pager，背景改 `#00000000`；`isComposited` 回报 Dart，无合成器时自动切 opaque | 容器内**无合成器**，只能验证到「自动回退为不透明面板且不崩溃」（上面两张截图即该回退态）。**真透明仍未验证** |
| C | Linux 锁定后鼠标穿透无效 | 改走原生通道 `still/lyrics_window`：widget 级 `gtk_widget_input_shape_combine_region` + `gdk_display_sync`（GdkWindow 级 shape 会被 GTK 自己覆盖）；穿透期间用 `screenRetriever` 160ms 轮询光标判 hover；解锁出口另加**托盘菜单「桌面歌词 → 解锁」** | 代码编译通过（`flutter build linux --debug` 绿）。**穿透行为未验证**（X11 无合成器 / Wayland 下可能仍无效） |
| D | 译文被拉到窗口正中 | `AnimatedAlign` 无 `widthFactor` 会撑满父宽，现跟随 `lyricPosition`（左/中/右） | `docs/shots/v9_translation_align.png`：译文紧贴主歌词左端 |
| D2 | 译文重复两遍 | 解析层去重：同一时间戳的译文按 trim 去重、与主文本相同的丢弃；外挂 .tlrc 翻译改为**覆盖**而非追加 | 新增 5 条单测（`test/lyrics_test.dart`，该文件 22 条全绿）+ 上面那张截图里「心中乞求你不要离开」只出现一次 |
| E | 两根滚动条 | 列表外包 `ScrollConfiguration(scrollbars: false)`，只留自绘那根 | 像素采样确认右侧只有 x≈1432–1437 一根滑块 |
| F | 右侧离散字母轨难用 | 删除 `AlphaIndexRail`（`alpha_index.dart` 只剩 `kAlphaLetters` + `showAlphaPicker`），字母索引改走页头按钮/分组头弹面板 | 截图中右侧已无字母轨 |
| G | 拖到底留一屏空白 | 拖动改按「一屏条数」算最大起始下标，末屏用 `jumpTo(index: last, alignment: 1 - 1/visible)` 贴底 | `docs/shots/v9_scroll_bottom.png`：最后一条贴着底栏，无空白 |
| H | 气泡位置漂移 | 气泡改为跟随滑块中心（`top = thumbTop + thumbH/2 - 28`，再 clamp 进轨道） | `docs/shots/v9_scrollbar_drag.png` |
| I | 多选条浮在列表上挡行 | 改为页头下方**占位式**（`Column` 首项 + `AnimatedSize`），列表整体下移 | `docs/shots/v9_selection_bar.png` |
| + | 实跑中新发现：搜索命中 1 条却显示空白 | `ScrollablePositionedList` 记的是下标，列表变短后旧下标越界；`didUpdateWidget` 里检测到越界即 `jumpTo(index: 0)` | `docs/shots/v9_search_reset.png` |

### 本轮验证口径
- `flutter analyze`：No issues。
- `flutter test`：**68 条全绿**（原 63 + 译文去重 5）。
- `flutter build linux --debug`：成功（含新增 C++ 原生通道代码）。
- UI 实跑：Xvfb :99 + openbox，67 首测试曲库，截图见上表。

### 仍未验证的风险点（显式列出）
1. **Linux 真透明**：容器内无合成器，只跑到了「自动回退不透明」。
2. **Linux 鼠标穿透**：`input_shape_combine_region` 路径未实机点穿验证；**Wayland 下大概率无效**（设置页已就近说明，解锁请用托盘菜单）。
3. **Windows / macOS**：本轮完全未编译、未实跑；hover 底色、置顶、穿透均只有代码层保证。
4. 光标轮询 160ms：在高 DPI 多屏缩放下 `screenRetriever` 坐标与窗口 bounds 的单位是否一致，未验证。
