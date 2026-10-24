import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../services/library_service.dart';
import '../../services/lyrics_service.dart';
import '../../services/scanner.dart';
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

  @override
  void initState() {
    super.initState();
    _initLoad();
  }

  Future<void> _initLoad() async {
    final library = context.read<LibraryService>();
    final cur = library.songByPath(widget.song.path) ?? widget.song;
    if (MediaScanner.needsTechnicalBackfill(cur) && File(cur.path).existsSync()) {
      try {
        await library.refreshSongFromFile(cur.path);
      } catch (_) {}
    }
    await _loadLyrics();
  }

  Future<void> _refreshFromFile() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final library = context.read<LibraryService>();
      final lyricsService = context.read<LyricsService>();
      lyricsService.invalidate(widget.song.path);
      await library.refreshSongFromFile(widget.song.path);
      await _loadLyrics();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已从文件重新读取元数据')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('重新读取失败：$e')),
        );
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
    final selectedId = settings.lyricSourceOf(s.path);
    final selected = _sources.where((e) => e.id == selectedId).firstOrNull ??
        (_sources.isEmpty ? null : _sources.first);

    return Column(
      children: [
        PageHeader(
          title: '音轨信息',
          showBack: true,
          subtitle: Text(
            '查看音乐库记录、文件属性与音频编码信息',
            style: TextStyle(color: scheme.onSurfaceVariant),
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
                label: const Text('从文件重新读取'),
                onPressed: _refreshing ? null : _refreshFromFile,
                style: OutlinedButton.styleFrom(
                  foregroundColor: scheme.primary,
                  backgroundColor: scheme.surfaceContainer.withOpacity(0.65),
                  side: BorderSide(color: scheme.outlineVariant),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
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
              final contentWidth =
                  (constraints.maxWidth - 64).clamp(0.0, double.infinity).toDouble();
              final wide = contentWidth >= 920;
              final lyricCols = contentWidth >= 640 ? 4 : 2;
              const gap = 16.0;
              final halfWidth = (contentWidth - gap) / 2;
              final extension = s.extension.isEmpty
                  ? (s.container.isEmpty ? 'AUDIO' : s.container)
                  : s.extension;

              return ListView(
                padding: const EdgeInsets.fromLTRB(32, 8, 32, 32),
                children: [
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
                                fontSize: 15.5,
                                color: scheme.onSurfaceVariant,
                                hoverColor: scheme.primary,
                              ),
                              const SizedBox(height: 4),
                              _HoverLinkText(
                                text: s.album.isEmpty ? 'Unknown Album' : s.album,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                                hoverColor: scheme.primary,
                                onTap: () => AppNav.openAlbum(s.albumKey),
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
                          title: '音乐库',
                          columns: 2,
                          items: [
                            _Item.text('标题', s.title),
                            _Item.widget(
                              '艺术家',
                              _ArtistLinks(
                                artists: s.artists,
                                fontSize: 15,
                                color: scheme.onSurface,
                                hoverColor: scheme.primary,
                              ),
                            ),
                            _Item.text('专辑', s.album),
                            _Item.text('年份', s.year?.toString() ?? '-'),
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
                          title: '音频',
                          columns: 2,
                          items: [
                            _Item.text(
                              '容器',
                              s.container.isNotEmpty
                                  ? s.container
                                  : (s.extension.isNotEmpty ? s.extension : '-'),
                            ),
                            _Item.text('编码', s.codec.isEmpty ? '-' : s.codec),
                            _Item.text('码率', _formatBitrate(s.bitrate)),
                            _Item.text('采样率', _formatSampleRate(s.sampleRate)),
                            _Item.text(
                              '位深',
                              s.bitsPerSample > 0 ? '${s.bitsPerSample} bit' : '-',
                            ),
                            _Item.text('声道', _formatChannels(s.channels)),
                            _Item.text(
                              '无损',
                              s.lossless == null ? '-' : (s.lossless! ? '是' : '否'),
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
                          title: '文件',
                          columns: 2,
                          items: [
                            _Item.text('路径', s.path, mono: true, wide: true),
                            _Item.text('文件夹', s.dirPath, mono: true),
                            _Item.text('大小', _formatBytes(s.fileSize)),
                            _Item.text('修改时间', _formatDateTime(s.dateModified)),
                            _Item.text(
                              '创建时间',
                              s.createdAt == null ? '-' : _formatDateTime(s.createdAt!),
                            ),
                            _Item.raw(
                              Align(
                                alignment: Alignment.bottomLeft,
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: OutlinedButton(
                                    onPressed: () {
                                      Clipboard.setData(ClipboardData(text: s.path));
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('已复制文件地址')),
                                      );
                                    },
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: scheme.onSurface,
                                      side: BorderSide(color: scheme.outlineVariant),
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
                          title: '歌词',
                          columns: lyricCols,
                          items: [
                            _Item.text(
                              '歌词源数量',
                              _loading || _sources.isEmpty ? '-' : '${_sources.length}',
                            ),
                            _Item.text('当前歌词源', selected?.label ?? '-'),
                            _Item.text(
                              '类型',
                              selected == null
                                  ? '-'
                                  : (selected.kind == 'embedded' ? '内嵌歌词' : '本地歌词'),
                            ),
                            _Item.text(
                              '行数',
                              selected == null || selected.lines.isEmpty
                                  ? '-'
                                  : '${selected.lines.length}',
                            ),
                            _Item.text(
                              '含翻译',
                              selected != null && selected.hasTranslation ? '是' : '否',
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

  static String _formatDurationDetail(Duration d) {
    final ms = d.inMilliseconds;
    if (ms <= 0) return '-';
    return '${formatDuration(d)} (${_commas(ms)} ms)';
  }

  static String _formatBitrate(int bps) {
    if (bps <= 0) return '-';
    final kbps = bps < 5000 ? bps : (bps / 1000).round();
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
  });

  final List<String> artists;
  final double fontSize;
  final Color color;
  final Color hoverColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (artists.isEmpty) {
      return Text('-', style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600));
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
            onTap: () => AppNav.openArtist(artists[i]),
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
  }) =>
      _Item._(label: label, value: value, mono: mono, wide: wide);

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
    this.columns = 2,
  });

  final String title;
  final List<_Item> items;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 16.0;
        final cellWidth =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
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
              Wrap(
                spacing: spacing,
                runSpacing: 16,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  for (final item in items)
                    SizedBox(
                      width: item.wide ? constraints.maxWidth : cellWidth,
                      child: item.rawCell ??
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.label ?? '',
                                style: theme.textTheme.labelSmall?.copyWith(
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
                                  maxLines: 3,
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    fontFamily: item.mono ? 'monospace' : null,
                                  ),
                                ),
                            ],
                          ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
