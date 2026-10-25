import 'dart:async';
import 'dart:convert' show jsonDecode;
import 'dart:io' show exit;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'audio/player_service.dart';
import 'desktop_lyrics/desktop_lyrics_controller.dart';
import 'desktop_lyrics/lyrics_channel.dart';
import 'desktop_lyrics/lyrics_ipc.dart';
import 'desktop_lyrics/desktop_lyrics_window.dart';
import 'services/app_log.dart';
import 'services/desktop_integration.dart';
import 'services/library_service.dart';
import 'services/lyrics_service.dart';
import 'services/media_control_service.dart';
import 'services/playlist_service.dart';
import 'services/settings_service.dart';
import 'services/system_accent.dart';
import 'ui/now_playing/now_playing_controller.dart';

const String kAppName = 'Still';
const String kAppVersion = '1.0.2';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  // ---- 桌面歌词：独立进程入口（默认模式）----
  if (args.contains('--desktop-lyrics')) {
    await AppLog.init(name: 'still-lyrics');
    AppLog.write('[lyrics] 子进程启动 args=$args');
    // 子进程里任何未捕获异常都写进日志 —— GUI 子系统下 stderr 常常无人接收，
    // 这正是 Windows 上「打开没反应」却查不到原因的根源。
    FlutterError.onError = (details) {
      AppLog.write('[lyrics] FlutterError: ${details.exceptionAsString()}');
      FlutterError.presentError(details);
    };
    // 不用 runZonedGuarded：binding 已经在上面 ensureInitialized 过了，
    // 换 zone 会触发 Flutter 的 zone mismatch 警告。
    PlatformDispatcher.instance.onError = (e, st) {
      AppLog.write('[lyrics] 未捕获异常：$e\n$st');
      return true;
    };
    try {
      await runDesktopLyricsProcess(args);
    } catch (e, st) {
      AppLog.write('[lyrics] 启动失败：$e\n$st');
      await AppLog.dispose();
      exit(LyricsExitCode.startupError);
    }
    return;
  }

  // ---- 桌面歌词：同进程多窗口入口（兼容模式）----
  // 注意：这里**不能**调用 window_manager —— 它在子窗口里会操作到主窗口句柄，
  // Windows 上会把主窗口弄成无边框/透明并连带崩溃。窗口位置与显示由主窗口侧
  // 的 WindowController 负责。
  if (args.isNotEmpty && args.first == 'multi_window') {
    debugPrint('[DesktopLyrics] child entry (multi_window)');
    Map<String, dynamic>? multiInit;
    if (args.length >= 3) {
      try {
        final raw = jsonDecode(args[2]);
        if (raw is Map) multiInit = raw.cast<String, dynamic>();
      } catch (_) {}
    }
    runApp(DesktopLyricsWindow(
      channel: MultiWindowLyricsChannel(),
      initialState: multiInit,
    ));
    return;
  }

  MediaKit.ensureInitialized();
  try {
    MpvAudioKit.ensureInitialized();
  } catch (_) {}
  await AppLog.init();
  await windowManager.ensureInitialized();

  // 关闭按钮交给 Dart 处理（最小化到托盘 / 退出 / 询问），
  // 否则窗口一关进程就没了，托盘等于摆设。
  await windowManager.setPreventClose(true);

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
  final systemAccent = await readSystemAccentColor();
  if (systemAccent != null) settings.systemAccent = systemAccent;
  // Keep "跟随系统" live while the application is running (accent changes are
  // infrequent; a low-rate poll avoids adding platform-specific event plumbing).
  Timer.periodic(const Duration(seconds: 15), (_) async {
    if (settings.accentMode != AccentMode.system) return;
    final accent = await readSystemAccentColor();
    if (accent != null && accent.value != settings.systemAccent.value) {
      settings.systemAccent = accent;
    }
  });
  final library = LibraryService();
  final lyricsService = LyricsService();
  final playlists = PlaylistService(library);
  final player = PlayerService(settings, lyricsService);

  await library.init();
  await playlists.init();
  await player.init();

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

  // 首帧挂载并显示主窗口后再初始化托盘 / Windows 任务栏 / 系统媒体控制，
  // 确保 Explorer 已发出 TaskbarButtonCreated 且主窗口句柄已关联系统媒体会话。
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(DesktopIntegration.instance.init(player, settings));
    unawaited(MediaControlService.instance.init(player));
    if (settings.desktopLyricOpen) {
      unawaited(DesktopLyricsController.instance.open(player, settings));
    }
  });
}
