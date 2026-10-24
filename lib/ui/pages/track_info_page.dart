import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../services/lyrics_service.dart';
import '../../services/library_service.dart';
import '../../services/settings_service.dart';
import '../nav.dart';
import '../widgets/cover_art.dart';
import '../widgets/song_tile.dart' show formatDuration;
import 'page_header.dart';

/// 歌曲信息页：对齐原项目 track-info 视图的全部字段
class TrackInfoPage extends StatefulWidget {
  const TrackInfoPage({super.key, required this.song});
  final Song song;

  @override
  State<TrackInfoPage> createState() => _TrackInfoPageState();
}

class _TrackInfoPageState extends State<TrackInfoPage> {
  List<LyricSource> _sources = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _refreshFromFile() async {
    setState(() => _loading = true);
    try {
      await context.read<LibraryService>().refreshSongFromFile(widget.song.path);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已从文件重新读取元数据')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('重新读取失败：$e')),
      );
    }
  }

  Future<void> _load() async {
    final service = context.read<LyricsService>();
    final sources = await service.load(widget.song);
    if (!mounted) return;
    setState(() {
      _sources = sources;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.select<LibraryService, Song>((library) =>
        library.songs.firstWhere((track) => track.path == widget.song.path,
            orElse: () => widget.song));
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
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final contentWidth =
                  (constraints.maxWidth - 64).clamp(0.0, double.infinity).toDouble();
              final wide = contentWidth >= 920;
              final gap = 16.0;
              final halfWidth = (contentWidth - gap) / 2;
              final extension = s.extension.isEmpty
                  ? (s.container.isEmpty ? 'AUDIO' : s.container)
                  : s.extension.replaceFirst('.', '').toUpperCase();
              return ListView(
                padding: const EdgeInsets.fromLTRB(32, 8, 32, 32),
                children: [
                  Container(
                    margin: const EdgeInsets.only(bottom: 18),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh.withOpacity(.72),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      children: [
                        CoverArt(path: s.coverPath, size: 76, radius: 10, elevation: 4),
                        const SizedBox(width: 18),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  for (final artist in s.artists)
                                    ActionChip(
                                      avatar: const Icon(Icons.person_outline_rounded, size: 16),
                                      label: Text(artist),
                                      onPressed: () => AppNav.openArtist(artist),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              TextButton.icon(
                                icon: const Icon(Icons.album_outlined, size: 16),
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, 28),
                                  alignment: Alignment.centerLeft,
                                ),
                                onPressed: () => AppNav.openAlbum(s.albumKey),
                                label: Text(
                                  s.album.isEmpty ? '未知专辑' : s.album,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 18),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              formatDuration(s.duration),
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              extension,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      SizedBox(
                        width: wide ? halfWidth : contentWidth,
                        child: _Section(title: '音乐库', columns: 2, items: [
                          _Item('标题', s.title),
                          _Item('艺术家', s.artist),
                          _Item('专辑', s.album),
                          _Item('年份', s.year?.toString() ?? '—'),
                          _Item('音轨号', s.trackNumber == 0 ? '—' : '${s.trackNumber}'),
                          _Item('碟片号', s.discNumber == 0 ? '—' : '${s.discNumber}'),
                          _Item('时长', formatDuration(s.duration)),
                          _Item('流派', s.genre.isEmpty ? '—' : s.genre),
                          _Item('加入音乐库', _time(s.dateAdded)),
                        ]),
                      ),
                      SizedBox(
                        width: wide ? halfWidth : contentWidth,
                        child: _Section(title: '音频', columns: 2, items: [
                          _Item('容器', s.container.isEmpty ? s.extension : s.container),
                          _Item('编码', s.codec.isEmpty ? '—' : s.codec),
                          _Item('码率', s.bitrate == 0 ? '—' : '${(s.bitrate / 1000).round()} kbps'),
                          _Item('采样率', s.sampleRate == 0 ? '—' : '${(s.sampleRate / 1000).toStringAsFixed(1)} kHz'),
                          _Item('位深', s.bitsPerSample == 0 ? '—' : '${s.bitsPerSample} bit'),
                          _Item('声道', _channels(s.channels)),
                          _Item('无损', s.lossless == null ? '—' : (s.lossless! ? '是' : '否')),
                          _Item('标签类型', s.tagTypes.isEmpty ? '—' : s.tagTypes.join(' / ')),
                        ]),
                      ),
                      SizedBox(
                        width: contentWidth,
                        child: _Section(title: '文件', columns: 2, items: [
                          _Item('路径', s.path, mono: true, wide: true),
                          _Item('文件夹', s.dirPath, mono: true),
                          _Item('文件名', s.fileName, mono: true),
                          _Item('大小', _size(s.fileSize)),
                          _Item('修改时间', _time(s.dateModified)),
                          _Item('创建时间', s.createdAt == null ? '—' : _time(s.createdAt!)),
                        ]),
                      ),
                      SizedBox(
                        width: contentWidth,
                        child: _Section(title: '歌词', columns: 3, items: [
                          _Item('歌词源数量', _loading ? '读取中…' : '${_sources.length}'),
                          _Item('当前歌词源', selected?.label ?? '无'),
                          _Item('类型', selected == null ? '—' : (selected.kind == 'embedded' ? '内嵌歌词' : '本地文件')),
                          _Item('行数', selected == null ? '—' : '${selected.lines.length}'),
                          _Item('含翻译', selected == null ? '—' : (selected.hasTranslation ? '是' : '否')),
                          _Item('含逐字', selected == null ? '—' : (selected.hasWords ? '是' : '否')),
                        ]),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('从文件重新读取'),
                        onPressed: _loading ? null : _refreshFromFile,
                      ),
                      OutlinedButton.icon(
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('复制全部信息'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _dump(s)));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已复制')),
                        );
                      },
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

  String _channels(int c) => switch (c) {
        0 => '—',
        1 => '单声道 (1)',
        2 => '立体声 (2)',
        _ => '$c 声道',
      };

  String _size(int bytes) {
    if (bytes <= 0) return '—';
    const units = ['B', 'KB', 'MB', 'GB'];
    var v = bytes.toDouble();
    var i = 0;
    while (v >= 1024 && i < units.length - 1) {
      v /= 1024;
      i++;
    }
    return '${v.toStringAsFixed(i == 0 ? 0 : 2)} ${units[i]}';
  }

  String _time(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  String _dump(Song s) => [
        '标题: ${s.title}',
        '艺术家: ${s.artist}',
        '专辑: ${s.album}',
        '年份: ${s.year ?? ''}',
        '时长: ${formatDuration(s.duration)}',
        '格式: ${s.container.isEmpty ? s.extension : s.container} / ${s.codec}',
        '码率: ${(s.bitrate / 1000).round()} kbps',
        '采样率: ${s.sampleRate} Hz  位深: ${s.bitsPerSample} bit  声道: ${s.channels}',
        '路径: ${s.path}',
      ].join('\n');
}

class _Item {
  const _Item(this.label, this.value, {this.mono = false, this.wide = false});
  final String label;
  final String value;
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
        final spacing = 14.0;
        final cellWidth = (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow.withOpacity(.75),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              Wrap(
                spacing: spacing,
                runSpacing: 16,
                children: [
                  for (final item in items)
                    SizedBox(
                      width: item.wide ? constraints.maxWidth : cellWidth,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.label,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 3),
                          SelectableText(
                            item.value.isEmpty ? '—' : item.value,
                            maxLines: 3,
                            style: theme.textTheme.bodyMedium?.copyWith(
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
