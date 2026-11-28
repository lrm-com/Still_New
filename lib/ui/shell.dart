import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import '../audio/player_service.dart';
import 'widgets/playback_shortcuts.dart';

import '../main.dart' show kAppName, kAppVersion;
import '../models/models.dart';
import '../services/library_service.dart';
import '../services/settings_service.dart';
import '../services/playlist_service.dart';
import '../services/window_actions.dart';
import 'nav.dart';
import 'pages/albums_page.dart';
import 'pages/artists_page.dart';
import 'pages/eq_page.dart';
import 'pages/folders_page.dart';
import 'pages/playlists_page.dart';
import 'pages/library_page.dart';
import 'pages/settings_page.dart';
import 'pages/songs_page.dart';
import 'now_playing/cover_layer.dart';
import 'now_playing/fullscreen_lyrics.dart';
import 'now_playing/now_playing_controller.dart';
import 'pages/unreadable_page.dart';
import 'widgets/bottom_bar.dart';
import 'widgets/cover_art.dart';
import 'widgets/retained_pages.dart';
import 'widgets/tooltip_semantics_boundary.dart';

enum MainSection {
  songs('歌曲', Icons.music_note_rounded),
  artists('艺术家', Icons.people_alt_rounded),
  albums('专辑', Icons.album_rounded),
  folders('文件夹', Icons.folder_rounded),
  // 原项目侧栏只有六项（歌曲 / 艺术家 / 专辑 / 文件夹 / 音乐库 / 设置）；
  // 歌单网格、不可读音轨不占侧栏位置，分别从「我的歌单」分区、
  // 标题栏警告进入。
  playlists('歌单', Icons.queue_music_rounded, inNav: false),
  library('音乐库', Icons.library_music_rounded),
  unreadable('不可读文件', Icons.report_gmailerrorred_rounded, inNav: false),
  settings('设置', Icons.settings_rounded);

  const MainSection(this.label, this.icon, {this.inNav = true});
  final String label;
  final IconData icon;

  /// 是否出现在左侧导航里
  final bool inNav;
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  MainSection _section = MainSection.songs;
  final _selectedSection = ValueNotifier(MainSection.songs);

  @override
  void initState() {
    super.initState();
    // 供 AppNav.openSection 切换侧栏分区（不可读页的「无视并退出此页面」等）
    AppNav.onSelectSection = (s) {
      if (mounted) {
        setState(() => _section = s);
        _selectedSection.value = s;
      }
    };
  }

  bool _dragging = false;

  @override
  void dispose() {
    AppNav.onSelectSection = null;
    _selectedSection.dispose();
    super.dispose();
  }

  /// 拖拽导入：文件夹直接加入音乐库；拖的是音频文件则加入其所在目录
  Future<void> _onDrop(DropDoneDetails details) async {
    setState(() => _dragging = false);
    final library = context.read<LibraryService>();
    final dirs = <String>{};
    for (final f in details.files) {
      final path = f.path;
      if (FileSystemEntity.isDirectorySync(path)) {
        dirs.add(path);
      } else {
        dirs.add(p.dirname(path));
      }
    }
    if (dirs.isNotEmpty) await library.addFolders(dirs);
  }

  void _select(MainSection s) {
    setState(() => _section = s);
    _selectedSection.value = s;
    while (AppNav.nav.canPop()) {
      AppNav.nav.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final np = context.watch<NowPlayingController>();

    return PlaybackShortcuts(
      onToggle: () {
        context.read<PlayerService>().toggle();
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          // 整个应用只有一个 Stack：主内容 / 全屏歌词覆盖层 / 常驻底栏 / 共享封面。
          // 底栏与封面在「展开 - 收起」之间都不会被重建，因此封面是真正的位移动画。
          body: LayoutBuilder(
            builder: (context, constraints) {
              np.syncShellSize(constraints.biggest);
              return MouseRegion(
                onHover: (_) {
                  if (np.isOpen) np.revealHud();
                },
                child: Stack(
                  children: [
                    // Key each persistent layer: conditional overlays must not replace its State.
                    // ---------- 1. 主内容（侧栏 + 内容区，支持拖拽导入） ----------
                    Positioned.fill(
                      key: const ValueKey('shell-content'),
                      bottom: kBottomBarHeight,
                      // 全屏歌词打开时：整块内容不参与布局/绘制（Offstage 不是透明，是真的不画），
                      // 同时停掉页面自己的 Ticker。此前 Stack 会把它连同覆盖层一起每帧重画。
                      child: RepaintBoundary(
                        child: TickerMode(
                          enabled: !np.isOpen,
                          child: Offstage(
                            offstage: np.isOpen,
                            child: DropTarget(
                              onDragEntered: (_) =>
                                  setState(() => _dragging = true),
                              onDragExited: (_) =>
                                  setState(() => _dragging = false),
                              onDragDone: _onDrop,
                              child: Column(
                                children: [
                                  if (np.isOpen)
                                    const SizedBox(height: 44)
                                  else
                                    const _TitleBar(),
                                  Expanded(
                                    child: Row(
                                      children: [
                                        _Sidebar(
                                          section: _section,
                                          onSelect: _select,
                                        ),
                                        Expanded(
                                          child: ClipRRect(
                                            borderRadius:
                                                const BorderRadius.only(
                                                  topLeft: Radius.circular(16),
                                                ),
                                            child: Container(
                                              color: scheme.surface,
                                              child: Navigator(
                                                key: AppNav.key,
                                                observers: [
                                                  AppNav.heroController,
                                                  AppNav.observer,
                                                ],
                                                onGenerateRoute: (routeSettings) {
                                                  if (routeSettings.name ==
                                                      '/eq') {
                                                    return MaterialPageRoute(
                                                      builder: (_) =>
                                                          const EqPage(),
                                                    );
                                                  }
                                                  return PageRouteBuilder(
                                                    transitionDuration:
                                                        const Duration(
                                                          milliseconds: 220,
                                                        ),
                                                    pageBuilder: (_, a, __) => FadeTransition(
                                                      opacity: a,
                                                      child:
                                                          ValueListenableBuilder<
                                                            MainSection
                                                          >(
                                                            valueListenable:
                                                                _selectedSection,
                                                            builder:
                                                                (
                                                                  _,
                                                                  section,
                                                                  __,
                                                                ) => _SectionHost(
                                                                  section:
                                                                      section,
                                                                ),
                                                          ),
                                                    ),
                                                  );
                                                },
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // ---------- 1b. 拖拽导入提示 ----------
                    if (_dragging)
                      Positioned.fill(
                        bottom: kBottomBarHeight,
                        child: IgnorePointer(
                          child: Container(
                            color: scheme.scrim.withOpacity(0.45),
                            alignment: Alignment.center,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 36,
                                vertical: 28,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(28),
                                border: Border.all(
                                  color: scheme.primary,
                                  width: 2,
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.file_download_outlined,
                                    size: 44,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    '松开以导入到音乐库',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleMedium,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '支持文件夹与音频文件（递归扫描）',
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                    // ---------- 2. 全屏歌词覆盖层（在底栏之下） ----------
                    if (np.isOpen)
                      Positioned.fill(
                        key: const ValueKey('fullscreen-lyrics'),
                        bottom: 0,
                        child: RepaintBoundary(
                          child: TweenAnimationBuilder<double>(
                            duration: kCoverMoveDuration,
                            curve: Curves.easeOutCubic,
                            tween: Tween(begin: 0, end: 1),
                            builder: (_, t, child) => Opacity(
                              opacity: t,
                              child: Transform.translate(
                                offset: Offset(0, (1 - t) * 24),
                                child: child,
                              ),
                            ),
                            child: const FullscreenLyrics(),
                          ),
                        ),
                      ),

                    // ---------- 3. 常驻底栏：整体跟随 HUD 淡入淡出，不销毁状态
                    const Positioned(
                      key: ValueKey('shell-footer'),
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: RepaintBoundary(child: BottomBar()),
                    ),

                    // ---------- 4. 共享封面（四个落点之间位移） ----------
                    // CoverLayer 自己返回 Positioned，必须是 Stack 的直接子节点：
                    // 外面再套任何 RenderObjectWidget（RepaintBoundary / Padding …）都会让
                    // ParentData 失效 —— 封面会被当成普通子节点拉满窗口并盖住整个 UI。
                    // 它的重绘隔离放在 CoverLayer 内部（见 cover_layer.dart）。
                    const CoverLayer(key: ValueKey('shared-cover')),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 根据选中的分区显示主页面（保持各页滚动状态）
class _SectionHost extends StatelessWidget {
  const _SectionHost({required this.section});
  final MainSection section;

  @override
  Widget build(BuildContext context) {
    final selectedIndex = MainSection.values.indexOf(section);
    final fullscreen = context.select<NowPlayingController, bool>(
      (controller) => controller.isOpen,
    );
    return TickerMode(
      enabled: !fullscreen,
      child: RetainedPages(
        index: selectedIndex,
        ephemeral: {MainSection.settings.index},
        builders: [
          (_) => const SongsPage(),
          (_) => const ArtistsPage(),
          (_) => const AlbumsPage(),
          (_) => const FoldersPage(),
          (_) => const PlaylistsPage(),
          (_) => const LibraryPage(),
          (_) => const UnreadablePage(),
          (_) => const SettingsPage(),
        ],
      ),
    );
  }
}

/// 自绘标题栏（窗口为 hidden title bar）
class _TitleBar extends StatelessWidget {
  const _TitleBar();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final library = context.watch<LibraryService>();
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 760;
    final unreadable = context.watch<SettingsService>().warnUnreadable
        ? library.unreadableSongs.length
        : 0;
    return SizedBox(
      height: 44,
      child: DragToMoveArea(
        child: Row(
          children: [
            SizedBox(width: compact ? 8 : 14),
            // 应用 logo（原项目 `h-7 w-7 rounded-md object-contain`，
            // 深色模式用黑底版、浅色模式用白底版）
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.asset(
                Theme.of(context).brightness == Brightness.dark
                    ? 'assets/logo/still_logo_black.png'
                    : 'assets/logo/still_logo_white.png',
                width: 28,
                height: 28,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
              ),
            ),
            if (!compact) ...[
              const SizedBox(width: 10),
              // 原项目标题栏：应用名大号黑体 + 紧跟的小号版本号
              Text(
                kAppName,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  height: 1,
                ),
              ),
              const SizedBox(width: 7),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  kAppVersion,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 16),
            ] else
              const SizedBox(width: 8),

            ValueListenableBuilder<bool>(
              valueListenable: AppNav.canGoBack,
              builder: (context, canPop, _) {
                return TooltipSemanticsBoundary(
                  child: IconButton(
                    tooltip: '返回',
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: canPop ? AppNav.pop : null,
                  ),
                );
              },
            ),
            // 扫描进度
            if (library.scanning && !compact)
              _TitleChip(
                color: scheme.primary,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text('正在扫描音乐'),
                    const SizedBox(width: 8),
                    Text(
                      library.progress.total > 0
                          ? '${((library.progress.done / library.progress.total) * 100).clamp(0, 100).round()}%'
                          : '…',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),

            // 无法读取的音轨警告
            if (unreadable > 0)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: () => AppNav.openUnreadable(),
                  child: _TitleChip(
                    color: const Color(0xFFE0A030),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.warning_amber_rounded, size: 15),
                        const SizedBox(width: 6),
                        Text(compact ? '$unreadable' : '$unreadable 首无法读取'),
                      ],
                    ),
                  ),
                ),
              ),

            const Spacer(),
            const _WindowButtons(),
          ],
        ),
      ),
    );
  }
}

/// 标题栏上的小胶囊（扫描进度 / 警告）
class _TitleChip extends StatelessWidget {
  const _TitleChip({required this.child, required this.color});

  final Widget child;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: color,
        ),
        child: child,
      ),
    );
  }
}

/// 窗口按钮：46x40 方块、关闭键悬停变红（对齐原项目 / Windows 习惯）
class _WindowButtons extends StatefulWidget {
  const _WindowButtons();

  @override
  State<_WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<_WindowButtons> {
  final _actions = WindowActions();

  @override
  void initState() {
    super.initState();
    _actions.init();
  }

  @override
  void dispose() {
    _actions.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _actions,
      builder: (_, __) => Row(
        children: [
          _WinButton(
            icon: Icons.fullscreen_rounded,
            tooltip: '全屏',
            onPressed: _actions.busy ? null : _actions.toggleFullscreen,
          ),
          _WinButton(
            icon: Icons.remove,
            tooltip: '最小化',
            onPressed: _actions.busy ? null : _actions.minimize,
          ),
          _WinButton(
            icon: _actions.maximized ? Icons.filter_none : Icons.crop_square,
            tooltip: '最大化 / 还原',
            onPressed: _actions.busy ? null : _actions.toggleMaximize,
          ),
          _WinButton(
            icon: Icons.close,
            tooltip: '关闭',
            danger: true,
            onPressed: _actions.busy ? null : _actions.close,
          ),
        ],
      ),
    );
  }
}

class _WinButton extends StatefulWidget {
  const _WinButton({
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.danger = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final bool danger;

  @override
  State<_WinButton> createState() => _WinButtonState();
}

class _WinButtonState extends State<_WinButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = !_hover
        ? Colors.transparent
        : widget.danger
        ? const Color(0xFFC42B1C)
        : scheme.onSurface.withOpacity(0.08);
    return Semantics(
      container: true,
      button: true,
      label: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onPressed,
          child: Container(
            width: 46,
            height: 40,
            color: bg,
            alignment: Alignment.center,
            child: Icon(
              widget.icon,
              size: 16,
              color: _hover && widget.danger
                  ? Colors.white
                  : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.section, required this.onSelect});

  final MainSection section;
  final ValueChanged<MainSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playlists = context.watch<PlaylistService>();
    final library = context.watch<LibraryService>();
    final compact = MediaQuery.sizeOf(context).width < 900;

    return SizedBox(
      width: compact ? 72 : 256,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                compact ? 6 : 10,
                4,
                compact ? 6 : 10,
                10,
              ),
              children: [
                for (final s in MainSection.values)
                  if (s.inNav)
                    _NavItem(
                      icon: s.icon,
                      label: s.label,
                      selected: section == s,
                      compact: compact,
                      onTap: () => onSelect(s),
                    ),
                if (!compact) ...[
                  // ---- 我的歌单（对齐原项目：小标题 + 右侧新建圆钮 + 歌单行）----
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 0, 2, 6),
                    child: Row(
                      children: [
                        Text(
                          '我的歌单',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                        const Spacer(),
                        TooltipSemanticsBoundary(
                          child: Tooltip(
                            message: '新建歌单',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => _createPlaylist(context),
                              child: Container(
                                height: 28,
                                width: 28,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: scheme.outlineVariant,
                                  ),
                                ),
                                child: Icon(
                                  Icons.add_rounded,
                                  size: 16,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (playlists.playlists.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                      child: Text(
                        '还没有歌单',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  for (final pl in playlists.playlists)
                    _PlaylistItem(
                      name: pl.name,
                      cover: playlists.coverOf(pl),
                      onTap: () => AppNav.openPlaylist(pl),
                      onContext: (pos) =>
                          _showPlaylistMenu(context, pos, pl, playlists),
                    ),
                ],
              ],
            ),
          ),
          if (!library.scanning && !compact)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '${library.songCount} 首歌曲',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _createPlaylist(BuildContext context) {
    final controller = TextEditingController(text: '新建歌单');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建歌单'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: '歌单名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              context.read<PlaylistService>().create(controller.text.trim());
              Navigator.pop(ctx);
            },
            child: const Text('创建'),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // M3 Navigation drawer item：高 56 / 全圆角(28) / 左右 24 内边距
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: selected ? scheme.secondaryContainer : Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: compact ? 48 : 56,
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 20),
            child: Row(
              mainAxisAlignment: compact
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              children: [
                Icon(
                  icon,
                  size: 24,
                  color: selected
                      ? scheme.onSecondaryContainer
                      : scheme.onSurfaceVariant,
                ),
                if (!compact) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected
                            ? scheme.onSecondaryContainer
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 侧栏歌单右键：重命名 / 删除（对齐原项目 playlistContextMenu）
Future<void> _showPlaylistMenu(
  BuildContext context,
  Offset pos,
  Playlist pl,
  PlaylistService service,
) async {
  final scheme = Theme.of(context).colorScheme;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final value = await showMenu<String>(
    context: context,
    position: RelativeRect.fromLTRB(
      pos.dx,
      pos.dy,
      overlay.size.width - pos.dx,
      0,
    ),
    constraints: const BoxConstraints(minWidth: 200),
    items: [
      PopupMenuItem(
        enabled: false,
        height: 32,
        child: Text(
          pl.name,
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ),
      const PopupMenuDivider(),
      const PopupMenuItem(value: 'rename', child: Text('重命名歌单')),
      PopupMenuItem(
        value: 'delete',
        child: Text('删除歌单', style: TextStyle(color: scheme.error)),
      ),
    ],
  );
  if (value == 'delete') {
    service.remove(pl);
  } else if (value == 'rename' && context.mounted) {
    final controller = TextEditingController(text: pl.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名歌单'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '歌单名称'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty) {
      service.rename(pl, name.trim());
    }
  }
}

class _PlaylistItem extends StatelessWidget {
  const _PlaylistItem({
    required this.name,
    required this.cover,
    required this.onTap,
    this.onContext,
  });
  final String name;
  final String? cover;
  final VoidCallback onTap;
  final void Function(Offset position)? onContext;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: GestureDetector(
        onSecondaryTapDown: (d) => onContext?.call(d.globalPosition),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
            child: Row(
              children: [
                CoverArt(path: cover, size: 28, radius: 6),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
