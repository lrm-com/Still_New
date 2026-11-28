# Flutter 性能与生命周期重构记录

## 工程与边界

本次修改针对 `D:\Project\Still_New` 的 Flutter 工程，版本为
`1.1.0-dev.3+105`，使用 Flutter 3.47.2 / Dart 3.13.2。
没有修改已安装的旧版 Still。验证期间误启动过一次已安装的同名程序，
已结束该进程，且未将它的窗口作为本次验收依据。

本次保留现有动画时长、歌词布局和背景效果，调整资源所有权与更新路径。

## 实现

- `ApplicationLifetime` 汇总退出入口，按顺序等待停止更新、媒体控制、
  桌面歌词、音频和托盘清理，再销毁窗口。退出请求幂等；插件超时有
  分阶段记录和全局截止时间，避免无限残留不可见进程。
- `PlayerService` 串行化原生音频命令，退出先阻止新请求，再排空在途
  命令。连续切歌时跳过排队中的过期打开请求；异步歌词与封面结果在
  退出后不再发布。
- `RenderActivity` 统一窗口隐藏、最小化和应用生命周期的渲染策略。
  频谱消费者可见且播放时才持有 FFT 订阅，隐藏后释放。
- 主页面按需创建，最多保留三个最近页面；离开设置即销毁预览资源。
  `PageStorage` 保留页面支持保存的滚动位置和设置标签选择。
- 逐字歌词用时钟直接更新裁剪，不在每个时钟 tick 重新构建文字。
  文字测量按布局输入缓存，歌词源变化时重置行键与滚动锚点。
- 非纯色歌词背景的全视口遮罩改为边缘行局部遮罩。回归测试比较了
  原遮罩与新遮罩在静止及滚动位置的像素结果。
- 全屏渐变先按窗口比例烘焙到 512px 宽的纹理，播放时直接合成；Coriander
  对照改为在封面缩略图上预模糊（sigma 8.3），不再使用全屏 sigma-250
  BackdropFilter。后者是近似视觉对照，不再模拟实时全分辨率模糊。
- 封面解码采用固定尺寸档位和保持比例的缩放，避免为动画中每一个
  尺寸创建新缓存项；图像缓存预算为 48 MiB，并非进程 RAM 上限。
  模糊缓存和消费者分别拥有图像句柄，淘汰、过期请求和临时资源显式释放。
  封面构建不再同步查询文件是否存在，异步加载失败后显示占位内容。
- 标题栏窗口命令共用操作门和原生状态缓存；日志改为串行异步写入；
  托盘与媒体信息合并更新，避免在播放位置回调中反复调用原生接口。
- Windows 默认线程策略保留原设置，未将独立 UI 线程实验设为默认。

## 验证方法

正式产物始终从 `lib/main.dart` 构建：

```powershell
flutter analyze --no-pub
flutter test --no-pub --concurrency 1 --timeout 30s --reporter expanded
flutter build windows --release --no-pub --target lib/main.dart
flutter build windows --debug --no-pub --target lib/main.dart
```

启用采样时记录可执行文件绝对路径和构建模式，避免同名程序混淆：

```powershell
$env:STILL_PERF_LOG = '1'
& 'D:\Project\Still_New\build\windows\x64\runner\Release\still.exe'
```

每五秒记录 build/raster 的 p95、最大值、超 16.67ms 帧数、RSS、
解码缓存大小和活跃图像数。任务管理器 GPU 百分比不等同于帧耗时；
对照必须统一曲库、曲目、窗口尺寸、DPI、刷新率及构建模式。

## 实测与未完成验收

- 完整回归测试通过 122 项（`.tmp/refactor-tests-verified.log`）；后续一次
  完整重跑曾在 `flutter_tester.exe` 原生访问违例后中断，相关的 Coriander、
  lyrics、navigation 三组共 28 项单独通过（`.tmp/refactor-native-failures-recheck.log`）。
  本次全屏背景优化后再次完整运行，122 项全部通过。
- 当前 Flutter Debug 的启动后退出冒烟测试以退出码 0 结束，日志显示
  媒体控制、音频和托盘清理均完成。该测试直接调用正式退出链，未覆盖
  全部窗口按钮与托盘交互。
- 播放并打开桌面歌词的 Release 退出冒烟测试失败，进程退出码为
  `0xC0000005`。不能将它记为关闭流程通过，也不能仅凭退出码认定原因。
- 当前 Flutter 工程的交互验证出现 Windows 原生崩溃。Debug 和 Release
  的 Windows 事件中，故障模块为 `flutter_windows.dll`，异常
  `0xC000041D`；匹配符号指向无障碍桥的
  `AccessibilityBridge::CreateRemoveReparentedNodesUpdate`。
  合并线程与独立 UI 线程均复现，因此未把线程切换当作修复。
- 使用同一 Flutter 工程的 `HEAD`（`018ae9a`）建立隔离基线，仅带入
  工程原有的 `Shortcuts.manager` SDK 兼容修正，并使用相同依赖配置。
  基线同样出现 `0 will not be in the tree` 错误，随后在同一 DLL
  偏移 `0x3C18A` 崩溃。由此可确认该原生崩溃在本次重构前已存在，
  但尚未确认完整触发链和解决方案。
- 当前配置目录为 `%APPDATA%\com.lrm\Still`。测试中读取成功，但原有
  日志、设置和曲库文件写入返回拒绝访问。没有修改系统权限或 ACL。
  诊断退出测试使用内存中的设置副本，避免背景切换写入用户偏好。
- 已读取的测试曲库为 19 首。早期 Release 短时 RSS 采样约 133–141 MiB，
  不能代表大曲库、长时间播放或所有背景模式，也不能与 Debug RSS 混用。
  尚无完整的 GPU / 掉帧 / 长时间内存回归结论。
- 另用隔离 GPU 探针在主窗口原生全屏下复测；探针确认 `isFullScreen()` 为
  true。设备为 GTX 960、2 GiB 显存、DPR 1.75（约 3840×2160 物理分辨率），
  Release 构建、19 首曲库。歌词播放时纯色背景 GPU 引擎均值约 28%，稳定
  raster p95 约 8–9 ms；封面背景约 33%，raster p95 约 7–9 ms；渐变背景
  GPU 引擎约 94–99%，raster p95 约 68 ms；Coriander 对照约 100%，raster
  p95 约 50–115 ms，RSS 峰值约 1.05 GiB。暂停到静止后帧数降至 0，纯色
  GPU 采样也归零。GPU Engine 是进程最忙的单个引擎计数器，不等价于所有
  GPU 引擎总和；它用于同机同条件比较。
- 关闭非纯色歌词边缘遮罩后的 A/B 中，渐变仍约 94% GPU / 68 ms raster，
  Coriander 仍约 100% / 50–115 ms。因此该行遮罩不是这两种背景高占用的
  主因。后续 Release 原生全屏暂停探针直接切换 HUD 可见性（不是实际鼠标输入）：
  HUD 显现阶段纯色约 15 帧、raster p95 约 3 ms；渐变约 7 帧、p95 约
  124 ms；Coriander 约 8 帧、p95 约 96 ms。显现后的下一个采样窗口均为
  0 帧。因此 HUD 的显示/淡入会重新栅格化昂贵背景并造成短时卡顿，但 HUD
  静止保持可见本身没有持续渲染；真实鼠标持续移动/悬停事件是否会反复触发
  该路径，探针未覆盖。GPU Engine 的阶段均值受计数器采样间隔影响，不应
  用这些暂停阶段的稀疏样本推断持续占用。
- 对上述背景热点做 Release 全屏播放 A/B 后，渐变稳定阶段的 raster p95
  从约 40–80 ms 降至约 8.5–10.5 ms；Coriander 对照从约 50–115 ms 降至
  约 7.8–8.7 ms，稳定阶段基本达到 60 fps 的帧预算。GPU Engine 均值分别
  从约 90% 降至约 49%，以及从接近 100% 降至约 45%；它仍是最忙的单引擎
  计数器，不等于总 GPU 使用率。Coriander 阶段 RSS 约 224–263 MiB，未再
  出现之前约 1.05 GiB 峰值。唤出/切换背景的首个采样窗口仍可能包含一次
  较慢的初始栅格化，随后进入稳定区间。

在原生崩溃解决前，不应把这次改动描述为全部验收通过，也不应承诺
达到 Coriander 的 RAM 或 GPU 数值。剩余验收包括播放中退出、桌面歌词
子进程回收、隐藏到托盘及恢复、连续窗口操作，以及设置歌词预览后
返回列表滚动和所有全屏背景模式的同条件测量。
