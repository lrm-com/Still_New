import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'audio/player_service.dart';
import 'desktop_lyrics/desktop_lyrics_window.dart';
import 'services/desktop_integration.dart';
import 'services/library_service.dart';
import 'services/lyrics_service.dart';
import 'services/media_control_service.dart';
import 'services/playlist_service.dart';
import 'services/settings_service.dart';
import 'ui/now_playing/now_playing_controller.dart';

const String kAppName = 'Still';
const String kAppVersion = '1.0.2';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  // ---- 桌面歌词子窗口入口 ----
  if (args.isNotEmpty && args.first == 'multi_window') {
    final windowId = int.parse(args[1]);
    final params = args.length > 2 && args[2].isNotEmpty
        ? (jsonDecode(args[2]) as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    debugPrint('[DesktopLyrics] child entry start id=$windowId');
    try {
      await windowManager.ensureInitialized().timeout(
            const Duration(seconds: 3),
          );
    } catch (e) {
      debugPrint('[DesktopLyrics] child windowManager init failed: $e');
    }
    debugPrint('[DesktopLyrics] child runApp id=$windowId');
    runApp(DesktopLyricsWindow(windowId: windowId, params: params));
    return;
  }

  MediaKit.ensureInitialized();
  await windowManager.ensureInitialized();

  await windowManager.waitUntilReadyToShow(
    const WindowOptions(
      size: Size(1280, 820),
      minimumSize: Size(900, 620),
      center: true,
      title: '$kAppName $kAppVersion',
      titleBarStyle: TitleBarStyle.hidden,
      backgroundColor: Colors.transparent,
    ),
    () async {
      await windowManager.show();
      await windowManager.focus();
    },
  );

  final settings = await SettingsService.create();
  final library = LibraryService();
  final lyricsService = LyricsService();
  final playlists = PlaylistService(library);
  final player = PlayerService(settings, lyricsService);

  await library.init();
  await playlists.init();
  await player.init();

  // 托盘 + Windows 任务栏缩略图按钮 / 进度
  await DesktopIntegration.instance.init(player);
  // 系统媒体传输控制（媒体键 / 系统「正在播放」卡片）
  await MediaControlService.instance.init(player);

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: library),
        ChangeNotifierProvider.value(value: playlists),
        ChangeNotifierProvider.value(value: player),
        Provider.value(value: lyricsService),
        ChangeNotifierProvider(create: (_) => NowPlayingController(settings)),
      ],
      child: const StillApp(),
    ),
  );
}
