# 真机运行验证记录（Linux / headless Xvfb）

环境：Flutter 3.47.7 · Dart 3.13.5 · Ubuntu 容器 · Xvfb :99 + openbox + PulseAudio null sink
构建：`flutter build linux --debug`，通过 xdotool 驱动点击 / 按键，`import` 截图比对。

## 已实跑验证通过

| 模块 | 结论 |
| --- | --- |
| 启动 / 自定义标题栏 / 侧栏导航 | 正常（歌曲·艺术家·专辑·文件夹·曲风·歌单·音乐库·不可读文件·设置） |
| 歌曲列表 | 11 首、字母分组、字母索引条、年份/时长列、定位按钮 |
| 双击播放 + 音频输出 | 正常（media_kit + PulseAudio），进度 / 暂停 / 时间显示正确 |
| 封面取色 | 播放后主题强调色随封面变化（绿 / 紫 / 橙） |
| 艺术家列表 / 详情页 | 正常（封面、歌曲 N·专辑 M 胶囊分段、顺序/随机） |
| 全屏歌词 | 正常：四种布局（纯歌词 / 纯封面 / 混合横屏 / 混合竖屏）均可切换；当前行加粗、自动滚动；HUD 与底栏 1.6s 自动淡出 |
| Esc 关闭全屏歌词 | **已修复并实测通过**（见下） |
| 音乐库页 | 5 列统计一排（11 歌 / 3 艺术家 / 4 专辑 / 1 文件夹 / 46:00）、拖放框、刷新、警告开关 |
| 设置页 | 左侧 tab（个性化 / 音乐库 / 歌词设置 / 音频 / 关于）切换正常 |
| 均衡器 / 频谱页 | 正常：10 段滑杆（31Hz–16kHz）、8 个预设、总开关、实时频谱区 |

## 本轮修掉的真实 Bug

1. **Esc 关不掉全屏歌词**
   原因：覆盖层用 `Focus(autofocus: true)` 接键盘，焦点会被列表 / 搜索框抢走。
   修复：`NowPlayingController` 构造时注册 `HardwareKeyboard.instance.addHandler`，dispose 时移除。实测 Esc 可关闭。

2. **音乐库统计卡与原项目不一致**
   原来是 Wrap 6 卡换行两排（多了「歌单」），改为 Row + Expanded 的 5 卡一排。

3. **桌面歌词子窗口拿不到任何插件（黑屏 + `MissingPluginException`）**
   原因：Linux 上 `desktop_multi_window` 创建的子窗口引擎**不会自动注册插件**。
   修复：`linux/runner/my_application.cc` 中调用
   `desktop_multi_window_plugin_set_window_created_callback([](FlPluginRegistry* r){ fl_register_plugins(r); });`
   修复后子窗口正常创建（1100×150 置顶无边框窗口）、Dart 入口正常执行、主窗口 → 子窗口的 `update` 推送不再报错。

## 尚未能在本环境验证的点

- **桌面歌词窗口内的文字在无头环境下不显示**：子窗口引擎确实在渲染（设置纯色背景后可以截到该颜色，放一个 `Center(Text('PROBE'))` 探针同样只出现底色、不出现字形），而同一套 `KaraokeText` 在主窗口的全屏歌词里渲染完全正常。判断为 Xvfb + llvmpipe 软件渲染下「第二个 Flutter 引擎的字形图集」问题，与业务代码无关，但**未能在真实桌面环境复核**，请在本机运行时重点确认。
  - 若在真机上也遇到「无合成器时窗口纯黑」，可用环境变量 `STILL_OPAQUE_LYRICS=1` 启动，桌面歌词窗口会改用不透明深色背景。
- `desktop_multi_window` 0.3.x 为全新 API（`WindowController.create` / `WindowMethodChannel`），本工程仍固定在 0.2.1。
- Windows / macOS 平台相关代码（托盘、任务栏缩略图按钮、任务栏进度）无法在 Linux 容器内验证。
- 队列面板、倍速 / 音量浮层、歌单增删改、不可读文件页、拖拽导入等仍以代码审查为准，未逐项截图验证。
