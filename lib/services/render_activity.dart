import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

/// One rendering policy for window visibility, minimize and app lifecycle.
/// Audio transport remains independent, so tray playback keeps working.
class RenderActivity extends ValueNotifier<bool>
    with WidgetsBindingObserver, WindowListener {
  RenderActivity._() : super(true);
  static final instance = RenderActivity._();
  bool _windowVisible = true;
  bool _lifecycleVisible = true;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    windowManager.addListener(this);
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null) didChangeAppLifecycleState(state);
  }

  void setWindowVisible(bool visible) {
    _windowVisible = visible;
    value = _windowVisible && _lifecycleVisible;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Inactive includes dialogs/focus loss: it is still visible and must render.
    _lifecycleVisible =
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
    value = _windowVisible && _lifecycleVisible;
  }

  @override
  void onWindowMinimize() => setWindowVisible(false);
  @override
  void onWindowRestore() => setWindowVisible(true);
  @override
  void onWindowFocus() => setWindowVisible(true);

  void stop() {
    setWindowVisible(false);
    WidgetsBinding.instance.removeObserver(this);
    windowManager.removeListener(this);
    _started = false;
  }
}
