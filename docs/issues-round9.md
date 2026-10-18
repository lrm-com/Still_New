# 第九轮问题分析与方案（桌面歌词平台问题 + 列表/歌词 UI 修复）

> 状态：**仅分析，未改代码**。每条都给了代码位置、根因、方案与验证方式。

---

## A. Windows：桌面歌词是半透明而不是全透明（穿透正常）

**代码**：`lib/desktop_lyrics/desktop_lyrics_window.dart:174-181`

```dart
color: _locked && !_hover
    ? Colors.transparent
    : Colors.black.withOpacity(_hover ? 0.5 : 0.32),
```

**根因**：窗口本身确实是真透明的（`WindowOptions.backgroundColor: Colors.transparent` + `Scaffold.backgroundColor: transparent` + `setAsFrameless`），你看到的灰板是**我们自己画的面板底色**——未锁定时恒定 32% 黑，悬停 50%。也就是说「半透明」不是平台限制，是业务默认值。

**方案**
1. 新增设置 `desktopLyricPanel`（枚举）：`none` 全透明 / `hover` 仅悬停显示底板（**建议默认**）/ `always` 常驻底板；再加一个不透明度滑杆 `desktopLyricPanelOpacity`（0–0.8，默认 0.35）。
2. 渲染改为：`show = panel==always || (panel==hover && _hover)`；锁定且未悬停时一律透明（保持现状）。
3. 设置页「桌面歌词」段 + 歌词窗口工具条各给一个入口（工具条上复用现有 ◍ 按钮循环三态）。

---

## B. Linux：桌面歌词背景全黑

**代码**：`linux/runner/my_application.cc:65-70`

```cpp
GdkRGBA background_color;
gdk_rgba_parse(&background_color, "#000000");   // ← 不透明黑
fl_view_set_background_color(view, &background_color);
```

**根因（两层）**
1. **决定性**：Flutter Linux runner 既没有把 FlView 背景设成 `#00000000`，也**没有给 GtkWindow 选 RGBA visual**（`gdk_screen_get_rgba_visual` + `gtk_widget_set_visual`）。没有 alpha 通道的 visual，Dart 侧怎么写 `Colors.transparent` 都会被合成成黑。`window_manager` 在 Linux 不碰 visual，所以 `setBackgroundColor` 无效。
2. **前置条件**：X11 下还需要有合成器在跑（picom / mutter / kwin）。`gdk_screen_is_composited()==false` 时，ARGB visual 也只能得到黑。

**方案**
1. 改 `my_application.cc`：进程是歌词子进程时（环境变量 `STILL_DESKTOP_LYRICS=1`，已有）：
   ```cpp
   GdkScreen* screen = gtk_widget_get_screen(GTK_WIDGET(window));
   GdkVisual* rgba   = gdk_screen_get_rgba_visual(screen);
   gboolean composited = gdk_screen_is_composited(screen);
   if (rgba && composited) gtk_widget_set_visual(GTK_WIDGET(window), rgba);
   gtk_window_set_decorated(window, FALSE);
   gtk_window_set_keep_above(window, TRUE);
   gdk_rgba_parse(&background_color, "#00000000");   // 透明
   ```
2. 把 `composited` 的结果通过 MethodChannel 回报给 Dart：**没有合成器时自动打开 `desktopLyricOpaque`**（深色面板）并在工具条提示「当前桌面无合成器，已回退不透明背景」，而不是给用户看一块黑。
3. 主窗口进程不受影响（仍走原来的不透明路径），避免主界面出现透明/黑边副作用。

---

## C. Linux：鼠标穿透无效

**代码**：`lib/desktop_lyrics/desktop_lyrics_window.dart:89-97` → `windowManager.setIgnoreMouseEvents(want, forward: true)`

**根因**
1. GTK 会在 realize / 尺寸·状态变化后用 `gtk_widget_update_input_shape` **覆盖**掉直接对 GdkWindow 设的 input shape（GNOME 官方讨论明确说明这点）[gnome discourse](https://discourse.gnome.org/t/how-to-create-a-transparent-window-in-gdk-3-that-passes-mouse-events/25202)——这正是「调用返回成功但穿不过去」的典型表现。
2. `forward: true` 在 Linux 是空参数（上游 issue 长期未实现）[window_manager#96](https://github.com/leanflutter/window_manager/issues/96)，Linux 穿透期间**收不到鼠标移动事件**。
3. Wayland 会话下更糟：input region 需要 compositor 配合，且无法 keep-above。

**方案**
1. 在 runner 里自建 MethodChannel `still/lyrics_window`，用 **widget 级** API 实现穿透（GTK 自己的更新会尊重它）：
   ```cpp
   // on:  空区域 → 全窗口穿透
   cairo_region_t* empty = cairo_region_create();
   gtk_widget_input_shape_combine_region(GTK_WIDGET(window), empty);
   cairo_region_destroy(empty);
   // off: 传 nullptr 复原
   gtk_widget_input_shape_combine_region(GTK_WIDGET(window), nullptr);
   gdk_display_sync(gdk_display_get_default());   // 立即生效
   ```
   Dart 侧：Linux 走这个通道，Windows/macOS 继续走 `window_manager`。
2. 同一通道加 `setKeepAbove(bool)`（`gtk_window_set_keep_above`），补上 Linux 的置顶保障。
3. **重要 UX 配套**：Linux 穿透后鼠标事件完全收不到，锁定就没法再用鼠标解锁。需要提供非鼠标出口——建议托盘菜单加「桌面歌词 → 解锁 / 关闭」，并支持一个全局快捷键（见下方问题 Q2）。
4. 检测到 Wayland（`XDG_SESSION_TYPE=wayland`）时，在设置页提示「锁定穿透与置顶在 Wayland 下可能无效」。

---

## D. 全屏歌词：有翻译时译文没有按设置居左

**代码**：`lib/ui/now_playing/lyrics_view.dart:324-330`

```dart
ClipRect(
  child: AnimatedAlign(
    alignment: Alignment.topCenter,   // ← 写死
    heightFactor: show ? 1 : 0,
```

**根因**：`AnimatedAlign` 没设 `widthFactor`，会**撑满父级宽度**并把译文按 `topCenter` 水平居中；父 `Column(crossAxisAlignment: align)` 对它不起作用。`textAlign` 只在译文折行成多行时才体现，所以单行译文永远居中——截图正是这个现象。

**方案**：`alignment` 跟随 `settings.lyricPosition`：`left → Alignment.topLeft`、`center → topCenter`、`right → topRight`。收缩/淡入动画（`heightFactor` + `AnimatedSlide`）保持不变。

### D2（顺带发现，待你拍板）
截图里译文出现两遍：「心中乞求你不要离开 心中乞求你不要离开」。原因是解析器把**同一时间戳的多条翻译**直接 `join(' ')`（`lyrics_service.dart` 的 `group.sublist(1).join(' ')`），当文件里既有「同戳第二行翻译」又有外挂 `.tlrc` / 行内标记时就会叠加重复。
**方案**：join 前做去重（去空白后相同的译文只保留一条），并让外挂翻译**覆盖**而不是追加。

---

## E. 列表有两条滚动条

**代码**：自绘的 `_PositionedScrollbar`（`grouped_song_list.dart:311`）+ Flutter 桌面 `ScrollBehavior` 自动给 `ScrollablePositionedList` 套的系统 Scrollbar（截图里两条粗细不同、长度不同的竖条）。

**方案**：用
```dart
ScrollConfiguration(
  behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
  child: ScrollablePositionedList.builder(...),
)
```
去掉系统那条，**保留自绘那条**（它带拖动浮标与命中区）。

---

## F. 滚动条旁边离散的字母（G / M / T / Z）

**代码**：`grouped_song_list.dart:317-322` 的 `AlphaIndexRail`（`lib/ui/widgets/alpha_index.dart`）。因为只有少数分组存在，字母在竖轨上被居中分散排列，看起来就是几个孤立字母。

**方案**：删掉 `AlphaIndexRail` 的使用与类本体；保留两个等价入口——页头「字母索引」按钮和**点击分组头**弹出的 `showAlphaPicker` 面板（功能已覆盖）。`showAlphaRail` 这个参数名顺带改成 `enableAlphaPicker`，语义更准。

---

## G. 拖到底部时列表后面一大片空白

**代码**：`grouped_song_list.dart:325-330`

```dart
final index = (fraction * (_items.length - 1)).round();
_scroll.jumpTo(index: index, alignment: 0);   // 把最后一项放到视口顶部
```

**根因**：拖到底时把**最后一个条目对齐到视口顶部**，它下面自然就空了一整屏（截图里只剩 2 首歌 + 大片空白）。同时滑块几何 `start = first.index / itemCount` 也没有扣掉「一屏的量」，所以滑块到底和内容到底对不上。

**方案**
1. 用 `_positions` 推算一屏可见条数 `visible`，令 `maxStart = (itemCount - visible).clamp(0, …)`；拖动时 `target = (fraction * maxStart).round()`，**最后一屏用 alignment 贴底**（`jumpTo(index: itemCount-1, alignment: 1 - lastItemFraction)`）。
2. 滑块几何同步改为按 `maxStart` 归一化：`start = first.index / maxStart * (1 - extent)`，保证「滑块到底 = 内容到底」。
3. 顺带校正：`_items` 里分组头比歌曲行矮，按 index 估算会有轻微非线性；可接受（原项目同款做法）。若你要求严格线性，就得换成 `ListView` + `ScrollController`（能拿 `maxScrollExtent`），但要重写定位逻辑，成本更高——默认先不换。

---

## H. 拖动滚动条时的浮标没跟随滑块/鼠标

**代码**：`grouped_song_list.dart:423-427`

```dart
Positioned(right: 22, top: start * 200 + 60)   // ← 魔法数，与轨道高度无关
```

**根因**：`200`、`60` 是硬编码，和实际轨道高度无关，所以气泡会漂到列表右下角（截图里那个大圆 Z）。

**方案**：在 `LayoutBuilder` 里算出 `thumbTop = start * (trackH - thumbH)`、`thumbH`，气泡 `top = (thumbTop + thumbH/2 - 28).clamp(0, trackH - 56)`；拖动时滑块本来就跟手，气泡自然跟鼠标。同时把气泡内容从「当前分组字母」升级为「字母 + 该分组首项标题」更易定位（可选）。

---

## I. 多选模式的浮层移到列表上面

**代码**：`grouped_song_list.dart:189-230`——`SelectionActionBar` 现在是 `Column` 的**最后一个子项**，在列表下方且**挤占**列表高度（`AnimatedSize` 展开时列表会被压扁）。

**方案**：改为 `Stack`：列表铺满，操作条 `Positioned(top: 0, left: 0, right: 0)` 浮在列表**上方**，带圆角 + 阴影 + 轻微模糊；列表顶部加等高 padding（动画同步）避免首行被压住，退出多选时 padding 收回。

---

## 实施顺序建议

1. **D / E / F / G / H / I**（纯 Dart，风险低，可在容器里截图验证）
2. **A**（Dart + 设置项，可验证）
3. **B / C**（需要改 `linux/runner/my_application.cc` 与新建 MethodChannel；容器里能验证「不黑」要看有没有合成器，穿透无法在无 WM 合成环境里验证，仍需你的真机复测）

## 已拍板的三件事（2026-10-17）

1. **多选操作条**：采用「**固定在页头下方（占位式）**」——像一条工具栏插在页头与列表之间，列表整体下移，不做覆盖浮层。
2. **Linux 锁定后的解锁出口**：采用「**托盘菜单 → 桌面歌词 → 解锁 / 关闭**」，不引入全局快捷键依赖。
3. **译文重复**：**一并修**——解析层对同一时间戳的多条译文去重（去空白后相同只留一条），外挂翻译改为**覆盖**而非追加，并补单元测试。


---

## 收口状态（2026-10-17）

A–I 九项**全部已实现**，另修一项实跑新发现（搜索后列表空白）。
验证结论、证据截图与**未验证风险点**统一记在 `docs/alignment.md` 第 14 节，不在此重复。
