import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class _TogglePlaybackIntent extends Intent {
  const _TogglePlaybackIntent();
}

/// Scoped to the main window, not the desktop-lyrics process. Text editing,
/// modifiers and key-up events retain their normal behavior.
class PlaybackShortcuts extends StatefulWidget {
  const PlaybackShortcuts({super.key, required this.onToggle, required this.child});
  final VoidCallback onToggle;
  final Widget child;
  @override
  State<PlaybackShortcuts> createState() => _PlaybackShortcutsState();
}

class _PlaybackShortcutsState extends State<PlaybackShortcuts> {
  final _manager = _PlaybackShortcutManager();
  @override
  void dispose() { _manager.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Shortcuts.manager(manager: _manager,
    child: Actions(actions: {
      _TogglePlaybackIntent: CallbackAction<_TogglePlaybackIntent>(
        onInvoke: (_) { widget.onToggle(); return null; }),
    }, child: widget.child),
  );
}

class _PlaybackShortcutManager extends ShortcutManager {
  _PlaybackShortcutManager() : super(shortcuts: const {
    SingleActivator(LogicalKeyboardKey.space, includeRepeats: false): _TogglePlaybackIntent(),
  });

  @override
  KeyEventResult handleKeypress(BuildContext context, KeyEvent event) {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    final editing = focusContext != null &&
        (focusContext.widget is EditableText ||
         focusContext.findAncestorWidgetOfExactType<EditableText>() != null);
    if (editing) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.space &&
        !keyboard.isControlPressed && !keyboard.isAltPressed &&
        !keyboard.isMetaPressed && !keyboard.isShiftPressed && event is KeyRepeatEvent) {
      return KeyEventResult.handled; // Holding space must not toggle repeatedly.
    }
    return super.handleKeypress(context, event);
  }
}
