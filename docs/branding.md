# 应用图标 / Logo（对齐原项目）

素材全部取自原项目 `lrm-com/Still`：

| 来源 | 内容 |
|---|---|
| `logo/Still_logo/Still_logo.png` | 透明底、青色手写体 "Still"（S 由一个音符构成） |
| `logo/Still_logo_black/Still_logo_black.png` | 黑底亮青版（原项目在**深色**主题下用它） |
| `logo/Still_logo_white/Still_logo_white.png` | 白底墨青版（原项目在**浅色**主题下用它） |
| `src-tauri/icons/icon.png` / `icon.ico` / `icon.icns` | 白底圆角版，作为系统应用图标 |

原项目的用法（`src/App.tsx:5936`）：
```tsx
<img src={theme === "dark" ? stillLogoBlack : stillLogoWhite}
     alt="Still" className="h-7 w-7 rounded-md object-contain" />
```
本工程照此实现：标题栏 28×28、圆角 6、`BoxFit.contain`，深色用黑底版、浅色用白底版。

## 工程内落位

| 位置 | 文件 | 用途 |
|---|---|---|
| `assets/logo/still_logo_black.png` (256) | 黑底版 | 标题栏 / 设置「关于」· 深色主题 |
| `assets/logo/still_logo_white.png` (256) | 白底版 | 标题栏 / 设置「关于」· 浅色主题 |
| `assets/logo/still_logo.png` (256) | 透明版 | 备用 |
| `assets/logo/app_icon.png` (1024) | 白底圆角 | **Linux 窗口图标**（运行时由 runner 读取） |
| `assets/logo/app_icon.ico` / `.icns` | 原始图标 | 存档，供打包用 |
| `assets/tray.png` / `tray.ico` | 透明版 64 / 原始 ico | 托盘图标（原先是占位图） |
| `windows/runner/resources/app_icon.ico` | 原项目 `icon.ico` | **Windows exe 图标**（`Runner.rc` 的 `IDI_APP_ICON`） |
| `macos/Runner/Assets.xcassets/AppIcon.appiconset/*.png` | 由 `icon.png` 生成 16–1024 七档 | **macOS 应用图标** |

## 平台目录

本轮用 `flutter create --platforms=windows,macos --org com.lrm --project-name still .`
补齐了 `windows/` 与 `macos/` 平台目录（以前仓库里只有 `linux/`，Windows 端是用户本地
`flutter create` 出来的，runner 无法纳入版本管理，也没法改图标 / 改 runner 行为）。

在生成的 runner 上做了这些改动：

* **`windows/runner/main.cpp`**
  * 带 `--desktop-lyrics` 启动时**不再 `AttachConsole` / `CreateAndAttachConsole`** ——
    正是这两个调用重绑了标准句柄、把父进程传进来的管道读端顶掉，导致子进程 `stdin`
    立刻 EOF（2026-10-18 的 Windows 排障）。控制通道已改回环 TCP，这里顺手把隐患拆掉。
  * 窗口标题 `still` → `Still 1.1.0-dev.1`，初始尺寸 1280×720 → 1280×820（与 Dart 侧一致，不再闪一帧）。
* **`windows/runner/Runner.rc`**：版本 1.0.0 → **1.1.0-dev.1**，产品名 `still` → `Still`，
  文件说明改成「Still 本地音乐播放器」。
* **`macos/Runner/Configs/AppInfo.xcconfig`**：`PRODUCT_NAME = Still`。
* **`linux/runner/my_application.cc`**：新增 `still_set_window_icon()`，从
  `<exe 目录>/data/flutter_assets/assets/logo/app_icon.png` 读图并
  `gtk_window_set_icon` + `gtk_window_set_default_icon`；窗口标题 `still` → `Still`，
  默认尺寸 → 1280×820。

## 验证

* `flutter build linux --debug` ✓，运行后 `xprop -id <win> _NET_WM_ICON` 由
  「not found」变为有值 ⇒ 窗口图标生效。
* 截图：`docs/shots/v11_logo_light.png`（浅色标题栏）、
  `docs/shots/v11_logo_dark_about.png`（深色标题栏 + 设置「关于」）。
* 网页预览 `still_preview.html` 的标题栏同步换成真 logo（预览沙箱没有网络，
  图片以 base64 data URI 内嵌），并随深浅色切换。

## 未验证

* **Windows / macOS 图标没有实机验证**：容器里不能跑 `flutter build windows|macos`。
  图标文件与 runner 配置已就位，Windows 侧首次确认要靠你（编译后看 exe 图标与任务栏图标）。
* `.icns` 直接沿用原项目文件，没有重新按 Apple 规范逐档切图（`AppIcon.appiconset`
  里的 7 档 PNG 是重新生成的，Xcode 打包用的是这套）。
