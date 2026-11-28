import 'dart:io';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

/// 桌面歌词窗口的平台适配层。
///
/// * **Windows / macOS**：`window_manager` 的实现可用，直接转发。
/// * **Linux**：`window_manager` 走的是 GdkWindow 级 input shape，GTK 会在
///   realize / 尺寸·状态变化后用 `gtk_widget_update_input_shape` 把它覆盖掉，
///   于是「调用成功但穿不过去」；`forward:true` 在 Linux 也是空实现。
///   这里改走自建通道 `still/lyrics_window`，在 runner 里用 **widget 级**
///   `gtk_widget_input_shape_combine_region` + `gdk_display_sync` 实现，
///   并补上 `gtk_window_set_keep_above` 的置顶。
class LyricsNative {
  static const _channel = MethodChannel('still/lyrics_window');

  static bool get _linux => Platform.isLinux;

  /// 鼠标穿透（整窗）
  static Future<void> setClickThrough(bool value) async {
    try {
      if (_linux) {
        await _channel.invokeMethod<void>('setClickThrough', value);
      } else {
        await windowManager.setIgnoreMouseEvents(value, forward: true);
      }
    } catch (_) {}
  }

  /// 「挖洞」穿透：`holes` 为**物理像素**矩形列表，列表里的区域仍可点击，
  /// 其余区域全部穿透；`holes` 为 null 表示恢复正常（整窗可交互）。
  ///
  /// Linux 走原生 `gtk_widget_input_shape_combine_region`（含 FlView 子窗口，
  /// 并在 map / size-allocate 后重新应用）。
  /// Windows / macOS 暂时退化为整窗开关：`holes` 非空 ⇒ 可交互，空列表 ⇒ 穿透。
  static Future<void> setInputRegion(List<Rect>? holes) async {
    try {
      if (_linux) {
        await _channel.invokeMethod<void>('setInputRegion', {
          'passthrough': holes != null,
          'rects': [
            for (final r in holes ?? const <Rect>[])
              [r.left, r.top, r.width, r.height],
          ],
        });
        return;
      }
      // Windows lock mode toggles whole-window passthrough based on the cursor
      // position so only the hovered toolbar becomes interactive.
      await windowManager.setIgnoreMouseEvents(
        holes != null && holes.isEmpty,
        forward: true,
      );
    } catch (_) {}
  }

  /// 置顶
  static Future<void> setKeepAbove(bool value) async {
    try {
      if (_linux) {
        await _channel.invokeMethod<void>('setKeepAbove', value);
      }
      await windowManager.setAlwaysOnTop(value);
    } catch (_) {}
  }

  /// 当前桌面是否有合成器。没有合成器时透明窗口只会渲染成黑块，
  /// 调用方应自动回退到「不透明面板」。
  static Future<bool> isComposited() async {
    if (!_linux) return true;
    try {
      return await _channel.invokeMethod<bool>('isComposited') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Wayland 会话下置顶 / 穿透多半无效，用于给出提示
  static bool get isWayland =>
      Platform.isLinux &&
      (Platform.environment['XDG_SESSION_TYPE']?.toLowerCase() == 'wayland' ||
          (Platform.environment['WAYLAND_DISPLAY'] ?? '').isNotEmpty);
}
