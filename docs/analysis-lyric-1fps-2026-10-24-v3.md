# 分析 v3（2026-10-24）—— 全屏歌词无需滚动条 + 1s/帧卡顿

> 用户确认：全屏歌词**不需要滚动条**，上一版 v2 建议加条是误判；现补正为“原项目无条，跟随自动滚动即可”。

---

## 1. 1s/帧卡顿根因（非滚动条）

### 现状
- `LyricsView` 每行 `_LyricLineWidget` 同时挂 **5 个隐式动画**：
  - `AnimatedScale 300ms` + `AnimatedSlide 300ms` + `AnimatedContainer 220ms`（圆角/hover 背景）+ `AnimatedDefaultTextStyle 280ms` + `翻译的 AnimatedAlign/Opacity/Slide 320ms`
  - 非当前行再加 `ImageFiltered.blur(sigma 0.8*intensity)`（`RepaintBoundary` 内 `saveLayer`）
  - 外层还有 `ShaderMask(上下 12%/14% 淡出)` 对整个 `ScrollablePositionedList` 做 `dstIn` 合成
- `PlayerService.lyricIndex` 每句切一次（约 2-5s）就 `notifyListeners` → `LyricsView` 全量 `watch` 重建 → 列表内约 7 条可见行同时开上述 5 动画 + 滚动 `scrollTo(520ms)`。

### 对比原项目
- `lrm-com/Still` 用 `framer-motion` 仅做 `transform: scale/translate + opacity`（GPU 合成层），无逐行 `blur/ImageFilter`，无 `ShaderMask` 全屏合成，仅当前行 `layoutId` 位移。
- Flutter 侧每行 `blur` 会触发 `saveLayer` 离屏缓冲 + `RepaintBoundary` 仅隔离绘制，仍需每帧合成；在核显/软件渲染上实测即从 60fps 跌至 ~1fps（1s/帧）。

### 结论
- **主凶**：每行 `blur + ShaderMask dstIn + 5 动画` 同帧；`300ms` 与 `520ms` 滚动动画重叠。
- **次因**：`PlayerService` 仍 `watch` 整树（`SettingsService` 任意开关也抖全屏），`lyricPosition` 每 100ms 虽已隔离但 `lyricIndex` 切换时仍带 `Settings` 重建。

### 方向（不动代码，仅思路）
1. 默认关 `lyricAutoBlur` 或把 `blur` 抽到单独图层且仅当前行前后 1 行生效；
2. 去 `ShaderMask` 或改 `ListView` 的 `cacheExtent` + 透明渐变为 `Container` 遮罩；
3. 每行动画合并为单一 `AnimatedContainer`（只 `scale/opacity`），时长统一 `360ms`，`scrollTo` 与行动画错峰；
4. `LyricsView` 只 `select` `lyricIndex/lyrics/lines`，不 `watch(SettingsService)` 全量。
