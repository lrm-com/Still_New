import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../core/search.dart';
import '../../models/models.dart';
import '../../services/library_service.dart';
import '../nav.dart';
import 'cover_art.dart';

/// 全局搜索（Ctrl/⌘ + F 或标题栏放大镜）——对齐原项目的顶栏统一搜索：
/// 一个输入框同时搜 歌曲 / 专辑 / 艺术家，支持拼音与首字母；
/// 歌曲回车即播放，专辑 / 艺术家回车进入对应页面。
Future<void> showGlobalSearch(BuildContext context) => showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.35),
      builder: (_) => const _GlobalSearchDialog(),
    );

class _GlobalSearchDialog extends StatefulWidget {
  const _GlobalSearchDialog();

  @override
  State<_GlobalSearchDialog> createState() => _GlobalSearchDialogState();
}

class _GlobalSearchDialogState extends State<_GlobalSearchDialog> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  String _q = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final q = _q.trim();
    final songs = q.isEmpty
        ? const <Song>[]
        : library.songs
            .where((s) => matchesPinyinSearch(
                [s.title, s.artistsRaw, s.album, s.fileName], q))
            .take(8)
            .toList();
    final albums = q.isEmpty
        ? const <Album>[]
        : library.albums
            .where((a) => matchesPinyinSearch([a.name, a.albumArtist], q))
            .take(4)
            .toList();
    final artists = q.isEmpty
        ? const <Artist>[]
        : library.artists
            .where((a) => matchesPinyinSearch([a.name], q))
            .take(4)
            .toList();

    final empty = q.isNotEmpty &&
        songs.isEmpty &&
        albums.isEmpty &&
        artists.isEmpty;

    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.only(top: 90, left: 24, right: 24),
      backgroundColor: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
              child: Row(
                children: [
                  const Icon(Icons.search_rounded),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      focusNode: _focus,
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        hintText: '搜索歌曲 / 专辑 / 艺术家（支持拼音、首字母，如 xlaq）',
                      ),
                      onChanged: (v) => setState(() => _q = v),
                      onSubmitted: (_) {
                        if (songs.isNotEmpty) _playSong(songs.first, songs);
                      },
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: empty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 48),
                      child: Text('没有匹配的结果',
                          style: TextStyle(color: scheme.onSurfaceVariant)),
                    )
                  : ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      children: [
                        if (q.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
                            child: Text(
                              '提示：Ctrl / ⌘ + F 可随时呼出搜索；回车直接播放第一条结果。',
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        if (songs.isNotEmpty) _header(context, '歌曲'),
                        for (final s in songs)
                          ListTile(
                            leading: CoverArt(
                                path: s.coverPath, size: 40, radius: 8),
                            title: Text(s.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text('${s.artistsRaw} · ${s.album}',
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            onTap: () => _playSong(s, songs),
                          ),
                        if (albums.isNotEmpty) _header(context, '专辑'),
                        for (final a in albums)
                          ListTile(
                            leading: CoverArt(
                                path: a.coverPath, size: 40, radius: 8),
                            title: Text(a.name,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                                '${a.albumArtist}${a.year != null ? ' · ${a.year}' : ''}'),
                            onTap: () {
                              Navigator.of(context).pop();
                              AppNav.openAlbum(a.key);
                            },
                          ),
                        if (artists.isNotEmpty) _header(context, '艺术家'),
                        for (final a in artists)
                          ListTile(
                            leading: ClipOval(
                              child: CoverArt(
                                  path: a.coverPath, size: 40, radius: 40),
                            ),
                            title: Text(a.name),
                            subtitle: Text(
                                '${a.songs.length} 首 · ${a.albums.length} 张专辑'),
                            onTap: () {
                              Navigator.of(context).pop();
                              AppNav.openArtist(a.name);
                            },
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
        child: Text(text,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w800,
                )),
      );

  void _playSong(Song s, List<Song> list) {
    context
        .read<PlayerService>()
        .playQueue(list, startIndex: list.indexOf(s).clamp(0, list.length - 1));
    Navigator.of(context).pop();
  }
}
