import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'app_log.dart';

/// Cached native state and a single command gate for title-bar operations.
class WindowActions extends ChangeNotifier with WindowListener {
  WindowActions({WindowManager? manager}) : _manager = manager ?? windowManager;
  static const MethodChannel _windowsChannel = MethodChannel('window_manager');
  final WindowManager _manager;
  bool maximized = false;
  bool fullscreen = false;
  bool busy = true;
  bool _disposed = false;

  Future<void> init() async {
    _manager.addListener(this);
    await _refresh();
    busy = false;
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _refresh() async {
    try {
      maximized = await _manager.isMaximized();
      fullscreen = await _manager.isFullScreen();
    } catch (error) {
      AppLog.write('[window] state read failed: $error');
    }
    _changed();
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool refreshAfter = false,
  }) async {
    if (_disposed || busy) return;
    busy = true;
    _changed();
    try {
      await action();
    } catch (error) {
      AppLog.write('[window] operation failed: $error');
    } finally {
      if (!_disposed) {
        busy = false;
        _changed();
        if (refreshAfter) unawaited(_refresh());
      }
    }
  }

  Future<void> toggleMaximize() {
    if (_disposed || busy) return Future<void>.value();
    final next = !maximized;
    maximized = next;
    _changed();
    return _run(() => next ? _manager.maximize() : _manager.unmaximize());
  }

  Future<void> toggleFullscreen() =>
      _run(() => _setFullScreen(!fullscreen), refreshAfter: true);
  Future<void> minimize() => _run(() async {
    if (fullscreen) {
      await _setFullScreen(false);
    }
    if (Platform.isWindows) {
      await _windowsChannel.invokeMethod<void>('minimize');
    } else {
      await _manager.minimize();
    }
  });
  Future<void> close() => _run(() async {
    if (Platform.isWindows) {
      await _windowsChannel.invokeMethod<void>('close');
    } else {
      await _manager.close();
    }
  });

  Future<void> _setFullScreen(bool value) async {
    if (Platform.isWindows) {
      await _windowsChannel.invokeMethod<void>('setFullScreen', {
        'isFullScreen': value,
      });
    } else {
      await _manager.setFullScreen(value);
    }
  }

  @override
  void onWindowMaximize() {
    maximized = true;
    _changed();
  }

  @override
  void onWindowUnmaximize() {
    maximized = false;
    _changed();
  }

  @override
  void onWindowEnterFullScreen() {
    fullscreen = true;
    _changed();
  }

  @override
  void onWindowLeaveFullScreen() {
    fullscreen = false;
    _changed();
  }

  @override
  void onWindowRestore() {
    _refresh();
  }

  @override
  void dispose() {
    _disposed = true;
    _manager.removeListener(this);
    super.dispose();
  }
}
