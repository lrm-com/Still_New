import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'main.dart' show kAppName, kAppVersion;
import 'services/settings_service.dart';
import 'ui/shell.dart';

class StillApp extends StatelessWidget {
  const StillApp({super.key});

  /// 换歌后封面取色会改变种子色，主题切换时长（对齐原项目的 accent 过渡）
  static const accentTransition = Duration(milliseconds: 520);

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();

    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        // 强调色来源：手动种子色 / 封面自动取色（AccentMode.cover）
        final seed = settings.effectiveSeed;
        final useDynamic = settings.useSystemAccent &&
            settings.accentMode == AccentMode.manual &&
            lightDynamic != null;
        final light = useDynamic
            ? lightDynamic.harmonized()
            : ColorScheme.fromSeed(seedColor: seed);
        final dark = (settings.useSystemAccent &&
                settings.accentMode == AccentMode.manual &&
                darkDynamic != null)
            ? darkDynamic.harmonized()
            : ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark);

        final lightTheme = _buildTheme(light, false);
        final darkTheme = _buildTheme(
          settings.amoledDark
              ? dark.copyWith(
                  surface: Colors.black, surfaceContainerLowest: Colors.black)
              : dark,
          true,
        );

        return MaterialApp(
          title: '$kAppName $kAppVersion',
          debugShowCheckedModeBanner: false,
          themeMode: settings.themeMode,
          theme: lightTheme,
          darkTheme: darkTheme,
          // 换歌 → 封面取色 → 种子色变化时，整套配色做补间过渡而不是硬切
          themeAnimationDuration: accentTransition,
          themeAnimationCurve: Curves.easeOutCubic,
          home: const AppShell(),
        );
      },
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
        contentTextStyle: text.bodyMedium?.copyWith(color: scheme.onInverseSurface),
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
            (states) => states.contains(WidgetState.hovered) ? 10 : 6),
        radius: const Radius.circular(999),
        thumbColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.dragged)
                ? scheme.primary
                : states.contains(WidgetState.hovered)
                    ? scheme.primary.withOpacity(0.7)
                    : scheme.outlineVariant),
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

      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilderPatch(),
      }),
    );
  }

  static String? _platformFont() => null; // 跟随系统（Windows: 微软雅黑 / macOS: PingFang）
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
        position: Tween(begin: const Offset(0, 0.02), end: Offset.zero)
            .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
        child: child,
      ),
    );
  }
}
