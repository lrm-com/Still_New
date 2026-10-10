import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import '../main.dart' show kAppName, kAppVersion;
import '../services/library_service.dart';
import '../services/playlist_service.dart';
import 'nav.dart';
import 'pages/albums_page.dart';
import 'pages/artists_page.dart';
import 'pages/eq_page.dart';
import 'pages/folders_page.dart';
import 'pages/genres_page.dart';
import 'pages/library_page.dart';
import 'pages/settings_page.dart';
import 'pages/songs_page.dart';
import 'now_playing/cover_layer.dart';
import 'now_playing/fullscreen_lyrics.dart';
import 'now_playing/now_playing_controller.dart';
import 'pages/unreadable_page.dart';
import 'widgets/global_search.dart';
import 'widgets/bottom_bar.dart';
import 'widgets/cover_art.dart';

enum MainSection {
  songs('歌曲', Icons.piano_rounded),
  artists('艺术家', Icons.mic_rounded),
  albums('专辑', Icons.album_rounded),
  folders('文件夹', Icons.folder_rounded),
  genres('曲风', Icons.graphic_eq_rounded),
  library('音乐库', Icons.video_library_rounded),
  unreadable('不可读文件', Icons.report_gmailerrorred_rounded),
  settings('设置', Icons.settings_rounded);

  const MainSection(this.label, this.icon);
  final String label;
  final IconData icon;
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  MainSection _section = MainSection.songs;
  bool _dragging = false;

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
    for (final dir in dirs) {
      await library.addFolder(dir);
    }
    if (dirs.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已导入 ${dirs.length} 个文件夹，正在扫描…')),
      );
    }
  }

  void _select(MainSection s) {
    setState(() => _section = s);
    while (AppNav.nav.canPop()) {
      AppNav.nav.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final np = context.watch<NowPlayingController>();

    return CallbackShortcuts(
      bindings: {
        // 全局搜索：Ctrl + F / ⌘ + F
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            () => showGlobalSearch(context),
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
            () => showGlobalSearch(context),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
      // 整个应用只有一个 Stack：主内容 / 全屏歌词覆盖层 / 常驻底栏 / 共享封面。
      // 底栏与封面在「展开 - 收起」之间都不会被重建，因此封面是真正的位移动画。
      body: Stack(
        children: [
          // ---------- 1. 主内容（侧栏 + 内容区，支持拖拽导入） ----------
          Positioned.fill(
            bottom: kBottomBarHeight,
            child: DropTarget(
              onDragEntered: (_) => setState(() => _dragging = true),
              onDragExited: (_) => setState(() => _dragging = false),
              onDragDone: _onDrop,
              child: Column(
              children: [
                const _TitleBar(),
                Expanded(
                  child: Row(
                    children: [
                      _Sidebar(section: _section, onSelect: _select),
                      Expanded(
                        child: ClipRRect(
                          borderRadius:
                              const BorderRadius.only(topLeft: Radius.circular(16)),
                          child: Container(
                            color: scheme.surface,
                            child: Navigator(
                              key: AppNav.key,
                              onGenerateRoute: (routeSettings) {
                                if (routeSettings.name == '/eq') {
                                  return MaterialPageRoute(
                                      builder: (_) => const EqPage());
                                }
                                return PageRouteBuilder(
                                  transitionDuration:
                                      const Duration(milliseconds: 220),
                                  pageBuilder: (_, a, __) => FadeTransition(
                                    opacity: a,
                                    child: _SectionHost(section: _section),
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

          // ---------- 1b. 拖拽导入提示 ----------
          if (_dragging)
            Positioned.fill(
              bottom: kBottomBarHeight,
              child: IgnorePointer(
                child: Container(
                  color: scheme.scrim.withOpacity(0.45),
                  alignment: Alignment.center,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 28),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(color: scheme.primary, width: 2),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.file_download_outlined,
                            size: 44, color: scheme.primary),
                        const SizedBox(height: 12),
                        Text('松开以导入到音乐库',
                            style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text('支持文件夹与音频文件（递归扫描）',
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // ---------- 2. 全屏歌词覆盖层（在底栏之下） ----------
          if (np.isOpen)
            Positioned.fill(
              bottom: 0,
              child: TweenAnimationBuilder<double>(
                duration: const Duration(milliseconds: 320),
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

          // ---------- 3. 常驻底栏（唯一实例，全屏时随 HUD 淡出） ----------
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 240),
              opacity: np.hudVisible ? 1 : 0,
              child: IgnorePointer(
                ignoring: !np.hudVisible,
                child: const BottomBar(),
              ),
            ),
          ),

          // ---------- 4. 共享封面（四个落点之间位移） ----------
          const CoverLayer(),
        ],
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
    return IndexedStack(
      index: MainSection.values.indexOf(section),
      children: const [
        SongsPage(),
        ArtistsPage(),
        AlbumsPage(),
        FoldersPage(),
        GenresPage(),
        LibraryPage(),
        UnreadablePage(),
        SettingsPage(),
      ],
    );
  }
}

/// 自绘标题栏（窗口为 hidden title bar）
class _TitleBar extends StatelessWidget {
  const _TitleBar();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 44,
      child: DragToMoveArea(
        child: Row(
          children: [
            const SizedBox(width: 14),
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(7),
              ),
              alignment: Alignment.center,
              child: Text('S',
                  style: TextStyle(
                      color: scheme.onPrimary,
                      fontWeight: FontWeight.w900,
                      fontSize: 15)),
            ),
            const SizedBox(width: 10),
            Text('$kAppName  $kAppVersion',
                style: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const Spacer(),
            IconButton(
              tooltip: '全局搜索 (Ctrl/⌘ + F)',
              iconSize: 18,
              icon: const Icon(Icons.search_rounded),
              onPressed: () => showGlobalSearch(context),
            ),
            const _WindowButtons(),
          ],
        ),
      ),
    );
  }
}

class _WindowButtons extends StatelessWidget {
  const _WindowButtons();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          iconSize: 16,
          icon: const Icon(Icons.remove),
          onPressed: windowManager.minimize,
        ),
        IconButton(
          iconSize: 16,
          icon: const Icon(Icons.crop_square),
          onPressed: () async => await windowManager.isMaximized()
              ? windowManager.unmaximize()
              : windowManager.maximize(),
        ),
        IconButton(
          iconSize: 16,
          icon: const Icon(Icons.close),
          onPressed: windowManager.close,
        ),
      ],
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

    return SizedBox(
      width: 260,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
              children: [
                for (final s in MainSection.values) ...[
                  _NavItem(
                    icon: s.icon,
                    label: s.label,
                    selected: section == s,
                    onTap: () => onSelect(s),
                  ),
                  if (s == MainSection.folders || s == MainSection.library)
                    const SizedBox(height: 6),
                ],
                const Divider(height: 20),
                _NavItem(
                  icon: Icons.star_rounded,
                  label: '新建歌单',
                  selected: false,
                  onTap: () => _createPlaylist(context),
                ),
                _NavItem(
                  icon: Icons.favorite_rounded,
                  label: '我喜欢的 (${playlists.favorites.length})',
                  selected: false,
                  onTap: () {
                    final pl = playlists.playlists.where((p) => p.name == '我喜欢的');
                    if (pl.isNotEmpty) AppNav.openPlaylist(pl.first);
                  },
                ),
                for (final pl in playlists.playlists)
                  _PlaylistItem(
                    name: pl.name,
                    cover: playlists.coverOf(pl),
                    onTap: () => AppNav.openPlaylist(pl),
                  ),
              ],
            ),
          ),
          if (library.scanning)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('正在扫描 ${library.progress.done}/${library.progress.total}',
                      style: Theme.of(context).textTheme.labelSmall),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: library.progress.value == 0 ? null : library.progress.value,
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text('${library.songCount} 首歌曲',
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: scheme.onSurfaceVariant)),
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
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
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
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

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
            height: 56,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Icon(icon,
                    size: 24,
                    color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected
                              ? scheme.onSecondaryContainer
                              : scheme.onSurfaceVariant,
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

class _PlaylistItem extends StatelessWidget {
  const _PlaylistItem({required this.name, required this.cover, required this.onTap});
  final String name;
  final String? cover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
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
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
