import 'dart:io';

import 'package:flutter/material.dart';

/// Best-effort system accent lookup for desktop platforms. Unsupported desktops
/// intentionally return null so the saved manual accent remains the fallback.
Future<Color?> readSystemAccentColor() async {
  if (Platform.isWindows) {
    try {
      final result = await Process.run('reg', [
        'query',
        r'HKCU\Software\Microsoft\Windows\DWM',
        '/v',
        'ColorizationColor',
      ]).timeout(const Duration(seconds: 2));
      final output = '${result.stdout}\n${result.stderr}';
      final match = RegExp(r'ColorizationColor\s+REG_DWORD\s+0x([0-9a-fA-F]+)')
          .firstMatch(output);
      if (match != null) {
        final raw = int.parse(match.group(1)!, radix: 16);
        // DWM may report alpha in the high byte; Material seed colors are opaque.
        return Color(0xFF000000 | (raw & 0x00FFFFFF));
      }
    } catch (_) {}
  }

  if (Platform.isLinux) {
    try {
      final result = await Process.run('gsettings', [
        'get',
        'org.gnome.desktop.interface',
        'accent-color',
      ]).timeout(const Duration(seconds: 2));
      final match = RegExp(r'#[0-9a-fA-F]{6}').firstMatch('${result.stdout}');
      if (match != null) {
        return Color(0xFF000000 | int.parse(match.group(0)!.substring(1), radix: 16));
      }
    } catch (_) {}
  }

  if (Platform.isMacOS) {
    // macOS exposes a user-selected accent index. Use the system's standard
    // accent palette; -1 means multicolor and uses the conventional blue accent.
    try {
      final result = await Process.run('defaults', ['read', '-g', 'AppleAccentColor'])
          .timeout(const Duration(seconds: 2));
      final index = int.tryParse('${result.stdout}'.trim());
      const palette = <Color>[
        Color(0xFFFF3B30),
        Color(0xFFFF9500),
        Color(0xFFFFCC00),
        Color(0xFF34C759),
        Color(0xFF007AFF),
        Color(0xFFAF52DE),
        Color(0xFFFF2D55),
      ];
      if (index != null && index >= 0 && index < palette.length) {
        return palette[index];
      }
      return const Color(0xFF007AFF);
    } catch (_) {}
  }

  return null;
}
