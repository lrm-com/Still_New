import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/services/window_actions.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('window_manager');
  test(
    'native window operations cannot overlap; state follows native events',
    () async {
      final pending = Completer<void>();
      var maximized = false;
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            switch (call.method) {
              case 'isMaximized':
                return maximized;
              case 'isFullScreen':
                return false;
              case 'maximize':
                await pending.future;
                maximized = true;
              case 'unmaximize':
                maximized = false;
              case 'minimize':
              case 'close':
                break;
            }
            return null;
          });
      final actions = WindowActions();
      await actions.init();
      calls.clear();
      final first = actions.toggleMaximize();
      await actions.toggleMaximize();
      await actions.minimize();
      expect(calls, ['maximize']);
      expect(actions.busy, isTrue);
      pending.complete();
      await first;
      expect(actions.maximized, isTrue);
      expect(actions.busy, isFalse);
      await actions.toggleMaximize();
      expect(calls.where((call) => call == 'unmaximize').length, 1);
      actions.onWindowEnterFullScreen();
      expect(actions.fullscreen, isTrue);
      calls.clear();
      await actions.minimize();
      expect(calls, ['setFullScreen', 'minimize']);
      actions.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );
}
