import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import 'main.dart' show kAppName, kAppVersion;
import 'services/desktop_integration.dart';
import 'services/app_log.dart';
import 'services/settings_service.dart';
import 'services/render_activity.dart';
import 'ui/shell.dart';

/// 全局 navigator —— 关闭确认对话框是由窗口事件（而不是某个按钮）触发的，
/// 那时候手里没有 BuildContext。
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

class StillApp extends StatefulWidget {
  const StillApp({super.key});

  @override
  State<StillApp> createState() => _StillAppState();
}

class _StillAppState extends State<StillApp> with WindowListener {
  bool _handlingClose = false;
  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  /// 点窗口关闭按钮（或系统关闭）：按设置决定「最小化到托盘 / 直接退出 / 询问」。
  /// 以前这里什么都没有，`windowManager.close()` 直接把进程带走了 ——
  /// 托盘图标形同虚设。
  @override
  Future<void> onWindowClose() async {
    if (_handlingClose) return;
    _handlingClose = true;
    try {
      final settings = context.read<SettingsService>();
      final tray = DesktopIntegration.instance;
      AppLog.write(
        '[window] 收到关闭事件 action=${settings.closeAction} '
        'trayAvailable=${tray.trayAvailable}',
      );
      switch (settings.closeAction) {
        case 'tray':
          if (!await tray.hideToTray()) {
            AppLog.write('[window] 托盘隐藏失败，保留主窗口');
            if (await _confirmExitWithoutTray()) await tray.quit();
          }
        case 'exit':
          await tray.quit();
        default:
          final choice = await _askCloseAction();
          if (choice == null) return; // 取消：什么都不做
          if (choice.remember) settings.closeAction = choice.action;
          if (choice.action == 'exit') {
            await tray.quit();
          } else if (!await tray.hideToTray()) {
            AppLog.write('[window] 托盘隐藏失败，保留主窗口');
            if (await _confirmExitWithoutTray()) await tray.quit();
          }
      }
    } finally {
      _handlingClose = false;
    }
  }

  Future<bool> _confirmExitWithoutTray() async {
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null) return false;
    return await showDialog<bool>(
          context: ctx,
          builder: (dialogCtx) => AlertDialog(
            icon: const Icon(Icons.warning_amber_rounded),
            title: const Text('系统托盘不可用'),
            content: const Text('Still 无法注册系统托盘图标。可以取消关闭，或直接退出应用。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogCtx).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogCtx).pop(true),
                child: const Text('退出应用'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<_CloseChoice?> _askCloseAction() async {
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null) return const _CloseChoice('exit', false);
    var remember = false;
    return showDialog<_CloseChoice>(
      context: ctx,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setLocal) => AlertDialog(
          icon: const Icon(Icons.power_settings_new_rounded),
          title: const Text('关闭 $kAppName'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('要最小化到托盘继续播放，还是直接退出？'),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
                value: remember,
                onChanged: (v) => setLocal(() => remember = v ?? false),
                title: const Text('记住我的选择（可在设置里改回）'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.of(dialogCtx).pop(_CloseChoice('exit', remember)),
              child: const Text('退出'),
            ),
            FilledButton(
              onPressed: DesktopIntegration.instance.trayAvailable
                  ? () => Navigator.of(
                      dialogCtx,
                    ).pop(_CloseChoice('tray', remember))
                  : null,
              child: Text(
                DesktopIntegration.instance.trayAvailable ? '最小化到托盘' : '托盘不可用',
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 换歌后封面取色会改变种子色，主题切换时长（对齐原项目的 accent 过渡）
  static const accentTransition = Duration(milliseconds: 240);

  @override
  Widget build(BuildContext context) {
    final themeState = context
        .select<SettingsService, (Color, ThemeMode, bool)>(
          (settings) => (
            settings.effectiveSeed,
            settings.themeMode,
            settings.pureBlackDarkMode,
          ),
        );
    final seed = themeState.$1;
    final themeMode = themeState.$2;
    final pureBlackDarkMode = themeState.$3;
    final lightTheme = _buildTheme(
      ColorScheme.fromSeed(seedColor: seed),
      false,
    );
    var darkScheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.dark,
    );
    if (pureBlackDarkMode) {
      darkScheme = darkScheme.copyWith(
        surface: Colors.black,
        surfaceContainerLowest: Colors.black,
        surfaceContainerLow: const Color(0xFF050505),
        surfaceContainer: const Color(0xFF090909),
        surfaceContainerHigh: const Color(0xFF101010),
        surfaceContainerHighest: const Color(0xFF171717),
        surfaceTint: Colors.black,
      );
    }
    final darkTheme = _buildTheme(darkScheme, true);

    return MaterialApp(
      navigatorKey: appNavigatorKey,
      title: '$kAppName $kAppVersion',
      debugShowCheckedModeBanner: false,
      builder: (_, child) => ValueListenableBuilder<bool>(
        valueListenable: RenderActivity.instance,
        child: child,
        builder: (_, active, child) => TickerMode(
          enabled: active,
          child: IgnorePointer(ignoring: !active, child: child),
        ),
      ),
      themeMode: themeMode,
      theme: lightTheme,
      darkTheme: darkTheme,
      // 换歌 → 封面取色 → 种子色变化时，整套配色做补间过渡而不是硬切
      themeAnimationDuration: accentTransition,
      themeAnimationCurve: Curves.easeOutCubic,
      home: const AppShell(),
    );
  }

  /// Material Design 3：全部走 M3 组件 + M3 形状刻度
  /// （corner: xs 4 / s 8 / m 12 / l 16 / xl 28 / full）
  ThemeData _buildTheme(ColorScheme scheme, bool dark) {
    final base = ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      visualDensity: VisualDensity.standard,
      fontFamily: _platformFont(),
    );
    final text = base.textTheme.apply(
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );
    return base.copyWith(
      scaffoldBackgroundColor: scheme.surface,
      splashFactory: InkSparkle.splashFactory,
      textTheme: text,

      // ---- M3 顶栏 / 列表 / 卡片 ----
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: scheme.surfaceTint,
        elevation: 0,
        scrolledUnderElevation: 3,
        centerTitle: false,
        titleTextStyle: text.titleLarge,
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        selectedColor: scheme.onSecondaryContainer,
        selectedTileColor: scheme.secondaryContainer,
        minVerticalPadding: 10,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        space: 1,
        thickness: 1,
      ),

      // ---- M3 按钮：full-shape(stadium)，高 40 ----
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 40),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          shape: const StadiumBorder(),
          textStyle: text.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 40),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          shape: const StadiumBorder(),
          side: BorderSide(color: scheme.outline),
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 40),
          shape: const StadiumBorder(),
          textStyle: text.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(40, 40),
          shape: const CircleBorder(),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        side: BorderSide(color: scheme.outlineVariant),
        backgroundColor: Colors.transparent,
        labelStyle: text.labelLarge,
      ),

      // ---- M3 弹层 ----
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        elevation: 3,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
        actionTextColor: scheme.inversePrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(4),
        ),
        textStyle: text.bodySmall?.copyWith(color: scheme.onInverseSurface),
        waitDuration: const Duration(milliseconds: 400),
      ),

      // ---- M3 导航 / 滑块 / 进度 ----
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: Colors.transparent,
        indicatorColor: scheme.secondaryContainer,
        labelType: NavigationRailLabelType.none,
      ),
      navigationDrawerTheme: NavigationDrawerThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.secondaryContainer,
        indicatorShape: const StadiumBorder(),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 4,
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.surfaceContainerHighest,
        thumbColor: scheme.primary,
      ),
      // 自定义滚动条：常驻可拖拽、全圆角（对齐原项目右侧细滚动条）
      scrollbarTheme: ScrollbarThemeData(
        thumbVisibility: const WidgetStatePropertyAll(true),
        interactive: true,
        thickness: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.hovered) ? 10 : 6,
        ),
        radius: const Radius.circular(999),
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.dragged)
              ? scheme.primary
              : states.contains(WidgetState.hovered)
              ? scheme.primary.withOpacity(0.7)
              : scheme.outlineVariant,
        ),
        crossAxisMargin: 2,
        mainAxisMargin: 6,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
      ),
      switchTheme: SwitchThemeData(
        thumbIcon: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? const Icon(Icons.check, size: 16)
              : null,
        ),
      ),

      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilderPatch(),
        },
      ),
    );
  }

  static String? _platformFont() =>
      null; // 跟随系统（Windows: 微软雅黑 / macOS: PingFang）
}

/// macOS 上使用轻微的滑动转场
class CupertinoPageTransitionsBuilderPatch extends PageTransitionsBuilder {
  const CupertinoPageTransitionsBuilderPatch();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.02), end: Offset.zero).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    );
  }
}

class _CloseChoice {
  const _CloseChoice(this.action, this.remember);

  /// 'tray' | 'exit'
  final String action;
  final bool remember;
}
