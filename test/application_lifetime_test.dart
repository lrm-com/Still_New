import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:still/services/application_lifetime.dart';

void main() {
  test('repeated exit waits for teardown once, before destroying the window', () async {
    final calls = <String>[];
    final audio = Completer<void>();
    final lifetime = ApplicationLifetime(steps: [
      ShutdownStep('audio', () async { calls.add('audio'); await audio.future; }),
      ShutdownStep('tray', () async { calls.add('tray'); }),
    ], destroyWindow: () async { calls.add('window'); },
      forceExit: (code) { calls.add('exit:$code'); });
    final first = lifetime.quit();
    expect(identical(first, lifetime.quit()), isTrue);
    expect(lifetime.isShuttingDown, isTrue);
    expect(calls, ['audio']);
    audio.complete();
    await first;
    expect(calls, ['audio', 'tray', 'window', 'exit:0']);
  });

  test('failed/timed out cleanup still releases later resources', () async {
    final calls = <String>[];
    final lifetime = ApplicationLifetime(steps: [
      ShutdownStep('stalled', () => Completer<void>().future,
          timeout: const Duration(milliseconds: 5)),
      ShutdownStep('failure', () async { throw StateError('plugin failure'); }),
      ShutdownStep('audio', () async { calls.add('audio'); }),
    ], destroyWindow: () async { calls.add('window'); },
      forceExit: (code) { calls.add('exit:$code'); });
    await lifetime.quit();
    expect(calls, ['audio', 'window', 'exit:1']);
  });
}
