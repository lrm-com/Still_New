# 第十一轮：Windows 桌面歌词仍打不开 —— 日志定位

> 数据来源：用户 2026-10-18 在 Windows 10 Pro (19045) 上跑 Debug 构建产生的
> `still.log` / `still-lyrics.log`（两次复现，行为完全一致）。
> 本文只做分析与方案，**未改任何代码**。

## 一、日志拼出的时间线（第一次复现，第二次完全相同）

| 时刻 | 来源 | 事件 |
|---|---|---|
| 11:31:51.062 | 主进程 | `spawn D:\…\Debug\still.exe --desktop-lyrics --frame=696.0,748.0,1100.0,149.71 --reveal=3.0` |
| +0.16s | 子进程 stderr | `Using the Impeller rendering backend (OpenGLESSDF)` ← 引擎已起来 |
| +2.15s | 子进程日志 | `==== still-lyrics 启动 …(windows "Windows 10 Pro")` ← Dart `main()` 已执行 |
| +2.16s | 子进程日志 | `[lyrics] 子进程启动 args=[--desktop-lyrics, --frame=…, --reveal=3.0]` ← 参数收到了 |
| **+2.70s** | 主进程 | **`子进程退出 code=0`** |
| +4.02s | 主进程 | `握手失败：子进程启动后立即退出` → `Bad state` → UI 提示 |

可以确定的事实：

1. **进程起来了、Dart 跑起来了、命令行参数也收到了** —— 不是 `Process.start` 失败，不是路径问题，不是参数解析问题。
2. **退出码是 0** —— 这是「干净退出」。Dart 未捕获异常退出码是 255，原生崩溃是 `0xC0000005` 之类，都不会是 0。
3. 从「打印 args」到「退出」只隔了 **约 0.5 秒**，中间正好是
   `windowManager.ensureInitialized → _safeFrame → waitUntilReadyToShow(设置无边框/置顶/skipTaskbar/show) → runApp` 这一段。
   窗口很可能闪了一下（或还没来得及画第一帧）就没了。
4. **从来没有发出 `ready`** —— `_send('ready')` 是在首帧回调里发的，说明进程在首帧之前就没了。

## 二、根因判定

### 2.1 代码里「退出码 0」只有两个出口（决定性线索）

`lib/desktop_lyrics/lyrics_channel.dart`：

```dart
StdioLyricsChannel() {
  stdin
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(_onLine, onDone: () => exit(0));   // ← 出口 A：stdin 关闭即退出
}

void _onLine(String line) {
  …
  if (map['__close'] == true) exit(0);           // ← 出口 B：收到关闭指令
}
```

* 出口 B 可以排除：主进程此时根本没发过 `__close`（它的 `close()` 发生在 4 秒握手超时之后，
  而子进程在 2.7 秒就没了）。
* 于是只剩 **出口 A：子进程一订阅 `stdin` 就立刻拿到 EOF（`onDone`），自己 `exit(0)`。**

而 `StdioLyricsChannel()` 正是作为 `runApp(...)` 的实参构造的 ——
所以时序严丝合缝：窗口刚准备好 → 构造通道 → stdin 立刻 EOF → 退出，首帧和 `ready` 都没来得及。

### 2.2 为什么偏偏 Windows 会 EOF，而 Linux 不会

Flutter 的 Windows runner 是 **GUI 子系统**（`/SUBSYSTEM:WINDOWS`）程序，`wWinMain` 第一件事就是：

```cpp
if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
  CreateAndAttachConsole();      // AllocConsole + freopen CONOUT$
}
```

两条路径都会动进程的标准句柄：

* 父进程若带控制台（`flutter run`、VS Code 调试、cmd 里启动），子进程 `AttachConsole(ATTACH_PARENT_PROCESS)` 成功，
  控制台会接管标准句柄，`Process.start` 通过 `STARTF_USESTDHANDLES` 传进来的那根**管道读端就被顶掉**；
* Debug 构建 + 调试器在场时走 `CreateAndAttachConsole()`，`AllocConsole` 同样会重置标准句柄。

无论哪一条，Dart 侧的 `stdin` 要么指向一个空的/无效的控制台输入，要么指向已失效的句柄 ——
表现就是**立即 EOF**。Linux 的 runner 没有这套控制台逻辑，管道原样继承，所以一切正常。

> 用户环境恰好两条都踩得上：日志里的路径是 `build\windows\x64\runner\Debug\still.exe`（Debug 构建）。

### 2.3 一个必须同时修的副作用：日志会丢

`AppLog` 用的是 `file.openWrite()` 返回的 `IOSink`（带缓冲），而 `exit(0)` **不会 flush**。
所以子进程日志只留下了启动那两行 —— **「日志里没有报错」并不能证明没有报错**。
（不过退出码 0 这条证据独立成立，仍足以锁定 2.1 的结论。）

### 2.4 顺带确认不是这些原因

| 曾经的怀疑 | 排除依据 |
|---|---|
| `Process.start` 失败 / exe 路径不对 | 子进程确实起来了并打了自己的日志 |
| 命令行参数没传到 | 日志里 `args=[--desktop-lyrics, --frame=…, --reveal=3.0]` 完整 |
| 窗口被摆到屏幕外 | `--frame=696,748,1100,149.7`，在 1080p 屏幕内；且 `_safeFrame` 还会夹回可见区 |
| 「打开后先显形」没生效 | `--reveal=3.0` 已传入；问题在进程活不到 3 秒 |
| 透明导致看不见（上一轮的主修假设） | **这一条被证伪**：窗口是真的没了，不是看不见 |
| Dart 异常 / 原生崩溃 | 退出码 0；且崩溃会在 stderr 留下栈，父进程已经在记 stderr |

## 三、解决方案（按优先级，**待你同意后再动手**）

| 编号 | 方案 | 说明 |
|---|---|---|
| **S1** | **控制通道从 stdio 换成本机回环 TCP** | 父进程 `ServerSocket.bind(InternetAddress.loopbackIPv4, 0)` 取随机端口 + 生成一次性 token，用 `--ipc=127.0.0.1:<port>,<token>` 传给子进程；行协议（`@@STILL_LYRICS@@{json}`）原样复用。完全绕开控制台/句柄问题，三平台同一套。这正是第十轮我提过、当时因「Windows 以前是好的」而搁置的 W2 —— 现在日志把它坐实了 |
| **S2** | **子进程不再「stdin EOF 就自杀」** | 改成：只有收到 `__close`、或 IPC 连接断开且超过 ~5 秒收不到心跳才退出。即使 S1 出问题，也只会变成「窗口在但不更新」，而不是「秒退、什么都看不到」 |
| **S3** | **日志改同步落盘 + 加关键打点** | 每条 `writeAsStringSync(append)` 或写后立刻 flush；并在 `windowManager 初始化后 / waitUntilReadyToShow 返回 / runApp 前 / ready 发送成功失败` 各打一个点。下次再出问题，日志能直接指到行 |
| **S4** | 父进程保留 stdio 作为**降级**通道 | S1 连接失败时回落到 stdin/stdout，并把「用了哪条通道」写进日志 |
| **S5** | Windows 真透明 / 区域穿透 | 仍需自定义 `windows/` runner（`WS_EX_LAYERED/TOOLWINDOW/NOACTIVATE` + DWM + `WS_EX_TRANSPARENT`）。**建议等窗口先能稳定出来之后再做** |

## 四、你现在就能做的两件事（都不用改代码）

### 4.1 临时规避：把窗口模式切到「多窗口」

设置 → 歌词设置 → **桌面歌词窗口模式 → 多窗口**。
这条路走 `desktop_multi_window`，**不经过 stdio**，所以不受本问题影响。
如果切过去窗口就能出来，等于又给 2.1 的结论加一个旁证。
（缺点：同进程两个引擎，Linux 上有 GL 冲突风险；Windows 上一般没问题。）

### 4.2 判别实验：手动起子进程（2 分钟，结论很硬）

在 PowerShell 里，于 `build\windows\x64\runner\Debug\` 目录下：

```powershell
# A 组：带控制台直接跑（stdin 是控制台，不会 EOF）
.\still.exe --desktop-lyrics --frame=200,200,1100,150 --reveal=30

# B 组：把 stdin 接到空设备（立刻 EOF）
.\still.exe --desktop-lyrics --frame=200,200,1100,150 --reveal=30 < NUL
```

预期（若 2.1 成立）：**A 组窗口出现并停留，B 组一闪就退**。
只要这组对照成立，S1 + S2 就是确定可行的修法，不用再猜。

---

## 附：对第十轮结论的修正

第十轮我把 Windows 的「无反应」主要归因于「hover-only 透明导致看不见」，
并据此做了「打开后先显形」。现在日志证明：**窗口是真的没活下来**，
显形那条修改在 Windows 上根本来不及生效（但它本身仍是对的，保留）。
真正的拦路虎是 stdio IPC 在 Windows GUI 子进程里的 EOF。
