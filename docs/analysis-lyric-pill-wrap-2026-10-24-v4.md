# 分析 v4（2026-10-24）—— 歌词气泡宽度与超长行跳动

> 用户图1 `天青色等烟雨 而我在等你` 的灰色圆角矩形应贴合文本长度，不应整行拉满；超长行在 `当前/非当前` 需保持每行词数一致以减跳动。已对照原项目 `github.com/lrm-com/Still/src/App.tsx:4819-4905`。

## 1. 圆角矩形不应突出——应随文本长度

### 原项目做法
```tsx
// App.tsx 4875 / 4847
<span className="inline-block max-w-full rounded-2xl px-4 py-2 ...">
  style={{
    maxWidth: "78%", // wideText 时 80%
    boxSizing: "border-box",
    display: "inline-block",
    overflowWrap: "break-word",
    wordBreak: "break-word",
  }}
>
  <p className="whitespace-pre-wrap">{renderLyricMainText(...)}</p>
</span>
```
- `inline-block + max-w-full + maxWidth 78%`：气泡是**行内块**，宽度 = `文本自然宽度 + px-4*2`，上限 78% 容器，短句如 “天青色等烟雨 而我在等你” 只占中部一小段，不拉满（见用户图1与原项目截图）。
- `px-4 py-2` 是**气泡内边距**，`rounded-2xl`（16px）贴合文本，外层 `<button class="block w-full">` 仅负责点击与对齐（`justifyContent: flex-start/center/flex-end` 按 `lyricPosition`），气泡本身不撑满。

### 现状
- `lib/ui/now_playing/lyrics_view.dart:_LyricLineWidget`：
  ```dart
  Center(ConstrainedBox(maxWidth:860) -> ShaderMask -> ScrollablePositionedList)
    -> AnimatedContainer(margin 3, padding 16/10, radius 16, width: 约束全宽)
        -> Column(crossAxis: align)
            -> main (Text/KaraokeText)
  ```
  `AnimatedContainer` 宽度 = `ConstrainedBox` 减 `sidePad` 后的全宽，短句也撑满，`padding 16` 只是内容边距，视觉上“圆角矩形突出于文字两侧”（用户图1的灰底明显宽于文字）。

### 差值
|  | 原项目 | 现状 |
|---|---|---|
| 盒模型 | `inline-block` 自适应 | `block/AnimatedContainer` 全宽 |
| 约束 | `maxWidth 78%` | `maxWidth 860 + sidePad%` |
| 效果 | 短句气泡短，贴合 | 短句气泡拉满，突出 |

---

## 2. 超长行保持每行词数一致——减跳动

### 原项目做法
```tsx
const activeLyricSize = round(lyricFontSize * lyricScale);
const inactiveLyricSize = round(activeLyricSize * 0.8);
const distantScale = !active && !browsing && lyricDistantView ? max(0.88, 1 - distance*0.018) : 1;
const baseLyricSize = lyricDistantView ? inactiveLyricSize : activeLyricSize;
const lyricScaleRatio = active ? (activeLyricSize/inactiveLyricSize) : distantScale;
// 外层字号用 base（inactive），内层气泡用 scale 放大
style={{ fontSize: `${baseLyricSize*sizeScale}px`, ... }}
inner style={{ transform: `scale(${lyricScaleRatio})`, transformOrigin, willChange: "transform" }}
```
- 布局字号恒为 `inactiveLyricSize`（`60*0.8=48`），当前行仅用 `transform: scale(1.25)` 视觉放大，**不改变布局盒**，换行断点、每行词数与非当前行一致。
- 未激活行用 `distantScale 0.88-1.0` 微缩，亦 via `transform`，不触发布局重排。
- 额外 `rowMinHeight = activeLyricSize*1.15*estimatedMainLines + 18` 固定行高，避免翻译展开/收起时的高度跳。

### 现状
```dart
style: TextStyle(fontSize: active ? fontSize : fontSize*0.8)
AnimatedScale(scale: active||!distant ?1 :1-0.018*intensity)
AnimatedSlide(...)
```
- 直接改 `fontSize`（`60→48`），布局宽度改变，长句在 `48px` 与 `60px` 下断行位置不同：同一句在非当前行 3 行，当前行 4 行，切歌时行高突变 → 跳动。
- `AnimatedScale` 虽也是 `transform`，但外层仍有 `AnimatedContainer(padding)` 与 `AnimatedDefaultTextStyle` 同时改字号，双重布局影响；`distant` 的 `scale 0.982` 幅度过小（原 0.88-1.0 按 distance 线性）。

### 结论
- 原项目“先按非当前行排版，再用 GPU `scale` 放大当前行”是**为保换行稳定**；现状“直接换字号”是跳动主因。

---

## 建议（保持现有交互，仅对齐原项目）
1. 气泡改 `Wrap/Align + IntrinsicWidth` 或 `Container` 的 `constraints: BoxConstraints(maxWidth: 0.78*viewportWidth)` + `display: inline-block` 语义，`padding px-4 py-2` 仍在气泡内。
2. 布局字号固定 `inactiveLyricSize`，当前行 `Transform.scale(active/inactive)`，移除 `fontSize` 直接切换；`rowMinHeight` 预估固定。

> 仍为“先分析不动代码”，确认后按 1→2 落改。
