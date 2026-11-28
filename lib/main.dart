import 'dart:async';
import 'dart:convert' show jsonDecode;
import 'dart:io' show exit, Platform;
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
import 'services/application_lifetime.dart';
import 'services/performance_diagnostics.dart';
import 'services/render_activity.dart';
import 'services/desktop_integration.dart';
import 'services/library_service.dart';
import 'services/lyrics_service.dart';
import 'services/media_control_service.dart';
import 'services/playlist_service.dart';
import 'services/settings_service.dart';
import 'services/system_accent.dart';
import 'ui/now_playing/now_playing_controller.dart';

const String kAppName = 'Still';
const String kAppVersion = '1.1.0-dev.80';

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
    runApp(
      DesktopLyricsWindow(
        channel: MultiWindowLyricsChannel(),
        initialState: multiInit,
      ),
    );
    return;
  }

  // ---- 主窗口 ----
  // 全局未捕获异常一律落日志。GUI 子系统下 stderr 常被丢弃，
  // 「打开没反应、也没有报错」几乎都是异常没被记录。
  FlutterError.onError = (details) {
    final info = details.informationCollector?.call();
    final extra = info == null ? '' : info.map((n) => n.toString()).join('\n');
    AppLog.write('[main] FlutterError: ${details.exceptionAsString()}\n$extra');
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    AppLog.write('[main] 未捕获异常：$e\n$st');
    return true;
  };

  // 启动看门狗：窗口一旦已经显示出来，就绝不允许它停在「一片空白 / 一个音符」
  // 而没有任何提示。任何一步 await 卡住（插件通道、原生库、初始化）都会在
  // 超时后顶上一个可读的错误界面，而不是让用户对着活窗口干等。
  //
  // 计时按**阶段**重置：音乐库扫描本来就可能跑十几秒，固定一个总超时会误伤
  // 正常启动。每进入一个阶段就重置倒计时，并在超时时报告当前阶段名。
  var booted = false;
  var bootStage = '准备';
  Timer? bootWatchdog;
  const bootStageBudget = Duration(seconds: 30);

  // 注意顺序：Dart 不允许在声明前引用局部函数，bootFail 必须先于
  // armWatchdog / enterStage 声明，否则 bootFail 会退化成「找不到方法」。
  void bootFail(String stage, Object? error) {
    if (booted) return;
    booted = true;
    bootWatchdog?.cancel();
    AppLog.write('[main] 启动失败于 $stage: $error');
    runApp(_BootFailureApp(stage: stage, error: error));
  }

  void armWatchdog() {
    bootWatchdog?.cancel();
    bootWatchdog = Timer(bootStageBudget, () {
      bootFail(bootStage, '该阶段 ${bootStageBudget.inSeconds}s 内没有返回。');
    });
  }

  void enterStage(String stage) {
    bootStage = stage;
    if (!booted) armWatchdog();
  }

  // 插件通道在个别 Windows/DPI 组合下会一直不返回 —— 每个关键 await 都加超时，
  // 超时就走 bootFail 给出可读界面，而不是留下一个「亮着但不动」的窗口。
  enterStage('写日志');
  try {
    await AppLog.init().timeout(const Duration(seconds: 5));
  } catch (e) {
    // 日志初始化失败本身不该阻断启动。
  }
  AppLog.write(
    '[build] version=$kAppVersion executable=${Platform.resolvedExecutable}',
  );
  enterStage('初始化窗口管理器');
  try {
    await windowManager.ensureInitialized().timeout(
      const Duration(seconds: 10),
    );
  } catch (e) {
    bootFail('窗口管理器初始化', e);
    return;
  }

  // 默认 1280×820 是逻辑尺寸；在 1080p + 180% 缩放下物理窗口会变成
  // 2240×1435，底栏/右侧直接跑到屏幕外。先按当前工作区收口。
  var windowSize = const Size(1280, 820);
  var minSize = const Size(900, 620);
  enterStage('读取屏幕信息');
  try {
    final display = await screenRetriever.getPrimaryDisplay();
    final dpr = PlatformDispatcher.instance.views.isNotEmpty
        ? PlatformDispatcher.instance.views.first.devicePixelRatio
        : 1.0;
    var area =
        (display.visiblePosition ?? Offset.zero) &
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
    windowSize = Size(math.min(1280.0, maxW), math.min(820.0, maxH));
    minSize = Size(
      math.min(900.0, windowSize.width),
      math.min(620.0, windowSize.height),
    );
    debugPrint(
      '[main] display=${display.size} visible=${display.visibleSize} '
      'scale=${display.scaleFactor} dpr=$dpr window=$windowSize',
    );
  } catch (e) {
    debugPrint('[main] screen sizing failed: $e');
  }

  // 关闭按钮交给 Dart 处理（最小化到托盘 / 退出 / 询问），
  // 否则窗口一关进程就没了，托盘等于摆设。
  try {
    await windowManager
        .setPreventClose(true)
        .timeout(const Duration(seconds: 5));
  } catch (e) {
    AppLog.write('[main] setPreventClose 失败：$e');
  }

  // Diagnostic A/B: keep the hidden title bar and Flutter UI unchanged, but
  // replace the native transparent-window composition with an opaque backing.
  // Launch the Windows build with this argument to compare GPU use on the same
  // screen; the default behavior remains transparent.
  const opaqueWindowBackgroundTestArg = '--test-opaque-window-background';
  final opaqueWindowBackgroundTest = args.contains(
    opaqueWindowBackgroundTestArg,
  );
  if (opaqueWindowBackgroundTest) {
    AppLog.write('[perf-test] opaque native window background enabled');
  }

  await windowManager
      .waitUntilReadyToShow(
        WindowOptions(
          size: windowSize,
          minimumSize: minSize,
          center: true,
          title: '$kAppName $kAppVersion',
          titleBarStyle: TitleBarStyle.hidden,
          backgroundColor: opaqueWindowBackgroundTest
              ? const Color(0xFF120B09)
              : Colors.transparent,
        ),
        () async {
          await windowManager.show();
          await windowManager.focus();
        },
      )
      .timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          AppLog.write('[main] waitUntilReadyToShow 超时，仍继续启动');
        },
      );

  late final SettingsService settings;
  enterStage('读取设置');
  try {
    settings = await SettingsService.create().timeout(
      const Duration(seconds: 10),
    );
  } catch (e) {
    bootFail('读取设置（SharedPreferences）', e);
    return;
  }
  Color? systemAccent;
  try {
    systemAccent = await readSystemAccentColor().timeout(
      const Duration(seconds: 5),
    );
  } catch (_) {
    // 取色失败就用默认种子色。
  }
  if (systemAccent != null) settings.systemAccent = systemAccent;
  // Keep "跟随系统" live while the application is running (accent changes are
  // infrequent; a low-rate poll avoids adding platform-specific event plumbing).
  final accentTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
    if (settings.accentMode != AccentMode.system) return;
    final accent = await readSystemAccentColor();
    if (ApplicationLifetime.current?.isShuttingDown ?? false) return;
    if (accent != null && accent.value != settings.systemAccent.value) {
      settings.systemAccent = accent;
    }
  });
  final library = LibraryService();
  final lyricsService = LyricsService();
  final playlists = PlaylistService(library);
  final player = PlayerService(settings, lyricsService);
  ApplicationLifetime.current = ApplicationLifetime(
    steps: [
      ShutdownStep('stop producers', () async {
        player.beginShutdown();
        accentTimer.cancel();
        PerformanceDiagnostics.stop();
        RenderActivity.instance.stop();
      }),
      ShutdownStep('desktop updates', DesktopIntegration.instance.stopUpdates),
      ShutdownStep('media controls', MediaControlService.instance.shutdown),
      ShutdownStep('desktop lyrics', DesktopLyricsController.instance.shutdown),
      ShutdownStep(
        'audio engine',
        player.shutdown,
        timeout: const Duration(seconds: 6),
      ),
      ShutdownStep('tray', DesktopIntegration.instance.shutdown),
    ],
    destroyWindow: () async {
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    },
    forceExit: exit,
  );

  enterStage('扫描音乐库');
  try {
    await library.init().timeout(const Duration(seconds: 30));
  } catch (e) {
    bootFail('扫描音乐库', e);
    return;
  }
  enterStage('读取歌单');
  try {
    await playlists.init().timeout(const Duration(seconds: 10));
  } catch (e) {
    bootFail('读取歌单', e);
    return;
  }
  enterStage('初始化音频引擎');
  try {
    MpvAudioKit.ensureInitialized();
    await player.init().timeout(const Duration(seconds: 30));
  } catch (e, stack) {
    AppLog.write('[Audio] 初始化失败: $e\n$stack');
    bootFail('音频引擎初始化（请检查原生库安装）', e);
    return;
  }

  // 托盘 + Windows 任务栏缩略图按钮 / 进度
  enterStage('初始化托盘与任务栏');
  try {
    await DesktopIntegration.instance
        .init(player, settings)
        .timeout(const Duration(seconds: 10));
  } catch (e) {
    AppLog.write('[main] 托盘集成失败，继续启动：$e');
  }
  // 系统媒体传输控制（媒体键 / 系统「正在播放」卡片）
  enterStage('初始化媒体控制');
  try {
    await MediaControlService.instance
        .init(player)
        .timeout(const Duration(seconds: 10));
  } catch (e) {
    AppLog.write('[main] 媒体控制失败，继续启动：$e');
  }

  // 先摘掉看门狗再 runApp：一旦进入这一步，启动阶段就结束了，
  // 之后的首帧构建慢不该被当成「初始化超时」弹错误页。
  booted = true;
  bootWatchdog?.cancel();
  // A bounded cache complements decode-size buckets; live images are reported
  // separately by the opt-in diagnostics and are not covered by this limit.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 48 * 1024 * 1024;
  PerformanceDiagnostics.start();
  RenderActivity.instance.start();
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

/// 启动失败 / 超时时的可读界面。
///
/// 以前这些分支只有 `debugPrint`：Windows runner 是 GUI 子系统程序，stdout 没有
/// 落点，于是用户看到的就是「窗口亮了、什么都没画、点也点不动」。宁可给一段
/// 能复制的错误文字，也不要让窗口看起来像卡死。
///
/// 注意：`Theme.of(context)` **不能**写在 `MaterialApp` 上方 —— 这里拆成两层，
/// 外层只负责给主题，内层才读 `Theme`。错误界面里再抛一次异常就彻底没救了。
class _BootFailureApp extends StatelessWidget {
  const _BootFailureApp({required this.stage, this.error});

  final String stage;
  final Object? error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF008B8B),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: _BootFailureBody(stage: stage, error: error),
    );
  }
}

class _BootFailureBody extends StatelessWidget {
  const _BootFailureBody({required this.stage, this.error});

  final String stage;
  final Object? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final logPath = AppLog.path;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$kAppName 启动失败', style: theme.textTheme.headlineSmall),
                const SizedBox(height: 16),
                SelectableText('阶段：$stage'),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  SelectableText('错误：$error'),
                ],
                if (logPath != null) ...[
                  const SizedBox(height: 12),
                  SelectableText('日志：$logPath'),
                ],
                const SizedBox(height: 16),
                Text('把这段文字或日志文件发出来即可定位。', style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
