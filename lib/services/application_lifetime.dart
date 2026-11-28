import 'dart:async';

import 'app_log.dart';

/// Owns application teardown, independently of tray/window presentation.
class ShutdownStep {
  const ShutdownStep(
    this.name,
    this.run, {
    this.timeout = const Duration(seconds: 4),
  });

  final String name;
  final Future<void> Function() run;
  final Duration timeout;
}

class ApplicationLifetime {
  ApplicationLifetime({
    required this.steps,
    required this.destroyWindow,
    required this.forceExit,
    this.deadline = const Duration(seconds: 15),
  });

  static ApplicationLifetime? current;

  final List<ShutdownStep> steps;
  final Future<void> Function() destroyWindow;
  final void Function(int) forceExit;
  final Duration deadline;
  Future<void>? _shutdown;

  bool get isShuttingDown => _shutdown != null;

  /// All exit sources share one operation. A stalled plugin cannot leave an
  /// invisible process indefinitely; the normal path releases audio first.
  Future<void> quit() => _shutdown ??= _quit();

  Future<void> _quit() async {
    final watchdog = Timer(deadline, () {
      AppLog.write('[shutdown] deadline exceeded; terminating process');
      forceExit(1);
    });
    var failed = false;
    try {
      for (final step in steps) {
        final elapsed = Stopwatch()..start();
        try {
          await step.run().timeout(step.timeout);
          AppLog.write(
            '[shutdown] ${step.name}: ${elapsed.elapsedMilliseconds}ms',
          );
        } catch (error, stack) {
          failed = true;
          AppLog.write('[shutdown] ${step.name} failed: $error\n$stack');
        }
      }
      await AppLog.flush();
      await destroyWindow().timeout(const Duration(seconds: 2));
    } catch (error, stack) {
      failed = true;
      AppLog.write('[shutdown] window teardown failed: $error\n$stack');
    } finally {
      watchdog.cancel();
      // window_manager's Windows destroy posts WM_QUIT. Do not leave VM/native
      // workers alive if the runner cannot finish its own teardown.
      forceExit(failed ? 1 : 0);
    }
  }
}
