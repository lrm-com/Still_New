import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../../audio/player_service.dart';
import '../../models/models.dart';

/// Export a polished PNG for the currently highlighted lyric line.
Future<void> showLyricCardDialog(BuildContext context) => showDialog<void>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.45),
      builder: (_) => const _LyricCardDialog(),
    );

class _LyricCardDialog extends StatefulWidget {
  const _LyricCardDialog();

  @override
  State<_LyricCardDialog> createState() => _LyricCardDialogState();
}

class _LyricCardDialogState extends State<_LyricCardDialog> {
  final _captureKey = GlobalKey();
  int _style = 0;
  bool _saving = false;

  static const _gradients = <List<Color>>[
    [Color(0xFF111827), Color(0xFF334155), Color(0xFF0F172A)],
    [Color(0xFF6D2348), Color(0xFFB34C64), Color(0xFF321D43)],
    [Color(0xFF103B3B), Color(0xFF247C78), Color(0xFF162A46)],
  ];

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final renderObject = _captureKey.currentContext?.findRenderObject();
      if (renderObject is! RenderRepaintBoundary) return;
      final image = await renderObject.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) return;
      final bytes = data.buffer.asUint8List();
      final player = context.read<PlayerService>();
      final safeTitle = (player.current?.title ?? 'Still-lyrics')
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '保存歌词卡片',
        fileName: '$safeTitle-lyrics.png',
        type: FileType.custom,
        allowedExtensions: const ['png'],
        bytes: bytes,
      );
      if (!mounted) return;
      if (path != null) {
        // file_picker versions/platforms differ on whether saveFile writes the
        // supplied bytes itself; explicitly write them for desktop parity.
        await File(path).writeAsBytes(bytes, flush: true);
        if (!mounted) return;
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();
        messenger.showSnackBar(
          const SnackBar(content: Text('歌词卡片已保存')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存歌词卡片失败：$error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerService>();
    final song = player.current;
    final lyrics = player.lyrics;
    final index = player.lyricIndex.clamp(0, lyrics.lines.isEmpty ? 0 : lyrics.lines.length - 1).toInt();
    final line = lyrics.lines.isEmpty ? null : lyrics.lines[index];
    final scheme = Theme.of(context).colorScheme;
    final canExport = line != null && line.text.trim().isNotEmpty;

    return Dialog(
      backgroundColor: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text('歌词卡片', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                  const Spacer(),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (!canExport)
                const Expanded(child: Center(child: Text('当前没有可导出的歌词行')))
              else ...[
                Expanded(
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.contain,
                      child: RepaintBoundary(
                        key: _captureKey,
                        child: SizedBox(
                          width: 900,
                          height: 520,
                          child: _CardCanvas(
                            songTitle: song?.title ?? '',
                            artist: song?.artist ?? '',
                            line: line!,
                            coverPath: song?.coverPath,
                            gradient: _gradients[_style],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('夜色')),
                    ButtonSegment(value: 1, label: Text('暖调')),
                    ButtonSegment(value: 2, label: Text('青绿')),
                  ],
                  selected: {_style},
                  onSelectionChanged: (value) => setState(() => _style = value.first),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.download_rounded),
                    label: Text(_saving ? '正在保存…' : '保存 PNG'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CardCanvas extends StatelessWidget {
  const _CardCanvas({
    required this.songTitle,
    required this.artist,
    required this.line,
    required this.coverPath,
    required this.gradient,
  });

  final String songTitle;
  final String artist;
  final LyricLine line;
  final String? coverPath;
  final List<Color> gradient;

  @override
  Widget build(BuildContext context) {
    final hasCover = coverPath != null && File(coverPath!).existsSync();
    return ClipRRect(
      borderRadius: BorderRadius.circular(30),
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: gradient,
              ),
            ),
          ),
          if (hasCover)
            Opacity(
              opacity: 0.22,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                child: Image.file(File(coverPath!), fit: BoxFit.cover),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black.withOpacity(0.12), Colors.black.withOpacity(0.46)],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(76, 62, 76, 54),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.graphic_eq_rounded, color: Colors.white70, size: 24),
                    SizedBox(width: 10),
                    Text('STILL', style: TextStyle(color: Colors.white70, letterSpacing: 3, fontWeight: FontWeight.w700)),
                  ],
                ),
                const Spacer(),
                Text(
                  line.text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 42, height: 1.3, fontWeight: FontWeight.w800),
                ),
                if (line.hasTranslation) ...[
                  const SizedBox(height: 14),
                  Text(
                    line.translation!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 24, height: 1.3),
                  ),
                ],
                const Spacer(),
                Text(songTitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 16)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
