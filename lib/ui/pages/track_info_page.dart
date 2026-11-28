import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../models/models.dart';
import '../../services/library_service.dart';
import '../../services/lyrics_service.dart';
import '../../services/settings_service.dart';
import '../nav.dart';
import '../widgets/cover_art.dart';
import '../widgets/song_tile.dart' show formatDuration;
import 'page_header.dart';

/// 音轨信息页：布局、字段、格式化与原项目 `Still` (`track-info`) 一一对齐。
class TrackInfoPage extends StatefulWidget {
  const TrackInfoPage({super.key, required this.song});
  final Song song;

  @override
  State<TrackInfoPage> createState() => _TrackInfoPageState();
}

class _TrackInfoPageState extends State<TrackInfoPage> {
  List<LyricSource> _sources = const [];
  bool _loading = true;
  bool _refreshing = false;
  String? _probeError;
  Object? _activeCoverHeroTag;

  Future<void> _openAlbumWithCover(String albumKey) async {
    final tag = albumCoverHeroTag(albumKey);
    setState(() => _activeCoverHeroTag = tag);
    try {
      await AppNav.openAlbumWithCoverHero(albumKey, tag);
    } finally {
      if (mounted) setState(() => _activeCoverHeroTag = null);
    }
  }

  Future<void> _openArtistWithCover(String name) async {
    final tag = artistCoverHeroTag(name);
    setState(() => _activeCoverHeroTag = tag);
    try {
      await AppNav.openArtistWithCoverHero(name, tag);
    } finally {
      if (mounted) setState(() => _activeCoverHeroTag = null);
    }
  }

  @override
  void initState() {
    super.initState();
    _initLoad();
  }

  Future<void> _initLoad() async {
    final library = context.read<LibraryService>();
    final cur = library.songByPath(widget.song.path) ?? widget.song;
    // 音轨页是低频操作：每次打开都从文件重探一次，避免旧缓存的“—”一直留着。
    // 探测在 isolate 中做，单个文件通常 <10ms。
    if (File(cur.path).existsSync()) {
      try {
        await library.refreshSongFromFile(cur.path);
      } catch (e) {
        if (mounted) {
          setState(() => _probeError = '音频参数读取失败：$e');
        }
      }
    } else {
      _probeError = '文件不存在，显示的是上次缓存的数据';
    }
    await _loadLyrics();
  }

  Future<void> _refreshFromFile() async {
    if (_refreshing) return;
    setState(() {
      _refreshing = true;
      _probeError = null;
    });
    try {
      final library = context.read<LibraryService>();
      final lyricsService = context.read<LyricsService>();
      lyricsService.invalidate(widget.song.path);
      await library.refreshSongFromFile(widget.song.path);
      await _loadLyrics();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已从文件重新读取元数据')));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _probeError = '重新读取失败：$e');
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('重新读取失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _loadLyrics() async {
    final library = context.read<LibraryService>();
    final song = library.songByPath(widget.song.path) ?? widget.song;
    final service = context.read<LyricsService>();
    final sources = await service.load(song);
    if (!mounted) return;
    setState(() {
      _sources = sources;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.select<LibraryService, Song>(
      (library) => library.songByPath(widget.song.path) ?? widget.song,
    );
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final settings = context.watch<SettingsService>();
    final player = context.watch<PlayerService>();
    final engineInfo = player.current?.path == s.path
        ? player.engineAudioInfo
        : null;
    final effCodec = s.codec.isNotEmpty ? s.codec : (engineInfo?.codec ?? '');
    final effSampleRate = s.sampleRate > 0
        ? s.sampleRate
        : (engineInfo?.sampleRate ?? 0);
    final effChannels = s.channels > 0
        ? s.channels
        : (engineInfo?.channels ?? 0);
    final effBits = s.bitsPerSample > 0
        ? s.bitsPerSample
        : (engineInfo?.bitsPerSample ?? 0);
    final selectedId = settings.lyricSourceOf(s.path);
    final selected =
        _sources.where((e) => e.id == selectedId).firstOrNull ??
        (_sources.isEmpty ? null : _sources.first);
    final windowWidth = MediaQuery.sizeOf(context).width;
    final narrowHeader = windowWidth < 760;
    final wide = windowWidth >= 1200;
    final innerCols = windowWidth >= 768 ? 2 : 1;
    final lyricCols = windowWidth >= 768 ? 4 : 1;

    return Column(
      children: [
        PageHeader(
          title: '音轨信息',

          padding: const EdgeInsets.fromLTRB(28, 20, 28, 4),
          titleStyle: theme.textTheme.displaySmall?.copyWith(
            fontSize: narrowHeader ? 30 : 42,
            fontWeight: FontWeight.w900,
            height: 1.05,
          ),
          subtitle: Text(
            '查看音乐库记录、文件属性与音频编码信息',
            style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
          ),
          actions: [
            if (s.path.isNotEmpty)
              OutlinedButton.icon(
                icon: _refreshing
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: scheme.primary,
                        ),
                      )
                    : const Icon(Icons.refresh_rounded, size: 17),
                label: narrowHeader
                    ? const SizedBox.shrink()
                    : const Text('从文件重新读取'),
                onPressed: _refreshing ? null : _refreshFromFile,
                style: OutlinedButton.styleFrom(
                  foregroundColor: scheme.primary,
                  backgroundColor: scheme.surfaceContainer.withOpacity(0.65),
                  side: BorderSide(color: scheme.outlineVariant),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
          ],
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final contentWidth = (constraints.maxWidth - 56)
                  .clamp(0.0, double.infinity)
                  .toDouble();
              const gap = 16.0;
              final halfWidth = (contentWidth - gap) / 2;
              final extension = s.extension.isEmpty
                  ? (s.container.isEmpty ? 'AUDIO' : s.container)
                  : s.extension;

              return ListView(
                padding: const EdgeInsets.fromLTRB(28, 0, 28, 112),
                children: [
                  if (_probeError != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.errorContainer.withOpacity(0.45),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: scheme.error.withOpacity(0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 18,
                            color: scheme.error,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _probeError!,
                              style: TextStyle(
                                fontSize: 13,
                                color: scheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  // ---- 顶部概览卡片（96x96 封面 + 标题/艺术家/专辑 + 时长/扩展名）----
                  Container(
                    margin: const EdgeInsets.only(bottom: 20),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainer.withOpacity(0.70),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        CoverArt(
                          path: s.coverPath,
                          size: 96,
                          radius: 12,
                          elevation: 6,
                          heroTag:
                              _activeCoverHeroTag ?? trackCoverHeroTag(s.path),
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w900,
                                  height: 1.15,
                                ),
                              ),
                              const SizedBox(height: 8),
                              _ArtistLinks(
                                artists: s.artists,
                                fontSize: 16,
                                color: scheme.onSurfaceVariant,
                                hoverColor: scheme.primary,
                                onTapArtist: _openArtistWithCover,
                              ),
                              const SizedBox(height: 4),
                              _HoverLinkText(
                                text: s.album.isEmpty
                                    ? 'Unknown Album'
                                    : s.album,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: scheme.onSurfaceVariant,
                                ),
                                hoverColor: scheme.primary,
                                onTap: () => _openAlbumWithCover(s.albumKey),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 20),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              formatDuration(s.duration),
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w900,
                                height: 1.1,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              extension,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // ---- 四大信息分区（音乐库 / 音频 / 文件 / 歌词）----
                  Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      SizedBox(
                        width: wide ? halfWidth : contentWidth,
                        child: _Section(
                          width: wide ? halfWidth : contentWidth,
                          title: '音乐库',
                          columns: innerCols,
                          items: [
                            _Item.text('标题', s.title),
                            _Item.widget(
                              '艺术家',
                              _ArtistLinks(
                                artists: s.artists,
                                fontSize: 16,
                                color: scheme.onSurface,
                                hoverColor: scheme.primary,
                                onTapArtist: _openArtistWithCover,
                              ),
                            ),
                            _Item.text('专辑', s.album),
                            _Item.text(
                              '年份',
                              (s.year ?? 0) <= 0 ? '-' : '${s.year}',
                            ),
                            _Item.text(
                              '音轨号',
                              s.trackNumber <= 0 ? '-' : '${s.trackNumber}',
                            ),
                            _Item.text('时长', _formatDurationDetail(s.duration)),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: wide ? halfWidth : contentWidth,
                        child: _Section(
                          width: wide ? halfWidth : contentWidth,
                          title: '音频',
                          columns: innerCols,
                          items: [
                            _Item.text(
                              '容器',
                              s.container.isNotEmpty
                                  ? s.container
                                  : (s.extension.isNotEmpty
                                        ? s.extension
                                        : '-'),
                            ),
                            _Item.text('编码', effCodec.isEmpty ? '-' : effCodec),
                            _Item.text('码率', _formatBitrate(s.bitrate)),
                            _Item.text('采样率', _formatSampleRate(effSampleRate)),
                            _Item.text(
                              '位深',
                              effBits > 0
                                  ? '$effBits bit'
                                  : (s.bitDepthApplicable ? '-' : '不适用（有损编码）'),
                            ),
                            _Item.text('声道', _formatChannels(effChannels)),
                            _Item.text(
                              '无损',
                              s.lossless == null
                                  ? '-'
                                  : (s.lossless! ? '是' : '否'),
                            ),
                            _Item.text(
                              '标签类型',
                              s.tagTypes.isEmpty ? '-' : s.tagTypes.join(' / '),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: contentWidth,
                        child: _Section(
                          width: contentWidth,
                          title: '文件',
                          columns: innerCols,
                          items: [
                            _Item.text('路径', s.path, mono: true, wide: true),
                            _Item.text('文件夹', s.dirPath, mono: true),
                            _Item.text('大小', _formatBytes(s.fileSize)),
                            _Item.text('修改时间', _formatDateTime(s.dateModified)),
                            _Item.text(
                              '创建时间',
                              s.createdAt == null
                                  ? '-'
                                  : _formatDateTime(s.createdAt!),
                            ),
                            _Item.raw(
                              Align(
                                alignment: Alignment.bottomLeft,
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: OutlinedButton(
                                    onPressed: () {
                                      Clipboard.setData(
                                        ClipboardData(text: s.path),
                                      );
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        const SnackBar(
                                          content: Text('已复制文件地址'),
                                        ),
                                      );
                                    },
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: scheme.onSurface,
                                      side: BorderSide(
                                        color: scheme.outlineVariant,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      minimumSize: const Size(0, 38),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    child: const Text('复制文件地址'),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: contentWidth,
                        child: _Section(
                          width: contentWidth,
                          title: '歌词',
                          columns: lyricCols,
                          items: [
                            _Item.text(
                              '歌词源数量',
                              _loading || _sources.isEmpty
                                  ? '-'
                                  : '${_sources.length}',
                            ),
                            _Item.text(
                              '当前歌词源',
                              selected == null ? '-' : _sourceLabel(selected),
                            ),
                            _Item.text(
                              '类型',
                              selected == null
                                  ? '-'
                                  : (selected.kind == 'embedded'
                                        ? '内嵌歌词'
                                        : '本地歌词'),
                            ),
                            _Item.text(
                              '行数',
                              selected == null || selected.lines.isEmpty
                                  ? '-'
                                  : '${selected.lines.length}',
                            ),
                            _Item.text(
                              '含翻译',
                              selected != null && selected.hasTranslation
                                  ? '是'
                                  : '否',
                            ),
                            _Item.text(
                              '含逐字',
                              selected != null && selected.hasWords ? '是' : '否',
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  static String _commas(int value) {
    final raw = value.toString();
    final buf = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      if (i > 0 && (raw.length - i) % 3 == 0) buf.write(',');
      buf.write(raw[i]);
    }
    return buf.toString();
  }

  static String _sourceLabel(LyricSource s) {
    if (s.kind == 'embedded') return '内嵌歌词';
    final label = s.label.trim();
    if (label.toLowerCase().contains('lrc')) return '本地 LRC';
    return label.isEmpty ? '本地歌词' : label;
  }

  static String _formatDurationDetail(Duration d) {
    final ms = d.inMilliseconds;
    if (ms <= 0) return '-';
    final totalSeconds = ms ~/ 1000;
    final mm = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final ss = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$mm:$ss (${_commas(ms)} ms)';
  }

  static String _formatBitrate(int bps) {
    if (bps <= 0) return '-';
    // 统一按 bps 存储；不再把 <5000 的值误当 kbps（旧兼容分支会二次缩放）。
    final kbps = (bps / 1000).round();
    if (kbps <= 0) return '-';
    return '${_commas(kbps)} kbps';
  }

  static String _formatSampleRate(int hz) {
    if (hz <= 0) return '-';
    final khz = hz / 1000;
    final digits = hz % 1000 == 0 ? 0 : 1;
    return '${khz.toStringAsFixed(digits)} kHz';
  }

  static String _formatChannels(int c) => switch (c) {
    <= 0 => '-',
    1 => '单声道',
    2 => '立体声',
    _ => '$c 声道',
  };

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '-';
    final mb = bytes / 1000000;
    final mib = bytes / 1048576;
    return '${mb.toStringAsFixed(2)} MB (${_commas(bytes)} B; ${mib.toStringAsFixed(2)} MiB)';
  }

  static String _formatDateTime(DateTime t) {
    if (t.millisecondsSinceEpoch <= 0) return '-';
    return '${t.year}/${t.month.toString().padLeft(2, '0')}/${t.day.toString().padLeft(2, '0')} '
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }
}

/// 艺术家内联链接（以 `/` 分隔，对齐原项目 `renderArtistLinks`）
class _ArtistLinks extends StatelessWidget {
  const _ArtistLinks({
    required this.artists,
    required this.fontSize,
    required this.color,
    required this.hoverColor,
    required this.onTapArtist,
  });

  final List<String> artists;
  final double fontSize;
  final Color color;
  final Color hoverColor;
  final ValueChanged<String> onTapArtist;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (artists.isEmpty) {
      return Text(
        '-',
        style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600),
      );
    }
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      runSpacing: 2,
      children: [
        for (var i = 0; i < artists.length; i++) ...[
          _HoverLinkText(
            text: artists[i],
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              color: color,
            ),
            hoverColor: hoverColor,
            onTap: () => onTapArtist(artists[i]),
          ),
          if (i < artists.length - 1)
            Text(
              '/',
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
        ],
      ],
    );
  }
}

class _HoverLinkText extends StatefulWidget {
  const _HoverLinkText({
    required this.text,
    required this.style,
    required this.hoverColor,
    required this.onTap,
  });

  final String text;
  final TextStyle style;
  final Color hoverColor;
  final VoidCallback onTap;

  @override
  State<_HoverLinkText> createState() => _HoverLinkTextState();
}

class _HoverLinkTextState extends State<_HoverLinkText> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _hover
              ? widget.style.copyWith(color: widget.hoverColor)
              : widget.style,
        ),
      ),
    );
  }
}

class _Item {
  const _Item._({
    this.label,
    this.value,
    this.customValue,
    this.rawCell,
    this.mono = false,
    this.wide = false,
  });

  factory _Item.text(
    String label,
    String value, {
    bool mono = false,
    bool wide = false,
  }) => _Item._(label: label, value: value, mono: mono, wide: wide);

  factory _Item.widget(String label, Widget child, {bool wide = false}) =>
      _Item._(label: label, customValue: child, wide: wide);

  factory _Item.raw(Widget child, {bool wide = false}) =>
      _Item._(rawCell: child, wide: wide);

  final String? label;
  final String? value;
  final Widget? customValue;
  final Widget? rawCell;
  final bool mono;
  final bool wide;
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.items,
    required this.width,
    this.columns = 2,
  });

  final String title;
  final List<_Item> items;
  final double width;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const spacing = 16.0;
    // 卡片左右各 16px 内边距，列宽必须按“内容区”算；按外宽算会让
    // 两列总宽多出 32px，第二列被挤到下一行。
    final innerWidth = (width - 32).clamp(0.0, double.infinity);
    final cellWidth = (innerWidth - spacing * (columns - 1)) / columns;

    // 按 CSS Grid 的思路预先分行：wide 项独占一行，其余按 columns 分组，
    // 行内用 IntrinsicHeight 保证同一行标签/值等高、顶部对齐。
    final rows = <List<_Item>>[];
    var row = <_Item>[];
    for (final item in items) {
      if (item.wide) {
        if (row.isNotEmpty) {
          rows.add(row);
          row = [];
        }
        rows.add([item]);
      } else {
        row.add(item);
        if (row.length == columns) {
          rows.add(row);
          row = [];
        }
      }
    }
    if (row.isNotEmpty) rows.add(row);

    Widget cell(_Item item) {
      final w = item.wide ? innerWidth : cellWidth;
      return SizedBox(
        width: w,
        child:
            item.rawCell ??
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.start,
              children: [
                Text(
                  item.label ?? '',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                if (item.customValue != null)
                  item.customValue!
                else
                  SelectableText(
                    (item.value == null || item.value!.isEmpty)
                        ? '-'
                        : item.value!,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      fontFamily: item.mono ? 'monospace' : null,
                    ),
                  ),
              ],
            ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer.withOpacity(0.65),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          for (var r = 0; r < rows.length; r++) ...[
            if (r > 0) const SizedBox(height: spacing),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var c = 0; c < rows[r].length; c++) ...[
                    if (c > 0) const SizedBox(width: spacing),
                    cell(rows[r][c]),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
