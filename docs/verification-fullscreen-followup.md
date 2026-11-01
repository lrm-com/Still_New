# Fullscreen follow-up

- Fast-forwarded origin/arena/c911b793-still-new to b1e82e7 before editing. Preserved the restored kBottomBarHeight and non-null footer child.
- Build-time LyricsView synchronization no longer calls setState on the LayoutBuilder ancestor. Local index is synchronized within the current build; clock listeners are notified after the frame. Transport callbacks still request normal rebuilds.
- Removed top-left fullscreen close button. Footer cover opens only; stage artwork is noninteractive. Esc and the title's existing close entry remain available.
- Hover background width is measured using original/translation TextPainters, constrained for the active scale, rather than stretched across the lyric column. No IntrinsicWidth is applied to KaraokeText's LayoutBuilder. Long text retains wrapping space.
- Removed hand-drawn bubble path and guessed character widths. Hover indicator delegates text measurement and geometry to Flutter 3.38's native PaddleSliderValueIndicatorShape. An activation controller animates both entry (180ms) and exit (140ms); the overlay stays alive until reverse completes. Flutter Material and Material Web are not pixel-identical components; visual parity still requires runtime inspection.
- Main-window space shortcut toggles playback. EditableText focus is excluded; modified space and repeated key-down events do not toggle. Shortcut is not installed in desktop-lyrics child processes.
- Added lyrics_view_build_test.dart and playback_shortcuts_test.dart; updated slider_hover_test.dart for native painting/animation.

Validation: python3 tools/check.py and git diff --check pass. No Flutter/Dart SDK is available; widget tests, Flutter analysis/build and Windows visual inspection have NOT been run.
