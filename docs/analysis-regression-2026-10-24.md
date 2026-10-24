# 回归分析（2026-10-24 晚）— 先分析不动代码

> 分支 `arena/7eb42900-still-new` 基于 `18d1a09 Merge PR#4`，已含 P0 高频隔离与合成频谱。以下逐条对用户新反馈做根因定位。

---

## 1. 底栏在全屏歌词打开时不再跟 HUD 一起显隐

### 现状
- **改前（原设计）**：`shell.dart:218` `AnimatedOpacity(opacity: hud?1:0) + IgnorePointer(ignoring:!hud)`，底栏与 HUD 同显隐。
- **改后（本次 P0）**：改为 `opacity: isOpen&&!hud ? 0.92 : 1` 且无 `IgnorePointer`，底栏常驻可点。

### 根因
- 为修复“HUD 藏起时点底栏封面/标题无反应”（`#3`），把“一起淡出”改成“常驻”，牺牲了原有“HUD 淡出就该沉浸”的视觉语义。
- 用户现在要“沉浸”，所以认为回归：全屏时底栏就不该在。

### 取舍
- **要沉浸**：得让底栏再跟 HUD 一起 `opacity 1→0`，但点击盲区必须用另一种方式保留——把进度条/主按钮区淡出，**信息区（封面+标题）保持 0.92 可点**，或留 4px 热区 hover 即 `revealHud`。
- **要可点**：就接受底栏常驻，仅让频谱/标题块随 HUD 淡。

> 建议：分层淡出（进度+传输键随 HUD，信息区常驻），既保留沉浸又不丢关闭路径。

---

## 2. M3 浮标没出现；滑块变粗、柄变大

### 现状截图对照
- **图一（期望）**：轨细（约 3px）、柄小（直径 ~20px，radius 10）、刻度文字 `0.1x` 等在轨下居 `比例` 位置，浮标只在拖动时出现，贴柄无缝隙，圆角矩形。
- **本分支 `still_slider.dart`**：`trackHeight 4`、`thumb Radius 12 (24px 直径)`、`overlay 24`、`showValueIndicator: onlyForContinuous`、`shape: Rectangular`。

### 根因 3 合 1

1. **浮标消失**：`StillSlider` 在 `倍速/歌词偏移/音量` 三处均有 `divisions`（29/100…），`onlyForContinuous` **只对 continuous（divisions==null）生效**，离散滑块恒不显示。之前 `always` 能显示，现改成 `onlyForContinuous` 后离散场景直接无气泡。这就是“M3 浮标呢”。
2. **变粗变大**：`track 3→4`、`thumb 10→12`、`overlay 20→24` 为贴 M3 规范而加，但原项目 `md-slider` 本就 `3px 轨 + 20px 柄`（`handle 20px hit area`），用户体感“偏粗”。
3. **贴合感**：`RectangularSliderValueIndicatorShape` 本身 gap 较小，但 `Paddle` 的梨形 gap 已去掉，真正的缝隙来自 `overlay 24` 的浅 halo 与 `valueIndicatorColor: primary` 在拖动前无阴影，看起来仍悬浮。

### 建议
- `StillSlider` 按 `divisions==null ? onlyForContinuous : onlyForDiscrete` 选择 `showValueIndicator`，或统一 `always` 但仅在 `onChangeStart→End` 期间高亮。
- 轨/柄回 `track 3 / thumb 10 / overlay 20`，`valueIndicatorTextStyle 13→12`，`shape` 保持 `Rectangular`（M3），`gap` 2px 已够贴合。
- 若要完全对齐原项目“歌词偏移”弹窗的滑块，保持 `RoundedRectSliderTrackShape` 不变。

---

## 3. 窗口全屏后封面不在底栏；点击封面飞进全屏时先变圆再回方（收回无此问题）

### 现象拆解
- **不在底栏**：点 `window_manager.setFullScreen` 后，`FooterCoverSlot._report` 的 `localToGlobal(Offset.zero)` 在无边框全屏下坐标突变（标题栏 44px 消失 + 窗口屏幕偏移归 0），但 `updateFooterSlot` 的 0.5px 防抖 + `addPostFrameCallback` 一帧延迟，导致 `CoverLayer.placement` 在一帧内仍用旧 `footer = (24,0)`（首帧 fallback 在屏幕顶部），视觉即“不在底栏”。
- **先变圆**：`CoverLayer` 现在 `AnimatedPositioned(矩形)` 360ms + `AnimatedContainer(圆角/阴影)` 360ms **双驱动不同 ticker**，前进时 `radius 10→18` 先起跳而 `size 56→~360` 滞后半帧，`radius/size` 瞬时 0.25→圆形；收回时 `size` 先缩、 `radius` 后跟，轨迹相反所以不显圆。这是两套隐式动画不同步的经典问题。

### 根因链
1. `FooterCoverSlot` 用 `localToGlobal` 非 `ancestor: Stack`，全屏坐标系切换时误差。
2. `placement` 的 `footer fallback (24,0)` 在 `stage` 变大时暴露。
3. `radius` 与 `rect` 分属两个 `ImplicitlyAnimatedWidget`，非同一 `AnimationController` 驱动。

### 建议
- `FooterCoverSlot` 改 `localToGlobal(Offset.zero, ancestor: overlay)` 或用 `CompositedTransformTarget/Follower` 统一 Stack 系。
- `CoverLayer` 改单 `TweenAnimationBuilder<Rect>` 同驱 `rect+radius+elevation`，或用 `AnimatedPositioned` 包 `PhysicalModel` 并用 `LayoutBuilder` 算相对圆角 `radius/size` 保持比例。

---

## 4. 频谱不真实、看出规律

### 现状
- `media_kit_engine.dart: readSpectrum` 为 **合成**：`basePhase = position/400 + tick*0.12`，`sin(phase*(0.6+f*2.2))` + `sin(phase*2.1)` + `falloff=(1-f)^0.7` + 6 柱 `beat = sin(phase*0.8)`，随机仅 `0.12`。
- 人眼对 `sin` 的周期极敏感，6 柱低频同相 `beat` 更让规律外露。

### 说明
- 本就是 `mpv_audio_kit` 前的过渡方案，`docs/analysis-track-info` 已标“试验性合成”。
- 真 FFT 的能量是 `bands: log-spaced + attack 0.5 / release 0.1` 的指数平滑，绝不重复相位。

### 建议
- 短期：提高随机权重 `0.12→0.28`，`basePhase` 加 `hash(position+tick)` 扰动，低频 `beat` 去同相。
- 长期：切 `mpv_audio_kit` `player.stream.fft → Float32List bands`，`SpectrumView` 的 `smoothing/peakHold` 已就绪，直接替换即可。

---

## 5. 有时点歌无法播放

### 排查清单（按概率）
1. **_playToken 竞态 + P0 隔离的副作用**：`_onPosition` 去掉 `notifyListeners` 后，`duration/durationStream` 仍在 `notify`，但 `positionNotifier` 的 `progressNotifier` 改为 `ValueNotifier` 后，若 `seek` 期间 `duration==0`（切歌首帧），`progress = position/duration` 得 `0`，`Slider` 的 `onChanged: hasSong ? seek(duration*v) : null` 在 `duration==0` 时误判为无歌，导致拖动无效，用户误以为“点不动”。另一分支：快速双击两首时 `_playAt` 自增 `token`，前一次 `engine.open` 的 `await` 期间第二次已 `open`，第一次 `token!=playToken` 早退但 `media_kit` 的 `Player.open` 已切流，第二次的 `completed` 事件被第一次的残留 `done` 触发，直接 `next(auto:true)` 跳走，看似“没放”。
2. **路径大小写/分隔符**：`scanner.dart` 用 `p.normalize`，而 `LibraryService.init` 的索引用原始 `path`，Windows 大小写不敏感但 `Song.path` 的 `ValueKey` 区分，导致 `playQueue(list, startIndex: idx)` 的 `idx<0` 时从 0 播，用户点的是第 5 首却从头放。
3. **文件占用/解码失败静默**：`MediaKitEngine.open` 的 `NativePlayer.open` 抛 `PlatformException` 时未 `try/catch` 上报 UI，`_ Subs completedStream` 只处理 `done==true`，解码失败时 `playing==false` 且无 `SnackBar`，用户只见封面不动。
4. **clearQueue 真清空后**：`current==null` 时 `BottomBar._FooterInfoButton` 显示“静听/此刻有声”，但 `playQueue` 的 `shuffle` 分支仍用旧 `_shuffleOrder`，`_index` 已 `-1`，`next()` 取 `_shuffleOrder.first` 越界无响应。

### 建议
- `_loadAndPlay` 的 `await engine.open` 包 `try/catch`，失败 `SnackBar: 无法播放 <baseName>（不支持的编码/文件被占用）`。
- `playQueue` 的 `playSong` 用 `p.normalize` 统一比对 `path`，并在 `clearQueue` 后重置 `_shuffleOrder/_lastInsertIndex`。
- 给 `positionNotifier` 的 `duration==0` 场景加 `hasSong` 的禁用态提示。

---

## 小结
- 1/2/3 均为 **P0 性能隔离的副作用回归**，可分别按“分层 HUD”“离散/连续 indicator”“单驱动封面”在一次提交内修完。
- 4/5 属 **过渡实现**，需一次切换到 `mpv_audio_kit` 才能根治规律谱与偶发不播。

> 本文只分析不动代码，确认后按上述 5 节开干。
