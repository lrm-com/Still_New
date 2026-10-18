# 第十轮问题分析：Windows 桌面歌词无响应 / Linux 锁定穿透失效 / 关窗即退出

> 本文只做**根因定位 + 方案**，不含已实施的改动。
> 标注说明：**【代码确认】**＝已逐行读代码核实；**【待验证假设】**＝需要在 Windows 实机或你那边复现日志才能确诊。

---

## 一、Windows：桌面歌词打开 / 关闭都没反应

### 1.1 第一现场：仓库里根本没有 `windows/` 目录 【代码确认】

```
still/
├── linux/      ← 有，而且是我们改过的自定义 runner
├── lib/ assets/ test/ docs/ preview/
└── （没有 windows/，也没有 macos/）
```

所以你在 Windows 上能跑起来，用的一定是 `flutter create --platforms=windows .` 生成的**原版 runner**。后果有三个：

1. 第九轮为桌面歌词写的全部原生能力（真透明、置顶、鼠标穿透、合成器检测）**只存在于 `linux/runner/my_application.cc`**，Windows 侧一行都没有，只能退回 `window_manager`。
2. 原版 runner 是 **GUI 子系统**（`/SUBSYSTEM:WINDOWS`）程序，`debugPrint` / `stdout` 没有任何落点 —— 子进程崩了也是**静默**的，表现就是「点按钮毫无反应」。
3. 原版 runner 里有 `window.SetQuitOnClose(true)` —— 这同时是第三个问题（关窗即退出）在 Windows 上的根因。

### 1.2 直接原因：stdio IPC 在 Windows GUI 进程之间不可靠 【待验证假设，但可能性最高】

当前独立进程模式的链路是：

```dart
// desktop_lyrics_controller.dart
Process.start(Platform.resolvedExecutable, ['--desktop-lyrics', '--frame=…'],
    environment: {'STILL_DESKTOP_LYRICS': '1'});
// 父→子：写 child.stdin；子→父：读 child.stdout，行首 @@STILL_LYRICS@@
```

```dart
// main.dart（子进程入口）
runApp(DesktopLyricsWindow(channel: StdioLyricsChannel()));
//                                  ^^^^^^^^^^^^^^^^^^ 构造函数里就 stdin.listen(...)
```

问题点：

* `StdioLyricsChannel()` 是 `runApp(...)` 的**实参**，会在 `runApp` 之前求值。它的构造函数直接 `stdin.transform(...).listen(...)`。
* Windows 上 GUI 子系统进程的标准句柄状态不确定：原版 runner 的 `wWinMain` 里有 `AttachConsole(ATTACH_PARENT_PROCESS)`（调试器在场时还会 `freopen CONOUT$`），父进程自身又是无控制台的 GUI 进程。一旦 `stdin` 句柄无效，`stdin.listen` 抛 `FileSystemException`，**子进程在窗口显示之前就退出**。
* 父进程这边：`proc.exitCode` 回调只 `debugPrint` 一行，然后把 `_proc = null`、`desktopLyricOpen = false`。于是 UI 看上去「什么都没发生」，再点一次又重新 spawn 一个秒退的进程 —— **永远没反应**。
* 「关闭没反应」同理：`close()` 是往 `child.stdin` 写 `{"__close":true}`，管道废了就写不进去；而且此时 `_proc` 很可能已经是 `null`，`isOpen == false`，按钮按下去走的是「打开」分支。

### 1.3 次要原因：失败完全不可见 【代码确认】

* `DesktopLyricsController.toggle()` 里 `Process.start` 抛 `ProcessException` 时没有 try/catch，异步回调里的异常不会冒泡到 UI；
* 全链路唯一的诊断手段是 `debugPrint`，而 release 的 Windows GUI 进程没有 stdout；
* `isOpen` 只看 `_windowId != null || _proc != null`，不校验子进程是否真的活到了「窗口已显示」。

### 1.4 还有一个潜在坑（即使 IPC 修好也会撞上）【待验证假设】

子进程用 `WindowOptions(backgroundColor: Colors.transparent)` + `setAsFrameless()`。Windows 上要真正透明需要 `WS_EX_LAYERED` + DWM（`DwmExtendFrameIntoClientArea` / `SetLayeredWindowAttributes`），原版 runner 没有做，结果通常是**黑色实心条**而不是透明条；鼠标穿透则需要 `WS_EX_TRANSPARENT`，`window_manager.setIgnoreMouseEvents` 能做，但 `forward: true` 的转发在 Windows 上也有已知限制。

### 1.5 解决方案（Windows）

| 编号 | 做法 | 说明 |
|---|---|---|
| W1 | **把 `windows/` runner 纳入仓库并自定义** | 与 Linux 对称：`STILL_DESKTOP_LYRICS=1` 时走歌词分支 —— `WS_EX_LAYERED \| WS_EX_TOOLWINDOW \| WS_EX_NOACTIVATE \| WS_EX_TOPMOST`，`DwmEnableBlurBehind` + 全透明背景；主窗口 `SetQuitOnClose(false)`；加 `still/lyrics_window` 通道实现 `setClickThrough`（切 `WS_EX_TRANSPARENT`）、`setKeepAbove`、`isComposited`（`DwmIsCompositionEnabled`） |
| W2 | **IPC 从 stdio 换成 loopback TCP** | 父进程 `ServerSocket.bind(loopbackIPv4, 0)` 拿随机端口 + 生成一次性 token，作为 `--ipc=127.0.0.1:端口,token` 传给子进程；行协议（`@@STILL_LYRICS@@{json}`）原样复用。不依赖控制台/句柄继承，三平台表现一致；stdio 保留为降级通道 |
| W3 | **启动握手 + 超时 + 可见错误** | 子进程连上后先发 `{"method":"ready"}`；父进程 3 秒内收不到就 kill 子进程、把 `desktopLyricOpen` 置回 false，并在主界面弹 SnackBar「桌面歌词启动失败：<原因>」 |
| W4 | **落地日志文件** | `%APPDATA%\Still\logs\lyrics.log`（Linux 为 `~/.local/share/Still/logs/`），父子进程都写，含 spawn 命令行、exit code、stderr 尾部。以后再出「没反应」可以直接看日志，不用猜 |
| W5 | `isOpen` 语义收紧 | 以「握手完成且进程存活」为准；进程异常退出要通知 UI 和托盘菜单刷新 |

> ⚠️ 诚实提示：W1 的 Windows 原生代码我**无法在这个 Linux 容器里编译或实跑**，只能保证逻辑与 Win32 文档一致。需要你在 Windows 上跑一次 `flutter build windows` 并反馈（有了 W4 的日志会很快定位）。

---

## 二、Linux：锁定时悬停仍有底色，鼠标穿透失效

### 2.1 决定性根因：悬停轮询会**主动关掉穿透** 【代码确认】

`lib/desktop_lyrics/desktop_lyrics_window.dart`：

```dart
Future<void> _pollCursor() async {          // 锁定时 160ms 一次
  final inside = bounds.contains(cursor);
  if (inside != _hover) { setState(() => _hover = inside); await _applyLock(); }
}

Future<void> _applyLock() async {
  final want = _locked && !_hover;          // ← 悬停 ⇒ want=false
  await LyricsNative.setClickThrough(want); // ← 直接把穿透整窗关掉
}
```

也就是说：**只要鼠标移到歌词窗口上，穿透立刻被取消**。而用户测试穿透的唯一方式就是把鼠标移上去点一下 —— 于是「穿透 100% 失效」。这是第九轮为了「锁定时还能摸到解锁按钮」加的补偿逻辑，代价是把功能本身抵消了。

### 2.2 第二根因：底色没有排除锁定态 【代码确认】

```dart
color: _opaque ? const Color(0xFF101010)
     : _hover  ? Colors.black.withOpacity(_panelOpacity)   // ← 没判断 _locked
               : Colors.transparent,
```

你的口径是「锁定时悬停**只**显示解锁按钮」，所以锁定态下底色必须恒为透明。

### 2.3 第三根因：input shape 只打在顶层窗口上，且会被 GTK 重算覆盖 【代码确认 + 上游行为】

`linux/runner/my_application.cc`：

```cpp
gtk_widget_input_shape_combine_region(GTK_WIDGET(window), empty);
```

* 只作用于**顶层 GtkWindow 的 GdkWindow**。Flutter 的 `FlView`（GTK3 下是自带 GdkWindow 的 GL 区）是子窗口，落在子窗口上的指针事件不受父窗口 input shape 约束 —— 事件照样被吃掉。
* GTK 在 realize / `size-allocate` / 窗口状态变化后会用自己的 `gtk_widget_update_input_shape` 重算，把我们设的 region 覆盖掉；只设一次不够。
* X11 需要 XShape/XFixes 扩展（一般都有）；**Wayland 下这条路基本无效**，input region 由合成器掌握。

### 2.4 解决方案（Linux，也同样适用于 Windows 的 W1）

| 编号 | 做法 |
|---|---|
| L1 | **锁定期间永不整窗关闭穿透**，改成「给解锁按钮挖洞」：原生通道由 `setClickThrough(bool)` 升级为 `setInputRegion(List<Rect>)` —— 空列表＝全穿透；锁定+悬停时传入解锁按钮那一块矩形（Flutter 侧用 `GlobalKey` 取其窗口内坐标 × devicePixelRatio）。按钮之外的任何位置都穿透，按钮本身可点 |
| L2 | 底色条件改为 `_hover && !_locked`；锁定+悬停时只画那个解锁按钮（按钮自带半透明圆底，保证在任意壁纸上看得见） |
| L3 | 原生侧把 region **递归应用到顶层 + 所有自带 GdkWindow 的子 widget**（含 `FlView`），并挂 `map-event` / `size-allocate` / `window-state-event` 在每次重算后重新 apply，最后 `gdk_display_flush` |
| L4 | 悬停检测继续用 `screenRetriever` 160ms 轮询（穿透状态下收不到 GTK 事件），但它**只决定 UI 显不显示按钮**，不再控制穿透开关 |
| L5 | Wayland 会话（`LyricsNative.isWayland` 已有）在设置页与首次锁定时明确提示：「Wayland 下鼠标穿透/置顶可能无效，解锁请用托盘菜单」 |

> ⚠️ 容器内没有合成器，L1–L4 我**只能验证到不崩 + 回退正常**；真正的点穿效果要你在本机点一次确认。

---

## 三、Windows / Linux：有托盘，但点主界面关闭 = 整个软件退出

### 3.1 根因 【代码确认】

```dart
// lib/ui/shell.dart:421
_WinButton(icon: Icons.close, tooltip: '关闭', danger: true,
           onPressed: windowManager.close);     // ← 直接关窗
```

* 全工程**没有任何一处** `windowManager.setPreventClose(true)`，也没有 `WindowListener.onWindowClose`（`grep` 结果为空）。
* 窗口一旦真的关掉：Linux 上 `GtkApplication` 最后一个窗口消失即退出进程；Windows 原版 runner 里 `window.SetQuitOnClose(true)` 同样直接 `PostQuitMessage`。
* 托盘只是"附加 UI"，它从来没有接管过关闭语义 —— 所以「有托盘图标」和「关窗即退出」并不矛盾，是两套互不相干的代码。
* 顺带：`DesktopIntegration` 的托盘「退出」走 `windowManager.destroy()`，这条路径是对的，但它**没有先关掉桌面歌词子进程**，真退出时可能残留一个歌词进程。

### 3.2 解决方案

| 编号 | 做法 |
|---|---|
| T1 | `main()` 里 `await windowManager.setPreventClose(true)`；`StillApp` 混入 `WindowListener`，实现 `onWindowClose()` |
| T2 | 新增设置项**「点击关闭按钮时」**：`最小化到托盘`（默认）/ `直接退出` / `每次询问`（弹一个带「记住我的选择」的对话框）。存 `settings.closeAction` |
| T3 | 最小化到托盘 = `windowManager.hide()`；首次隐藏时用托盘提示告诉用户「Still 还在托盘里运行」（Windows 用气泡，Linux 没有气泡 API 就跳过） |
| T4 | 统一退出入口 `DesktopIntegration.quit()`：先 `DesktopLyricsController.close()`（kill 歌词子进程）→ 保存设置 → `trayManager.destroy()` → `windowManager.destroy()`。托盘「退出」、对话框「直接退出」、`onWindowClose` 的退出分支全走这里 |
| T5 | 托盘恢复入口补全：菜单「显示主窗口」= `show() + focus()`；再加 `onTrayIconMouseDown`（Windows 左键单击）/ `onTrayIconRightMouseDown` 弹菜单，避免「藏进托盘后点不出来」 |
| T6 | 回归用例：隐藏到托盘后仍在播放 → 托盘菜单可暂停/切歌 → 「显示主窗口」能恢复 → 「退出」后 `pgrep still` 无残留（含歌词子进程） |

---

## 四、建议的实施顺序

1. **T1–T6（关闭行为）** —— 影响最大、风险最低、两个平台都能立刻见效，Linux 上我可以完整实跑验证。
2. **L1–L5（Linux 锁定/穿透/底色）** —— 代码可写完，穿透效果需要你本机确认。
3. **W2–W5（IPC + 握手 + 日志）** —— 纯 Dart，Linux 上可回归，Windows 上大概率直接治好「无反应」。
4. **W1（自定义 `windows/` runner）** —— 工作量最大且我无法编译验证，建议放最后，并在拿到 W4 日志后再定稿。

---

# 第十轮实施记录（2026-10-18）

> 用户补充的关键事实：**上一轮 Windows 桌面歌词是有反应的**。
> 据此重新定性：Windows 的「无反应」是**第九轮引入的回归**，stdio IPC 不是元凶
> （它在第八轮的 Windows 上是正常工作的），因此**没有**把 IPC 改成 TCP。

## 对第一节结论的修订

第九轮对 Windows 生效的改动只有一条实质性的：**面板底色从「常驻 32%」改成「悬停才有」**。
于是在 Windows 上：

* 没有合成器问题，窗口是真透明的 → 打开后panel 全透明、工具条透明、
  没播歌时歌词文本只有一个很小的 `Still` 字样，`skipTaskbar: true` 还让它在任务栏里没有条目；
* 用户点「桌面歌词」，屏幕上**几乎什么都没出现**，自然判定为「没反应」；
* 再点一次是「关闭」，也同样什么都看不到 → 「开关都没反应」。

Linux 上之所以看起来正常，恰恰是因为**没有合成器，自动回退成了不透明黑面板**（看得见）。

### 因此本轮的 Windows 修法

| 项 | 实现 | 状态 |
|---|---|---|
| 打开后先「显形」 | 新增 `--reveal=N`（设置项「打开后先显形」，默认 3 秒）：打开后面板+工具条强制可见，到点再淡成透明 | Linux 实跑验证 ✓ |
| 启动握手 | 子进程首帧后回 `ready`，主进程 4 秒内收不到就 kill + 置回开关 + **SnackBar 报错** | 日志实测 ✓（`[DesktopLyrics] 子进程就绪`） |
| 诊断日志 | 新增 `lib/services/app_log.dart`：主进程 `still.log`、歌词子进程 `still-lyrics.log`（`%APPDATA%\Still\logs\` / `~/.local/share/<appid>/logs/`）；**子进程 stderr 不再 drain 掉而是写进日志** | 已验证（见下方「日志立功」） |
| 窗口几何兜底 | 记忆的位置若落在所有显示器之外，自动夹回主显示器可见区域 | 代码就位，异常分支未实跑 |
| 失败可见 | `toggle()` 捕获异常 → SnackBar「桌面歌词启动失败：<原因>」+ 日志路径 | Linux 未触发失败分支 |

### 日志立功（本轮第一条真实收获）

新日志接上去之后，第一次运行就抓到原来被 `drain()` 吞掉的报错：

```
[DesktopLyrics/child stderr] Gtk-CRITICAL: gtk_widget_input_shape_combine_region:
    assertion '_gtk_widget_get_has_window (widget)' failed
```

即第九轮那套「递归给子 widget 设 input shape」对**无 GdkWindow 的 widget** 是非法调用。
已改为先 `gtk_widget_get_has_window()` 判定再设；顶层窗口则另走
`gdk_window_input_shape_combine_region`。

## 二、Linux 锁定穿透 —— 已修复并**客观验证**

根因见上文 2.1：第九轮的光标轮询在悬停时**主动关掉了穿透**。现在改成：

* 锁定期间**永远保持穿透**；只给「解锁」按钮挖一个洞（`setInputRegion(List<Rect>)`，物理像素）；
* 轮询只决定「要不要显示那个解锁按钮」，不再碰穿透开关；
* 锁定时面板**恒为透明**（`_chromeVisible && !_locked` 才上底色）；
* 原生侧跳过无窗口 widget、顶层单独设 region，并在 `size-allocate` / `map-event` /
  `window-state-event` 之后重贴（GTK 会重算覆盖）。

验证方式不依赖肉眼也不依赖合成器 —— 直接问 X11「光标下的输入归哪个窗口」：

```
锁定后 | 光标在歌词窗口正中(700,150) → X 窗口 160,90 1280x820  = 主窗口  ⇒ 穿透生效
锁定后 | 光标在解锁按钮(1305,106)    → X 窗口 240,80 1100x150  = 歌词窗口 ⇒ 挖洞生效
```

截图：`docs/shots/v10_lyrics_locked_unlockonly.png`（锁定+悬停只剩一个解锁钮）、
`v10_lyrics_hover.png`（未锁定悬停=完整工具条）、`v10_lyrics_reveal.png` / `v10_lyrics_idle.png`
（打开 3 秒显形 → 自动隐形）。

## 三、关闭 = 退出 —— 已修复

* `main()` 加 `windowManager.setPreventClose(true)`；`StillApp` 改 `StatefulWidget` + `WindowListener`；
* 关闭行为设置项 `closeAction`：**每次询问（默认，带「记住我的选择」）** / 最小化到托盘 / 直接退出；
* 统一退出入口 `DesktopIntegration.quit()`：先关歌词子进程 → flush 日志 → 销毁托盘 → `destroy()`；
* 托盘菜单补「隐藏到托盘」；「显示主窗口」会先 `setSkipTaskbar(false)`；
* **托盘不可用保护**：托盘图标注册失败时 `hideToTray()` 拒绝隐藏（GNOME 默认无托盘，否则窗口再也找不回来），
  对话框里的「最小化到托盘」按钮同时置灰显示为「托盘不可用」。

验证：`docs/shots/v10_close_dialog.png`（点 ✕ 弹询问框）；选「最小化到托盘」后整屏无窗口、
`pgrep` 显示进程仍存活 ⇒ 真的是隐藏而不是退出。

## 本轮验证口径

* `flutter analyze`：No issues
* `flutter test`：68 全绿
* `flutter build linux --debug`：成功（含改过的 `my_application.cc`）
* 实跑：Xvfb :99 + openbox，44 首测试曲库

## 仍未验证（必须由你在 Windows 实机确认）

1. Windows 上「打开后先显形」是否真的让窗口可见 —— 这是本轮对 Windows 无反应的**主修**，但只在 Linux 上实跑过。
2. 如果还是没反应：`%APPDATA%\Still\logs\still.log` 与 `still-lyrics.log` 现在一定会留下 spawn / stderr / 握手失败记录，把这两个文件发来即可定位。
3. Windows 的区域穿透仍退化为整窗开关（`setIgnoreMouseEvents`），真正的「挖洞」需要自定义 `windows/` runner（W1，未做）。
4. macOS 全平台仍未编译。
