# 回归分析 v2（2026-10-24）—— 封面回位/底栏开合/频谱偶发空白/全屏歌词无滚动条

> 分支 `arena/a6229d2e-still-new @ 0dc8671`（已含 `PR#5` 彻底版）。用户反馈：封面全屏→回位后固定在左上角（图1）、底栏无歌时点不开、关闭不应点封面、频谱偶发不显示、全屏歌词无滚动条。

---

## 1. 封面回位后卡在左上角（固定错误位置）

### 现象
- 点击封面进全屏正常，退回后封面既不在底栏 `56×56` 槽位，也不在 `mix/cover` 居中位置，而是固定在 **标题栏附近 (约 24,0)**，与底栏无关（截图：盖住左上角 `Still` logo）。

### 现状代码
- `NowPlayingController.placement` 的 **fallback**：
  ```dart
  final footer = _footerSlot ?? const Rect.fromLTWH(24, 0, 56, 56);
  if (!_open || layout == LyricsLayout.lyrics) return CoverPlacement(rect: footer, radius: 10, elevation: 2);
  ```
  `24,0` 是 Stack 局部坐标的左上（标题栏区域）。
- `FooterCoverSlot._report` 现为 **Stack 局部坐标**（遍历 `RenderStack` 相减），`updateFooterSlot` 写入 `NowPlayingController._footerSlot`。
- `CoverLayer` 彻底版为 **单驱动 Stateful**：`_from/_to + AnimationController(360ms)`，`_maybeAnimate` 在 `build` 内被 `watch(placement)` 触发并 `forward()`。

### 根因链
1. **首次退回时 `_footerSlot` 短暂为旧值或 `null`**  
   全屏关闭瞬间 `AppShell` 的 `AnimatedOpacity(bottomBar 0→1)` 仍在 240ms 淡入，`BottomBar` 的 `FooterCoverSlot` 虽在树上但其 `RenderBox` 的 `hasSize == false` 一帧（布局抖动时尺寸未定），`_report` 因 `!hasSize` 直接 `return`，`_footerSlot` 未更新，仍是上一次的 `mix` 中心或 `null`。`placement` 的 `footer` 分支于是取到 **旧中心** 或 **fallback (24,0)**。
2. **单驱动的 `build` 内开动画**  
   `_maybeAnimate` 在 `build` 期间调用 `_ctrl.forward()`（`setState` 阶段违规），Flutter 会把此次 `forward` 推迟到下一帧，首帧 `AnimatedBuilder` 的 `curRect` 仍取 `_to.rect`（即 `24,0`），随后一帧才开始插值，但 `FooterCoverSlot` 的新 `offset` 已在下一帧才写入，控制器已以 `24,0` 为起点插向新 `footer`，视觉上“卡在左上”一拍后才跳。
3. **防抖阈值 0.5px 误过滤小位移**  
   `updateFooterSlot` 对 `<0.5px` 抖动直接 `return` 不 `notify`，窗口最大化/全屏切换时 BottomBar 从 `Positioned(bottom:0)` 到可见的位移可能分多帧逐步到位，首帧位移 <0.5px 被吞，`placement` 持续 `24,0`。

### 验证
- 截图封面圆角 `~10`、尺寸 `56`、阴影 `2`，正是 `footer` 分支的 `radius 10 / elevation 2`，不是 `cover/mix` 的 `24/8`。

---

## 2. 底栏开合逻辑与预期不符

### 预期（用户原则）
- **不管有无歌曲**：点 **底栏封面 / 标题 / 艺术家** 都应 **打开** 全屏歌词。
- **关闭**：点 **底栏标题 / 艺术家** 关闭；**点封面不关闭**（封面只开）。

### 现状
- `BottomBar._FooterInfoArea`：
  ```dart
  song == null
    ? Column(静听/此刻有声) // 无 InkWell
    : _FooterInfoButton(song: song, onTap: np.toggle, open: isOpen)
  ```
  `song == null` 时 **无点击**，违背“不管有没有播放音乐”。
- `_FooterInfoButton` 的 `onTap: np.toggle` 与 `CoverLayer(GestureDetector onTap: np.toggle)` **共用 `toggle`**，封面既开又关，与“关闭没有点击封面的”冲突。
- `AppShell` 的 `BottomBar` 包 `AnimatedOpacity(opacity: isOpen&&!hudVisible?0:1) + IgnorePointer`，HUD 藏时底栏整体不可点，但 `CoverLayer` 在 Stack 最顶层仍可点封面，导致“只有点上面的封面/标题才能开”——用户说的“上面”即 `CoverLayer` 居中态的封面/标题（`FullscreenLyrics.titleRect`），而底栏标题此时 `IgnorePointer` 失效。

### 建议
- 底栏 `song==null` 也包 `InkWell(onTap: np.open)`；`_FooterInfoButton.onTap` 改 `open ? close : open` 的定向调用，封面只 `open` 不 `close`。
- HUD 藏时保留 `FooterCoverSlot` 的 `hitTest`（分层淡出：进度/传输键跟 HUD，信息区常驻）。

---

## 3. 频谱“有时候突然不显示”

### 现状
- `PlayerService._bindEngine` 优先 `MpvKitEngine`，失败回落 `MediaKitEngine`（合成）。`MpvKitEngine.supportsSpectrum == true` 恒真，`readSpectrum`：
  ```dart
  if (frame == null) return null;
  if (!_playing) return Float64List(bars); // 全 0
  // 重采样 frame.bands (64段) -> bars
  ```
- `SpectrumView` 的 `Ticker` 仅在 `engine.supportsSpectrum && playing` 时 `start()`，`_onTick`：
  ```dart
  final real = engine.readSpectrum(bars);
  if (real != null && real.length==bars) { /* 插值 */ } else { _peaks = Float64List(bars); }
  _values = next; setState()
  ```
  `real == null` 时 `next` 保持 `Float64List(bars)` 全 `0`，`_paintBars` 的 `h = max(2.0, values[i]*maxH)` 仅 `2px` 点，视觉上“空白”。

### 根因
1. **首帧/切歌间隙 `lastFft == null`**：`MpvKitEngine` 订阅 `stream.fft` 后首帧约 `33ms` 才到，切歌 `_player.open` 后 `duration==0` 到 `fft` 首帧间约 `100-300ms` 空窗，UI 判 `null` → 空白。
2. **暂停/缓冲时 `_playing==false`**：`readSpectrum` 返回全 `0`，`Ticker` 仍转但画 `2px`，用户体感“突然不显示”。
3. **备用引擎回落**：原生库缺失时回落 `MediaKitEngine` 的合成谱（`falloff+sin+jitter`），两者 `bandCount` 不同（64 vs 按需），`EqPage` 的 `Chip` 文案已区分“真 FFT”/“试验性”，但 `SpectrumView` 未对 `null→0` 做淡出，切换瞬间闪白。

### 建议
- `readSpectrum` 在 `frame==null` 时返回上一次缓存帧的指数衰减 `prev*0.92`，而非 `null/0`。
- `Ticker` 在 `playing==false` 时保留最后一帧并淡出，而非清零；`supportsSpectrum` 在 `MpvKit` 未就绪时短暂 `false` 隐藏而非画空。

---

## 4. 全屏歌词不显示滚动条

### 现状
- `LyricsView` 用 `ScrollablePositionedList.builder`（`scrollable_positioned_list`），外层仅 `ShaderMask(淡出) + Center/ConstrainedBox`，**未包 `Scrollbar`**。
- `itemBuilder` 的 `itemCount = lines.length + 2` 头尾各 `SizedBox(220)` 占位，`Center` 使列表内容居中，`NotificationListener<UserScrollNotification>` 只用于“用户滚动 4s 后恢复自动滚动”。
- `FullscreenLyrics` 的 `lyricsRect` 由 `NowPlayingController.mixHorizontalGeometry / mixVertical` 计算，`LyricsView(maxWidth:860)` 在 `AnimatedPositioned` 内，`ShaderMask` 上下 `0.0/0.12/0.86/1.0` 透明渐隐，滚动条即便存在也会被 `ShaderMask` 的 `dstIn` 裁成透明。

### 根因
- `ScrollablePositionedList` 本身 **不带原生滚动条**，需显式 `Scrollbar(controller: ItemScrollController.scrollOffsetController)` 或 `RawScrollbar` 包裹；当前未包，故全屏下“看不见可拖条”。
- `ShaderMask` 的 `stops [0,0.12,0.86,1]` 把列表顶部 12% 与底部 14% 压透明，滚动条若跟列表同父也会被一并淡出。
- `ItemPositionsListener` 未暴露 `scrollOffset` 给 `Scrollbar`，`thumbVisibility` 无法计算。

### 建议
- 在 `LyricsView` 外包 `Scrollbar(theme: primary, thumbVisibility: hover)`，`controller` 换 `ScrollablePositionedList` 的 `ScrollController` 或自管 `ScrollController`，`ShaderMask` 仅作用于列表内容而非滚动条层。

---

> 以上均为分析不动代码，确认后按 1→2→3→4 顺序一次性修透。
