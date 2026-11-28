import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../models/models.dart';
import '../../services/library_service.dart';
import '../../services/playlist_service.dart';
import '../nav.dart';
import 'cover_art.dart';

String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// 可点击的次级文本（艺术家 / 专辑），点击跳转对应页面
class LinkText extends StatefulWidget {
  const LinkText({
    super.key,
    required this.text,
    required this.onTap,
    this.style,
    this.maxLines = 1,
  });

  final String text;
  final VoidCallback onTap;
  final TextStyle? style;
  final int maxLines;

  @override
  State<LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<LinkText> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final style = widget.style ?? Theme.of(context).textTheme.bodyMedium;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Text(
          widget.text,
          maxLines: widget.maxLines,
          overflow: TextOverflow.ellipsis,
          style: style?.copyWith(
            decoration: _hover ? TextDecoration.underline : null,
            decorationColor: style.color,
            color: _hover ? Theme.of(context).colorScheme.primary : style.color,
          ),
        ),
      ),
    );
  }
}

/// 歌曲行：封面 + 标题 + 艺术家(可跳转) + 专辑(可跳转) + 时长
class SongTile extends StatefulWidget {
  const SongTile({
    super.key,
    required this.song,
    required this.context_,
    this.showCover = true,
    this.showAlbum = true,
    this.trackNumber,
    this.dense = false,
    this.onTap,
    this.selectable = false,
    this.selected = false,
    this.onSelectToggle,
    this.highlight = false,
    this.showYear = true,
    this.onRemoveFromPlaylist,
    this.heroAlbumFromSong = true,
    this.heroArtistFromSong = true,
  });

  final Song song;

  /// 点击播放时作为播放队列的上下文列表
  final List<Song> context_;
  final bool showCover;
  final bool showAlbum;
  final int? trackNumber;
  final bool dense;
  final VoidCallback? onTap;

  // ---- 多选模式 ----
  final bool selectable;
  final bool selected;
  final VoidCallback? onSelectToggle;

  /// 「定位当前歌曲」后短暂描边高亮（原项目 locatedTrackId 的 ring-2）
  final bool highlight;

  /// 年份列（与列头 封面/歌曲/专辑/年份/时长 对应）
  final bool showYear;

  /// 在歌单详情页里右键才会出现「从当前歌单移除」
  final VoidCallback? onRemoveFromPlaylist;
  final bool heroAlbumFromSong;
  final bool heroArtistFromSong;

  @override
  State<SongTile> createState() => _SongTileState();
}

class _SongTileState extends State<SongTile> {
  bool _hover = false;
  Object? _activeCoverHeroTag;

  Future<void> _openArtist(String name) async {
    if (!widget.heroArtistFromSong) {
      AppNav.openArtist(name);
      return;
    }
    final tag = artistCoverHeroTag(name);
    setState(() => _activeCoverHeroTag = tag);
    try {
      await AppNav.openArtistWithCoverHero(name, tag);
    } finally {
      if (mounted) setState(() => _activeCoverHeroTag = null);
    }
  }

  Future<void> _openAlbum(String albumKey) async {
    if (!widget.heroAlbumFromSong) {
      AppNav.openAlbum(albumKey);
      return;
    }
    final tag = albumCoverHeroTag(albumKey);
    setState(() => _activeCoverHeroTag = tag);
    try {
      await AppNav.openAlbumWithCoverHero(albumKey, tag);
    } finally {
      if (mounted) setState(() => _activeCoverHeroTag = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final player = context.watch<PlayerService>();
    final library = context.read<LibraryService>();
    final song = widget.song;
    final isCurrent = player.current?.path == song.path;

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onSecondaryTapDown: (d) => _showMenu(context, d.globalPosition),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onLongPress: widget.onSelectToggle,
          onTap: widget.selectable
              ? widget.onSelectToggle
              : (widget.onTap ??
                    () => player.playSong(song, context: widget.context_)),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: widget.dense ? 54 : 72,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: widget.highlight
                  ? Border.all(color: scheme.primary, width: 2)
                  : null,
              color: widget.selected
                  ? scheme.primaryContainer.withOpacity(0.7)
                  : isCurrent
                  ? scheme.secondaryContainer.withOpacity(0.55)
                  : _hover
                  ? scheme.onSurface.withOpacity(0.05)
                  : Colors.transparent,
            ),
            child: Row(
              children: [
                if (widget.selectable)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Checkbox(
                      value: widget.selected,
                      onChanged: (_) => widget.onSelectToggle?.call(),
                    ),
                  ),
                if (widget.trackNumber != null)
                  // 原项目专辑详情音轨列宽 48px
                  SizedBox(
                    width: 48,
                    child: isCurrent
                        ? Icon(
                            Icons.graphic_eq_rounded,
                            size: 18,
                            color: scheme.primary,
                          )
                        : Text(
                            '${widget.trackNumber}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                  ),
                if (widget.showCover) ...[
                  CoverArt(
                    path: song.coverPath,
                    size: widget.dense ? 40 : 56,
                    radius: 8,
                    heroTag:
                        _activeCoverHeroTag ?? trackCoverHeroTag(song.path),
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  flex: 13,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        song.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: isCurrent ? scheme.primary : null,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Flexible(
                            child: LinkText(
                              text: song.artist,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                              onTap: () => _openArtist(song.primaryArtist),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (widget.showAlbum)
                  Expanded(
                    flex: 10,
                    child: LinkText(
                      text: song.album,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                      onTap: () {
                        if (library.albumByKey(song.albumKey) != null) {
                          _openAlbum(song.albumKey);
                        }
                      },
                    ),
                  ),
                if (widget.showYear)
                  SizedBox(
                    width: 74,
                    child: Text(
                      song.year == null || song.year == 0
                          ? '-'
                          : '${song.year}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                SizedBox(
                  width: 68,
                  child: Text(
                    formatDuration(song.duration),
                    textAlign: TextAlign.right,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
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

  Future<void> _showMenu(BuildContext context, Offset position) async {
    final player = context.read<PlayerService>();
    final playlists = context.read<PlaylistService>();
    final library = context.read<LibraryService>();
    final song = widget.song;
    final scheme = Theme.of(context).colorScheme;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;

    // 菜单结构与原项目一致：标题 → 专辑/艺术家 → 歌单/插播 → 复制/信息 → 移除
    Widget row(String label, [String? hotkey]) => Row(
      children: [
        Text(label),
        if (hotkey != null) ...[
          const Spacer(),
          Text(
            hotkey,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ],
      ],
    );

    final value = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        overlay.size.width - position.dx,
        0,
      ),
      constraints: const BoxConstraints(minWidth: 300, maxWidth: 360),
      items: [
        PopupMenuItem(
          enabled: false,
          height: 32,
          child: Text(
            song.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ),
        PopupMenuItem(value: 'album', child: row('专辑：${song.album}')),
        PopupMenuItem(value: 'artist', child: row('艺术家：${song.artist}')),
        const PopupMenuDivider(),
        PopupMenuItem(value: 'addto', child: row('添加到歌单', '›')),
        PopupMenuItem(value: 'next', child: row('插播（当前播放后）', 'Ctrl+Enter')),
        PopupMenuItem(
          value: 'afterlast',
          child: row('插播（上次插播后）', 'Shift+Enter'),
        ),
        PopupMenuItem(value: 'toend', child: row('插播（队列末尾）', 'Alt+Enter')),
        const PopupMenuDivider(),
        PopupMenuItem(value: 'copypath', child: row('复制文件地址', 'Ctrl+C')),
        PopupMenuItem(value: 'info', child: row('音轨信息', 'Alt+I')),
        const PopupMenuDivider(),
        if (widget.onRemoveFromPlaylist != null)
          PopupMenuItem(
            value: 'removeFromPlaylist',
            child: Text('从当前歌单移除', style: TextStyle(color: scheme.primary)),
          ),
        PopupMenuItem(
          value: 'forget',
          child: Text('从音乐库中移除', style: TextStyle(color: scheme.error)),
        ),
      ],
    );
    if (!mounted || value == null) return;
    switch (value) {
      case 'next':
        player.insertAfterCurrent([song]);
      case 'afterlast':
        player.insertAfterLastInsert([song]);
      case 'toend':
        player.appendToQueue([song]);
      case 'copypath':
        await Clipboard.setData(ClipboardData(text: song.path));
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('已复制文件地址')));
        }
      case 'removeFromPlaylist':
        widget.onRemoveFromPlaylist?.call();
      case 'forget':
        await library.forget([song.path]);
      case 'artist':
        _openArtist(song.primaryArtist);
      case 'album':
        if (library.albumByKey(song.albumKey) != null) {
          _openAlbum(song.albumKey);
        }
      case 'addto':
        _pickPlaylist(context, playlists, song);
      case 'info':
        AppNav.openTrackInfo(song);
    }
  }

  void _pickPlaylist(BuildContext context, PlaylistService service, Song song) {
    showDialog(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('添加到歌单'),
        children: [
          for (final pl in service.playlists)
            SimpleDialogOption(
              onPressed: () {
                service.addSongs(pl, [song]);
                Navigator.pop(ctx);
              },
              child: Text(pl.name),
            ),
          SimpleDialogOption(
            onPressed: () {
              final pl = service.create('新建歌单 ${service.playlists.length + 1}');
              service.addSongs(pl, [song]);
              Navigator.pop(ctx);
            },
            child: const Text('＋ 新建歌单'),
          ),
        ],
      ),
    );
  }
}
