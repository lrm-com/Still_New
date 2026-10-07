import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../services/lyrics_service.dart';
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
    final s = widget.song;
    final theme = Theme.of(context);
    final settings = context.watch<SettingsService>();
    final selectedId = settings.lyricSourceOf(s.path);
    final selected = _sources.where((e) => e.id == selectedId).firstOrNull ??
        (_sources.isEmpty ? null : _sources.first);

    return Column(
      children: [
        PageHeader(title: '歌曲信息', showBack: true, playTargets: [s]),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(32, 0, 32, 32),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CoverArt(path: s.coverPath, size: 148, radius: 16, elevation: 4),
                  const SizedBox(width: 22),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 6),
                        SelectableText(s.title,
                            style: theme.textTheme.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final a in s.artists)
                              ActionChip(
                                label: Text(a),
                                onPressed: () => AppNav.openArtist(a),
                              ),
                            ActionChip(
                              avatar: const Icon(Icons.album_rounded, size: 16),
                              label: Text(s.album),
                              onPressed: () => AppNav.openAlbum(s.albumKey),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 26),
              _Section(title: '基本信息', items: [
                _Item('标题', s.title),
                _Item('艺术家', s.artist),
                _Item('专辑', s.album),
                _Item('专辑艺术家', s.albumArtist.isEmpty ? '—' : s.albumArtist),
                _Item('年份', s.year?.toString() ?? '—'),
                _Item('音轨号', s.trackNumber == 0 ? '—' : '${s.trackNumber}'),
                _Item('碟片号', s.discNumber == 0 ? '—' : '${s.discNumber}'),
                _Item('时长', formatDuration(s.duration)),
                _Item('流派', s.genre.isEmpty ? '—' : s.genre),
              ]),
              _Section(title: '音频规格', items: [
                _Item('容器格式', s.container.isEmpty ? s.extension : s.container),
                _Item('编码', s.codec.isEmpty ? '—' : s.codec),
                _Item('码率', s.bitrate == 0 ? '—' : '${(s.bitrate / 1000).round()} kbps'),
                _Item('采样率',
                    s.sampleRate == 0 ? '—' : '${(s.sampleRate / 1000).toStringAsFixed(1)} kHz'),
                _Item('位深', s.bitsPerSample == 0 ? '—' : '${s.bitsPerSample} bit'),
                _Item('声道', _channels(s.channels)),
                _Item('无损', s.lossless == null ? '—' : (s.lossless! ? '是' : '否')),
                _Item('标签类型', s.tagTypes.isEmpty ? '—' : s.tagTypes.join(' / ')),
              ]),
              _Section(title: '文件', items: [
                _Item('路径', s.path, mono: true, wide: true),
                _Item('文件夹', s.dirPath, mono: true, wide: true),
                _Item('文件名', s.fileName, mono: true),
                _Item('大小', _size(s.fileSize)),
                _Item('修改时间', _time(s.dateModified)),
                _Item('创建时间', s.createdAt == null ? '—' : _time(s.createdAt!)),
                _Item('加入音乐库', _time(s.dateAdded)),
              ]),
              _Section(title: '歌词', items: [
                _Item('歌词源数量', _loading ? '读取中…' : '${_sources.length}'),
                _Item('当前歌词源', selected?.label ?? '无'),
                _Item('类型', selected == null ? '—' : (selected.kind == 'embedded' ? '内嵌' : '本地文件')),
                _Item('行数', selected == null ? '—' : '${selected.lines.length}'),
                _Item('含翻译', selected == null ? '—' : (selected.hasTranslation ? '是' : '否')),
                _Item('含逐字', selected == null ? '—' : (selected.hasWords ? '是' : '否')),
              ]),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('复制全部信息'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _dump(s)));
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('已复制')));
                  },
                ),
              ),
            ],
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
  const _Section({required this.title, required this.items});
  final String title;
  final List<_Item> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: theme.colorScheme.primary)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 12,
            children: [
              for (final item in items)
                SizedBox(
                  width: item.wide ? 760 : 236,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest
                          .withOpacity(0.5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.label,
                            style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant)),
                        const SizedBox(height: 4),
                        SelectableText(
                          item.value,
                          maxLines: 2,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontFamily: item.mono ? 'monospace' : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
