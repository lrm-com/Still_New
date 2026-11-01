# 全屏动画、HUD 与歌词时钟修订

## 修改

- 根 Stack 的内容区、全屏层、底栏、共享封面分别使用稳定 Key。插入/删除全屏覆盖层不再依赖无 Key 节点的位置匹配。
- 移除全屏上方重复的应用顶栏；主内容区顶栏在全屏期间也不绘制。全局返回只操作内容区 Navigator。
- 全屏模式按钮恢复 top=0，提供独立“收起全屏歌词”按钮；Esc、封面和标题原有关闭入口保留。
- 整条底栏（包括背景、边框、信息区、窄布局控制）用 HudVisibility 整体淡出。全屏歌曲信息同样使用此包装；纯歌词布局中的底栏封面也跟随 HUD，主舞台封面不隐藏。
- 根 MouseRegion 接收鼠标移动，包括覆盖底栏/共享封面的区域，统一重置 HUD 定时器。隐藏时忽略操作与语义，但保留布局和组件状态。
- 逐字绘制默认关闭 300ms preRoll；桌面行索引取消 300ms lookahead。用户设置的歌词偏移仍然保留。
- 两处歌词视图共用 LyricClock：以播放位置为锚，按倍速插值，小偏差在 500ms 内限速校准并保持单调；暂停、显式重置、倍速变化和超过240ms的偏差重新对齐。并非音频输出延迟自动测量，不保证不准确歌词源也可逐字对齐。

## 回归测试（已添加，未执行）

- cover_transition_test.dart：真实 CoverLayer 在条件覆盖层插入后保留 State，检查中间矩形、补位进度、快速反向、纯歌词不补位；HUD 隐藏不改变尺寸且禁用操作。
- lyric_clock_test.dart：词起点前不高亮、小偏差逐帧不回退、暂停/倍速/跳转/显式偏移重置。

## 已执行检查

- python3 tools/check.py：通过。
- git diff --check：通过。

## 未验证

当前沙箱无 Flutter/Dart SDK，没有执行 flutter analyze、flutter test、Windows 编译或实际听音校准。新增测试不得视为已通过。

Windows 验收：连续展开/收起、100ms 内反向、四种布局切换、缩放窗口；鼠标在歌词/底栏/封面区域移动后停止，检查 HUD 全部同步淡出并可再次唤醒；确认全屏无应用顶栏，模式按钮恢复原位；用已知准确逐字歌词检查正常/倍速/暂停恢复/跳转及正负用户偏移，全屏与桌面表现一致。

## 后续：基础排版、设置复用、滑块及托盘

- 对照 BetterLyrics `dev` 的 LyricsStyleSettings 和原版 Still 的 MaterialSlider（Material Web 2.4）实现。非 EQ 浮标在**手柄**悬停/聚焦/拖动时显示当前值，不沿轨道预览任意值。
- StillSlider 用 OverlayPortal + CompositedTransformFollower 提供跟随手柄的圆角带尖角浮标，禁用不显示，EQ 继续 opt-out；底栏进度复用该组件，标签为当前时间。控件使用显式轨道几何，避免浮标与手柄错位。
- 设置页和全屏弹窗共用 FullscreenLyricsSettingsPanel；弹窗有独立 ScrollController，明确高度、6px 滚动条以及24px右侧空槽；窄布局设置项上下排列。
- 新安装/恢复默认的原文/翻译基准48/24逻辑像素、字重700、当前行位置50%；这些数值是 Flutter 基准，不是直接复制 WinUI 24/12。已有用户配置不覆盖。基础默认定义集中于 FullscreenLyricDefaults。
- 歌词基于 LayoutBuilder 的实际可用高度缩放，边距按实际可用宽度计算；统一普通/逐字文本行高1.26，翻译透明度60%、未播放逐字30%，移除按22字符估算行数造成的额外空白和78%固定文本宽度限制。现有特效开关不扩展。
- Windows 托盘图标通过可执行文件位置解析实际资源路径，记录注册日志，失败最多5次延时重试，重复init允许恢复。runner监听TaskbarCreated并通知Dart在Explorer重启后重新注册；菜单更新异常不再阻断其他系统集成。
- 新增 slider_hover_test.dart、fullscreen_defaults_test.dart，**未运行**。Windows托盘恢复同样**未实机验证**，这些修改并不证明已确定原用户机器上托盘丢失的唯一原因。
