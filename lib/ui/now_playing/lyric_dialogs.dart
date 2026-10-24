import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../models/models.dart';
import '../../services/settings_service.dart';
import '../widgets/slider_marks.dart';
import '../widgets/still_slider.dart';

/// 「复制歌词」对话框 —— 逐行勾选 + 复制内容选项（对齐原项目 lyricsCopyOpen）。
Future<void> showLyricCopyDialog(BuildContext context) => showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.35),
      builder: (_) => const _CopyLyricsDialog(),
    );

/// One-tap copy of the current source's full lyrics. The customizable
/// selection dialog remains available separately for selective/formatted copy.
Future<void> copyFullLyricsQuick(BuildContext context) async {
  final player = context.read<PlayerService>();
  final song = player.current;
  final lines = player.lyrics.lines;
  if (lines.isEmpty) return;

  final output = <String>[];
  if (song != null) {
    output.add('《${song.title}》');
    if (song.artist.trim().isNotEmpty) output.add(song.artist);
    output.add('');
  }
  for (final line in lines) {
    if (line.isBlank) {
      output.add('');
      continue;
    }
    output.add(line.text);
    if (line.hasTranslation) output.add(line.translation!);
    if (line.romaji != null && line.romaji!.trim().isNotEmpty) {
      output.add(line.romaji!);
    }
  }
  await Clipboard.setData(ClipboardData(text: output.join('\n')));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('已复制整首歌词（${lines.length} 行）')),
  );
}

class _CopyLyricsDialog extends StatefulWidget {
  const _CopyLyricsDialog();

  @override
  State<_CopyLyricsDialog> createState() => _CopyLyricsDialogState();
}

class _CopyLyricsDialogState extends State<_CopyLyricsDialog> {
  late final List<LyricLine> _lines;
  late final Set<int> _selected;
  bool _withTranslation = true;
  bool _withRomaji = true;
  bool _withBlankLines = true;
  bool _withTitle = true;
  bool _withArtist = true;

  @override
  void initState() {
    super.initState();
    final player = context.read<PlayerService>();
    _lines = player.lyrics.lines;
    _selected = {for (var i = 0; i < _lines.length; i++) i};
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final allSelected =
        _lines.isNotEmpty && _selected.length == _lines.length;
    return Dialog(
      backgroundColor: scheme.surfaceContainerHigh.withOpacity(0.97),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860, maxHeight: 760),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('复制歌词',
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w900)),
                  const Spacer(),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: _lines.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(40), child: Text('没有歌词'))
                    : Scrollbar(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: _lines.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 6),
                          itemBuilder: (_, i) {
                            final line = _lines[i];
                            final on = _selected.contains(i);
                            return Material(
                              color: on
                                  ? scheme.surfaceContainerHighest
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => setState(() {
                                  if (!_selected.remove(i)) _selected.add(i);
                                }),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                      10, 10, 12, 10),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Checkbox(
                                        value: on,
                                        onChanged: (v) => setState(() {
                                          if (v == true) {
                                            _selected.add(i);
                                          } else {
                                            _selected.remove(i);
                                          }
                                        }),
                                      ),
                                      const SizedBox(width: 2),
                                      Padding(
                                        padding:
                                            const EdgeInsets.only(top: 10),
                                        child: Text('原文',
                                            style: TextStyle(
                                                fontSize: 12,
                                                color:
                                                    scheme.onSurfaceVariant)),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              line.text.isEmpty
                                                  ? '（空行）'
                                                  : line.text,
                                              style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  height: 1.35),
                                            ),
                                            if (line.hasTranslation)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 2),
                                                child: Text(
                                                  line.translation!,
                                                  style: TextStyle(
                                                      fontSize: 12.5,
                                                      color: scheme
                                                          .onSurfaceVariant),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
              ),
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 12),
              Text('要复制的内容',
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 14,
                children: [
                  _check('翻译', _withTranslation,
                      (v) => setState(() => _withTranslation = v)),
                  _check('音译', _withRomaji,
                      (v) => setState(() => _withRomaji = v)),
                  _check('空行', _withBlankLines,
                      (v) => setState(() => _withBlankLines = v)),
                  _check('歌名', _withTitle,
                      (v) => setState(() => _withTitle = v)),
                  _check('歌手', _withArtist,
                      (v) => setState(() => _withArtist = v)),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: () => setState(() {
                      if (allSelected) {
                        _selected.clear();
                      } else {
                        _selected
                          ..clear()
                          ..addAll(
                              List.generate(_lines.length, (i) => i));
                      }
                    }),
                    child: Text(allSelected ? '全不选' : '全选'),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: () => setState(() {
                      final inverted = {
                        for (var i = 0; i < _lines.length; i++)
                          if (!_selected.contains(i)) i
                      };
                      _selected
                        ..clear()
                        ..addAll(inverted);
                    }),
                    child: const Text('反选'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: _selected.isEmpty ? null : _copy,
                    child: Text('复制 (${_selected.length})'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _check(String label, bool value, ValueChanged<bool> onChanged) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Checkbox(value: value, onChanged: (v) => onChanged(v ?? false)),
          GestureDetector(
            onTap: () => onChanged(!value),
            child: Text(label),
          ),
        ],
      );

  void _copy() {
    final player = context.read<PlayerService>();
    final song = player.current;
    final buffer = <String>[];
    if (_withTitle && song != null) buffer.add('《${song.title}》');
    if (_withArtist && song != null) buffer.add(song.artist);
    if (buffer.isNotEmpty) buffer.add('');

    for (var i = 0; i < _lines.length; i++) {
      if (!_selected.contains(i)) continue;
      final line = _lines[i];
      if (line.isBlank) {
        if (_withBlankLines) buffer.add('');
        continue;
      }
      buffer.add(line.text);
      if (_withTranslation && line.hasTranslation) buffer.add(line.translation!);
      // 音译：本地歌词没有单独的罗马音轨道时，与翻译共用同一行来源
      if (_withRomaji && line.romaji != null) buffer.add(line.romaji!);
    }
    Clipboard.setData(ClipboardData(text: buffer.join('\n')));
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制 ${_selected.length} 行歌词')),
    );
  }
}

/// 「歌词偏移」对话框 —— 大号数值 + -5s~+5s 滑杆 + 刻度标签。
Future<void> showLyricOffsetDialog(BuildContext context) => showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.25),
      builder: (_) => const _OffsetDialog(),
    );

class _OffsetDialog extends StatelessWidget {
  const _OffsetDialog();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final settings = context.watch<SettingsService>();
    final seconds = (settings.lyricOffsetMs / 1000).clamp(-5.0, 5.0);
    String fmt(double v) =>
        '${v > 0 ? '+' : ''}${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1)}s';
    return Dialog(
      backgroundColor: scheme.surfaceContainerHigh.withOpacity(0.97),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('歌词偏移',
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w900)),
                  const Spacer(),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Center(
                child: Text(
                  '${seconds >= 0 ? '+' : ''}${seconds.toStringAsFixed(1)}s',
                  style: const TextStyle(
                      fontSize: 34, fontWeight: FontWeight.w900),
                ),
              ),
              const SizedBox(height: 10),
              StillSlider(
                min: -5,
                max: 5,
                divisions: 100,
                value: seconds.toDouble(),
                label: fmt(seconds.toDouble()),
                onChanged: (v) => settings.lyricOffsetMs = (v * 1000).round(),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: SliderPresetMarks(
                  min: -5,
                  max: 5,
                  values: List.generate(11, (i) => (i - 5).toDouble()),
                  active: seconds.toDouble(),
                  format: (v) => v > 0 ? '+${v.toInt()}s' : '${v.toInt()}s',
                  onSelect: (v) => settings.lyricOffsetMs = (v * 1000).round(),
                ),
              ),
              const SizedBox(height: 6),
              Text('正数 = 歌词提前显示',
                  style: TextStyle(
                      fontSize: 12, color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}
