import 'dart:io';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

/// 桌面歌词窗口的平台适配层。
///
/// * **Windows**：由 `windows/runner/flutter_window.cpp` 原生实现 `still/lyrics_window`，
///   完整接管无边框透明（DWM 全窗口边距 + DirectComposition Alpha）、无焦点显示、置顶、
///   拖拽缩放、以及锁定态 `WS_EX_LAYERED | WS_EX_TRANSPARENT` + 解锁按钮矩形挖洞；
///   彻底绕开 `window_manager` 在跳过 `waitUntilReadyToShow` 时 `taskbar_` 空指针崩溃（`0xC0000005`）
///   与 `setHasShadow` 清零 DWM 透明边距的问题。
/// * **Linux**：`window_manager` 走 GdkWindow 级 input shape 会被 GTK 覆盖，
///   穿透/挖洞/置顶走 `linux/runner/my_application.cc` 的 `still/lyrics_window`，
///   几何位置与拖拽缩放委托 `window_manager`。
/// * **macOS**：委托 `window_manager`。
class LyricsNative {
  static const _channel = MethodChannel('still/lyrics_window');

  static bool get _windows => Platform.isWindows;
  static bool get _linux => Platform.isLinux;

  static VoidCallback? _onGeometryChanged;
  static bool _handlerInstalled = false;

  static void _ensureChannelHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'geometryChanged') {
        _onGeometryChanged?.call();
      }
    });
  }

  /// 初始化桌面歌词原生窗口并显示（首帧就绪前后均可安全调用，永不抢夺焦点或触发空指针）
  static Future<void> configureAndShow({
    required Rect bounds,
    Size minSize = const Size(360, 88),
  }) async {
    if (_windows) {
      _ensureChannelHandler();
      await _channel.invokeMethod<void>('setMinimumSize', {
        'width': minSize.width,
        'height': minSize.height,
      });
      await setBounds(bounds);
      await setKeepAbove(true);
      await show();
      return;
    }

    await windowManager.ensureInitialized();
    await windowManager.setAsFrameless();
    await windowManager.setBackgroundColor(const Color(0x00000000));
    try {
      await windowManager.setHasShadow(false);
    } catch (_) {}
    await windowManager.setMinimumSize(minSize);
    await windowManager.setBounds(bounds);
    try {
      await windowManager.setSkipTaskbar(true);
    } catch (_) {}
    await setKeepAbove(true);
    await windowManager.show();
  }

  static Future<void> attachGeometryListener({
    required WindowListener listener,
    required VoidCallback onNativeGeometryChanged,
  }) async {
    if (_windows) {
      _ensureChannelHandler();
      _onGeometryChanged = onNativeGeometryChanged;
      return;
    }
    try {
      await windowManager.ensureInitialized();
      windowManager.addListener(listener);
    } catch (_) {}
  }

  static void detachGeometryListener(WindowListener listener) {
    if (_windows) {
      _onGeometryChanged = null;
      return;
    }
    try {
      windowManager.removeListener(listener);
    } catch (_) {}
  }

  static Future<void> show() async {
    try {
      if (_windows) {
        await _channel.invokeMethod<void>('show');
      } else {
        await windowManager.show();
      }
    } catch (_) {}
  }

  static Future<void> hide() async {
    try {
      if (_windows) {
        await _channel.invokeMethod<void>('hide');
      } else {
        await windowManager.hide();
      }
    } catch (_) {}
  }

  static Future<Rect> getBounds() async {
    if (_windows) {
      final map = await _channel.invokeMapMethod<String, dynamic>('getBounds');
      if (map != null) {
        final x = (map['x'] as num?)?.toDouble() ?? 0.0;
        final y = (map['y'] as num?)?.toDouble() ?? 0.0;
        final w = (map['width'] as num?)?.toDouble() ?? 960.0;
        final h = (map['height'] as num?)?.toDouble() ?? 180.0;
        return Rect.fromLTWH(x, y, w, h);
      }
      return const Rect.fromLTWH(240, 680, 960, 180);
    }
    return windowManager.getBounds();
  }

  static Future<void> setBounds(Rect bounds) async {
    if (_windows) {
      await _channel.invokeMethod<void>('setBounds', {
        'x': bounds.left,
        'y': bounds.top,
        'width': bounds.width,
        'height': bounds.height,
      });
      return;
    }
    await windowManager.setBounds(bounds);
  }

  static Future<void> setSize(Size size) async {
    if (_windows) {
      await _channel.invokeMethod<void>('setBounds', {
        'width': size.width,
        'height': size.height,
      });
      return;
    }
    await windowManager.setSize(size);
  }

  static Future<void> startDragging() async {
    try {
      if (_windows) {
        await _channel.invokeMethod<void>('startDrag');
      } else {
        await windowManager.startDragging();
      }
    } catch (_) {}
  }

  static Future<void> startResizingBottomRight() async {
    try {
      if (_windows) {
        await _channel.invokeMethod<void>('startResize');
      } else {
        await windowManager.startResizing(ResizeEdge.bottomRight);
      }
    } catch (_) {}
  }

  /// 鼠标穿透（整窗）
  static Future<void> setClickThrough(bool value) async {
    try {
      if (_windows || _linux) {
        await _channel.invokeMethod<void>('setClickThrough', value);
      } else {
        await windowManager.setIgnoreMouseEvents(value, forward: true);
      }
    } catch (_) {}
  }

  /// 「挖洞」穿透：`holes` 为**物理像素**矩形列表，列表里的区域仍可点击，
  /// 其余区域全部穿透；`holes` 为 null 表示恢复正常（整窗可交互）。
  static Future<void> setInputRegion(List<Rect>? holes) async {
    try {
      if (_windows || _linux) {
        await _channel.invokeMethod<void>('setInputRegion', {
          'passthrough': holes != null,
          'rects': [
            for (final r in holes ?? const <Rect>[])
              [r.left, r.top, r.width, r.height],
          ],
        });
        return;
      }
      await windowManager.setIgnoreMouseEvents(
        holes != null && holes.isEmpty,
        forward: true,
      );
    } catch (_) {}
  }

  /// 置顶
  static Future<void> setKeepAbove(bool value) async {
    try {
      if (_windows) {
        await _channel.invokeMethod<void>('setKeepAbove', value);
        return;
      }
      if (_linux) {
        await _channel.invokeMethod<void>('setKeepAbove', value);
      }
      await windowManager.setAlwaysOnTop(value);
    } catch (_) {}
  }

  /// 当前桌面是否有合成器。没有合成器时透明窗口只会渲染成黑块，
  /// 调用方应自动回退到「不透明面板」。
  static Future<bool> isComposited() async {
    if (!_windows && !_linux) return true;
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
