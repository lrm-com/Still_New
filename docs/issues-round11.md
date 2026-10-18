# 第十一轮（2026-10-18）：桌面歌词通道重构 + 界面靠齐原项目

本轮不是打补丁，是把桌面歌词的**进程间通道整层换掉**，并把歌词窗口的界面
逐项对齐原项目 `public/desktop_lyrics.html`。

## 一、根因回顾（见 `issues-round11-windows.md` 的完整日志分析）

用户 Windows 实机日志两次复现，时间线一致：子进程起来了、Dart `main()` 跑了、
参数也收到了，**2.7 秒后以 `code=0` 干净退出**，从没发出 `ready`。
代码里能产生「退出码 0」的只有两处，排除 `__close` 之后只剩一处：

```dart
stdin…listen(_onLine, onDone: () => exit(0));   // ← stdin 一 EOF 就自杀
```

Windows 的 Flutter runner 是 GUI 子系统程序，`wWinMain` 开头会
`AttachConsole(ATTACH_PARENT_PROCESS)`（父进程带控制台时成功），Debug + 调试器在场
时还会 `AllocConsole()`。两条路径都会重绑标准句柄，`Process.start` 传进去的管道读端
当场作废 → `stdin` 立刻 EOF → 子进程自杀。Linux runner 没这套逻辑，所以只有 Windows 挂。

## 二、这一轮改了什么（彻底版，不是补丁）

### 1. 控制通道：stdio → 本机回环 TCP（新文件 `lib/desktop_lyrics/lyrics_ipc.dart`）

* 父进程 `ServerSocket.bind(127.0.0.1, 0)` 取内核分配的随机端口 + `Random.secure()`
  生成一次性令牌，用 `--ipc=127.0.0.1:<port> --token=<一次性令牌>` 传给子进程。
* 协议：换行分隔 JSON，**每条都带协议版本 `v`**，类型 `t` ∈
  `hello / welcome / reject / ready / state / cmd / ping / pong / bye`。
* 只接受**第一条带正确令牌**的连接，后来者直接断开（回环端口同机谁都能连）。
* 版本或令牌不对 → 回 `reject` 并断开（新旧版本混跑会被直接拦住，而不是跑出怪行为）。
* 父进程每 2 秒 `ping`，子进程 `pong`；子进程 12 秒收不到任何消息 → 判定链路丢失。
* stdout / stderr 从此**只是日志**，父进程持续读走（防管道写满卡死），不再承载协议。

### 2. 退出规则：删掉「某个流 EOF 就 exit」

子进程现在**只有三个**退出理由，且每个都有专属退出码：

| 码 | 含义 |
|---|---|
| 0 | 收到 `bye`，正常关闭 |
| 10 | 没拿到 `--ipc/--token` |
| 11 | 连不上本机回环端口（安全软件拦截等） |
| 12 | 握手被拒（令牌 / 协议版本不匹配） |
| 13 | 连接断开或心跳超时（父进程没了） |
| 14 | 窗口初始化抛异常 |

父进程把退出码翻译成人话（`LyricsExitCode.describe`），直接显示在 SnackBar 上。

### 3. 启动分四个有名字的阶段，失败各报各的

`bind` → `spawn` → `link`（握手，10s）→ `ready`（首帧，8s），每步写日志。
以前整个过程只有一句「启动失败」，这正是 Windows 问题查了两轮的原因。

### 4. 子进程看护（新增）

子进程**非预期**退出且用户仍希望它开着时自动重启，60 秒内最多 2 次、退避 0.4/0.8s；
超出则停手并把原因写进 `lastError`，不再出现「起不来 → 重启 → 再起不来」的死循环。

### 5. 日志同步落盘（`lib/services/app_log.dart`）

旧实现用带缓冲的 `IOSink`，`exit()` 不 flush —— 崩溃前最关键的几行全丢了，
所以那份 Windows 日志只剩两行，看起来像「什么都没发生」。
现在改用 `RandomAccessFile` + `writeStringSync` + `flushSync`，并且初始化之前的日志
先进内存队列、拿到文件后补写。

### 6. 歌词窗口界面逐项对齐原项目 `public/desktop_lyrics.html`

| 项 | 原项目 | 本轮实现 |
|---|---|---|
| 面板 | `min(760px,100%)`、min-height 88、padding 12/14、圆角 18、1px rgba(255,255,255,.16) 边、rgba(8,10,18,.58) 底、blur 18 | 同（blur 用 `BackdropFilter`，底色不透明度沿用设置项） |
| idle / 锁定 | 整块透明：无边框、无底色、无模糊 | 同 |
| 顶栏 | 三栏 grid：封面 40 + 标题 13/700 + 「艺术家 · 专辑」11px(白 66%) ∥ 上一首 / 播放(36) / 下一首 ∥ 锁定 / 设置 / 关闭 | 同 |
| 按钮 | 28 圆形，白 16% 边 + 白 8% 底，播放组 30 / 播放键 36，hover 边框白 42% | 同 |
| 歌词区 | 绝对定位两行，第二行 `top = round(字号×1.48+5)`，行高 ×1.5 | 同 |
| 切换动画 | 新行自下 24px 淡入、旧行上移 24px 淡出，440ms `cubic-bezier(.22,1,.36,1)`，520ms 后移除 | 同 |
| 长行滚动 | 进度 30% 后按比例平移，终点提前 0.8s | 同 |
| 第二行 | 开翻译且有译文 → 译文，否则下一句（`doubleLine` 关则无） | 同 |

**删掉的东西**（原项目歌词窗口上没有，按「原项目没有的 UI 元素默认删除」）：
字号键、逐字键、切换动画键、翻译键、不透明背景键 —— 全部移到设置页。
**新增**：齿轮「桌面歌词设置」键（把主窗口叫到前台并翻到设置页），这是原项目有的。

两处刻意偏离原项目，都是用户已经拍过板的口径：

1. **悬停即显示、移开即隐藏**；原项目是「指针停 1 秒也自动隐藏」。
2. **锁定时鼠标穿透**，只给顶栏那块「挖洞」保持可点（原项目锁定 + 悬停是整条顶栏可点，
   这里口径一致，只是多了真穿透）；Wayland 下仍以托盘菜单兜底。

### 7. 窗口高度自适应

双行 + 大字号时旧的 150px 默认高度装不下，会抛 RenderFlex overflow 并切掉半行。
现在：歌词区可收缩（不再 overflow），窗口按内容**只长不缩**（上限 420px），
新装默认高度 150 → 190。

### 8. 顺手修掉的网页预览致命 bug

`still_preview.html` 里 `const PLAYLISTS` 声明了**两次**，整个 `<script>` 是
SyntaxError —— 预览页的所有交互其实都没跑起来。已合并为一份数据源。
预览的桌面歌词面板同步换成新结构 / 新样式，被移走的四个开关在设置页补齐。

## 三、验证（Linux，Xvfb + openbox）

* `flutter analyze` → **No issues**
* `flutter test` → **78 全绿**（新增 `test/lyrics_ipc_test.dart` 10 条，全部跑真实 socket：
  正常握手全链路 / 错误令牌被拒 / 只接一条连接 / `bye`→0 / 父进程消失→13 /
  心跳在就不自杀 / 心跳停了就判定丢链 / 编解码与参数解析 / 退出码文案）
* `flutter build linux --debug` → ✓
* 实跑日志（`~/.local/share/com.lrm.still/logs/still.log`）：

```
bind ok → 127.0.0.1:38711
spawn … --desktop-lyrics --frame=… --reveal=3.0 --ipc=127.0.0.1:38711 --token=***
[lyrics] stage=args → stage=connect → ipc: connect #1 → hello 已发出，等 welcome
link ok（子进程已握手）        ← spawn 后约 1.0s
[lyrics] stage=window → stage=runApp → stage=ready（首帧已出）
子进程就绪
```

* 锁定态客观判定（`xdotool getmouselocation` + `xwininfo`）：

```
锁定 | 光标 (700,200) 歌词正中 → X 窗口 160,90 1280x820 = 主窗口   ⇒ 穿透生效
锁定 | 光标 (1073,126) 顶栏    → X 窗口 240,80 1100x190 = 歌词窗口 ⇒ 挖洞生效
```

* 截图：`docs/shots/v11_lyrics_hover.png`（悬停顶栏）、`v11_lyrics_idle.png`（移开后隐形）、
  `v11_lyrics_locked_hover.png`（锁定 + 悬停：面板透明、顶栏仍在）。
  容器内没有合成器，透明被画成黑块（子进程自动回退成不透明面板），这是环境限制不是 bug。

## 四、未验证的风险点（必须如实列出）

1. **Windows 上没有实机验证**：仓库里没有 `windows/` 目录（用户用 `flutter create` 的原版
   runner）。新通道在原理上绕开了 EOF 问题，并在 Linux 上跑通，但 Windows 的首次确认要靠用户。
2. **Windows 真透明 / 区域穿透仍未做**：需要自定义 runner（`WS_EX_LAYERED/TOOLWINDOW/NOACTIVATE`
   + DWM + `WS_EX_TRANSPARENT`）。本轮只保证窗口能稳定出来。
3. **macOS 完全没有验证**，仓库也没有 `macos/` 目录。
4. **自动重启**只在 Linux 上通过代码路径审查 + 单测覆盖通道层，没有真的造一次子进程崩溃来跑。
5. 安全软件若拦截 127.0.0.1 回环连接，会退化成 `exitCode=11`（有明确提示），
   但目前没有自动回退到其它通道的机制。
