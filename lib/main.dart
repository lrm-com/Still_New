import 'dart:async';
import 'dart:convert' show jsonDecode;
import 'dart:io' show exit;
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart';
import 'package:provider/provider.dart';
import 'package:screen_retriever/screen_retriever.dart';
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
const String kAppVersion = '1.1.0-dev.1';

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

  // Native library initialization is handled below with a visible failure state.
  await AppLog.init();
  await windowManager.ensureInitialized();

  // 默认 1280×820 是逻辑尺寸；在 1080p + 180% 缩放下物理窗口会变成
  // 2240×1435，底栏/右侧直接跑到屏幕外。先按当前工作区收口。
  var windowSize = const Size(1280, 820);
  var minSize = const Size(900, 620);
  try {
    final display = await screenRetriever.getPrimaryDisplay();
    final dpr = PlatformDispatcher.instance.views.isNotEmpty
        ? PlatformDispatcher.instance.views.first.devicePixelRatio
        : 1.0;
    var area = (display.visiblePosition ?? Offset.zero) &
        (display.visibleSize ?? display.size);
    // screen_retriever 在部分 Windows/DPI 组合下会返回物理像素
    // （scaleFactor 仍是 1.0）；此时先用 Flutter 的 DPR 换算成逻辑尺寸。
    if ((display.scaleFactor ?? 1.0) <= 1.05 && dpr > 1.05) {
      area = Rect.fromLTWH(
        area.left / dpr,
        area.top / dpr,
        area.width / dpr,
        area.height / dpr,
      );
    }
    final maxW = math.max(480.0, area.width - 48);
    final maxH = math.max(360.0, area.height - 48);
    windowSize = Size(
      math.min(1280.0, maxW),
      math.min(820.0, maxH),
    );
    minSize = Size(
      math.min(900.0, windowSize.width),
      math.min(620.0, windowSize.height),
    );
    debugPrint('[main] display=${display.size} visible=${display.visibleSize} '
        'scale=${display.scaleFactor} dpr=$dpr window=$windowSize');
  } catch (e) {
    debugPrint('[main] screen sizing failed: $e');
  }

  // 关闭按钮交给 Dart 处理（最小化到托盘 / 退出 / 询问），
  // 否则窗口一关进程就没了，托盘等于摆设。
  await windowManager.setPreventClose(true);

  await windowManager.waitUntilReadyToShow(
    WindowOptions(
      size: windowSize,
      minimumSize: minSize,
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
  try {
    MpvAudioKit.ensureInitialized();
    await player.init();
  } catch (e, stack) {
    AppLog.write('[Audio] 初始化失败: $e\n$stack');
    runApp(MaterialApp(
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: SelectableText('音频引擎初始化失败，请检查原生库安装。\n$e'),
          ),
        ),
      ),
    ));
    return;
  }

  // 托盘 + Windows 任务栏缩略图按钮 / 进度
  await DesktopIntegration.instance.init(player, settings);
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

  // 若上次会话或设置项开启了「默认开启桌面歌词」，在主界面挂载后自动拉起桌面歌词窗口
  if (settings.desktopLyricOpen) {
    unawaited(DesktopLyricsController.instance.open(player, settings));
  }
}
