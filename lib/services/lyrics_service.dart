import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/models.dart';

/// 歌词服务 —— 与原项目一致地提供「多歌词源」：
///
/// * 本地：`<同名>.lrc`、`<同名>.tlrc`、`<同名>.txt`、目录下 `lyrics.lrc`
///   以及 `<同名>.zh/.trans/.translation/.cn.lrc`（作为翻译合并进主歌词）
/// * 内嵌：ID3 USLT / MP4 ©lyr / Vorbis LYRICS
///
/// 解析支持：
/// * 一行多时间戳
/// * 同一时间戳两行 → 第二行视为翻译
/// * 行内翻译标记（`原文 (翻译: xxx)` / `原文 翻译：xxx`）
/// * 增强 LRC 逐字时间 `[00:10.00]<00:10.00>你<00:10.40>好`
class LyricsService {
  final Map<String, List<LyricSource>> _cache = {};

  void invalidate(String path) => _cache.remove(path);
  void clear() => _cache.clear();

  Future<List<LyricSource>> load(Song song) async {
    final cached = _cache[song.path];
    if (cached != null) return cached;
    final sources = await _load(song);
    _cache[song.path] = sources;
    return sources;
  }

  Future<List<LyricSource>> _load(Song song) async {
    final out = <LyricSource>[];
    try {
      final dir = p.dirname(song.path);
      final base = p.basenameWithoutExtension(song.path);

      // 1. 本地歌词文件
      final candidates = <String, String>{
        '$base.lrc': 'LRC',
        '$base.tlrc': 'TLRC',
        '$base.txt': 'TXT',
        'lyrics.lrc': 'lyrics.lrc',
      };

      // 翻译候选
      Map<Duration, String>? translations;
      for (final suffix in const ['.zh', '.trans', '.translation', '.cn', '.zh-Hans']) {
        final tf = File(p.join(dir, '$base$suffix.lrc'));
        if (await tf.exists()) {
          final parsed = parseLrc(await _readText(tf));
          translations = {for (final l in parsed) l.time: l.text};
          break;
        }
      }

      for (final entry in candidates.entries) {
        final f = File(p.join(dir, entry.key));
        if (!await f.exists()) continue;
        final lines = parseLrc(await _readText(f));
        if (lines.isEmpty) continue;
        if (translations != null) mergeTranslation(lines, translations);
        out.add(LyricSource(
          id: 'local:${entry.key}',
          label: entry.value,
          lines: lines,
          kind: 'local',
          synced: lines.any((l) => l.time > Duration.zero),
        ));
      }

      // 2. 内嵌歌词
      final embedded = song.embeddedLyrics;
      if (embedded != null && embedded.trim().isNotEmpty) {
        final lines = parseLrc(embedded);
        if (lines.isNotEmpty) {
          if (translations != null) mergeTranslation(lines, translations);
          out.add(LyricSource(
            id: 'embedded',
            label: '内嵌歌词',
            lines: lines,
            kind: 'embedded',
            synced: lines.any((l) => l.time > Duration.zero),
          ));
        }
      }
    } catch (e) {
      debugPrint('[Lyrics] $e');
    }
    return out;
  }

  Future<String> _readText(File f) async {
    final bytes = await f.readAsBytes();
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return latin1.decode(bytes); // GBK 老文件兜底，至少不崩
    }
  }

  // ---------------------------------------------------------------- 解析
  static final RegExp _timeTag = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
  static final RegExp _wordTag = RegExp(r'<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>');
  static final RegExp _metaTag = RegExp(r'^\[[a-zA-Z#]+:');
  /// 标准 LRC 的 `[offset:±ms]`（正数 = 歌词提前，与播放器惯例一致）
  static final RegExp _offsetTag =
      RegExp(r'^\[offset:\s*([+-]?\d{1,6})\s*\]$', caseSensitive: false);

  static final RegExp _translationLabel = RegExp(
      r'^(?:翻译|譯文|译文|中文|中译|中譯|简体中文|繁體中文|translation|translated|trans)\s*[:：]?\s*',
      caseSensitive: false);
  static final RegExp _trailingTranslation = RegExp(
      r'^(.*?)\s*[\(（]\s*((?:翻译|譯文|译文|中文|translation|trans)\s*[:：]?\s*.+?)\s*[\)）]\s*$',
      caseSensitive: false);
  static final RegExp _inlineTranslation = RegExp(
      r'^(.*?)\s+(?:翻译|譯文|译文|translation|trans)\s*[:：]\s*(.+)$',
      caseSensitive: false);

  static Duration _parseStamp(RegExpMatch m) {
    final min = int.parse(m.group(1)!);
    final sec = int.parse(m.group(2)!);
    final frac = m.group(3);
    var ms = 0;
    if (frac != null) {
      ms = frac.length == 1
          ? int.parse(frac) * 100
          : frac.length == 2
              ? int.parse(frac) * 10
              : int.parse(frac);
    }
    return Duration(milliseconds: min * 60000 + sec * 1000 + ms);
  }

  static List<LyricLine> parseLrc(String text) {
    final buckets = <int, List<String>>{};
    final plain = <String>[];
    var hasTimeTag = false;
    var offsetMs = 0;

    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) continue;
      final off = _offsetTag.firstMatch(line.trim());
      if (off != null) {
        offsetMs = int.parse(off.group(1)!);
        continue;
      }
      final stamps = _timeTag.allMatches(line).toList();
      if (stamps.isEmpty) {
        if (!_metaTag.hasMatch(line.trim())) plain.add(line.trim());
        continue;
      }
      hasTimeTag = true;
      final content = line.substring(stamps.last.end).trim();
      for (final m in stamps) {
        buckets
            .putIfAbsent(_parseStamp(m).inMilliseconds, () => [])
            .add(content);
      }
    }

    if (!hasTimeTag) {
      return [for (final t in plain) LyricLine(time: Duration.zero, text: t)];
    }

    final times = buckets.keys.toList()..sort();
    final lines = <LyricLine>[];
    for (var i = 0; i < times.length; i++) {
      final t = Duration(milliseconds: times[i]);
      final end = i + 1 < times.length
          ? Duration(milliseconds: times[i + 1])
          : null;
      final group = buckets[times[i]]!.where((e) => e.isNotEmpty).toList();

      if (group.isEmpty) {
        lines.add(LyricLine(time: t, text: '', endTime: end));
        continue;
      }

      var mainRaw = group.first;
      // 同一时间戳的其余行都是译文；去掉与主文本相同的、以及彼此重复的，
      // 否则「同戳第二行 + 行内标记 / 外挂文件」会把同一句译文拼两遍。
      String? translation;
      if (group.length > 1) {
        final seen = <String>{mainRaw.trim()};
        final parts = <String>[];
        for (final t in group.sublist(1)) {
          final key = t.trim();
          if (key.isEmpty || !seen.add(key)) continue;
          parts.add(key);
        }
        translation = parts.isEmpty ? null : parts.join(' ');
      }

      // 逐字时间
      final words = _parseWords(mainRaw, t, end);
      if (words.isNotEmpty) {
        mainRaw = mainRaw.replaceAll(_wordTag, '');
      }

      // 行内翻译标记
      if (translation == null) {
        final trailing = _trailingTranslation.firstMatch(mainRaw);
        final inline = _inlineTranslation.firstMatch(mainRaw);
        if (trailing != null) {
          mainRaw = trailing.group(1)!.trim();
          translation =
              trailing.group(2)!.replaceFirst(_translationLabel, '').trim();
        } else if (inline != null) {
          mainRaw = inline.group(1)!.trim();
          translation = inline.group(2)!.trim();
        }
      } else {
        translation = translation.replaceFirst(_translationLabel, '').trim();
      }

      lines.add(LyricLine(
        time: t,
        endTime: end,
        text: mainRaw.trim(),
        translation: translation,
        words: words,
      ));
    }
    return offsetMs == 0 ? lines : _applyOffset(lines, offsetMs);
  }

  /// 把 `[offset:±ms]` 应用到所有行 / 逐字时间；正数表示歌词提前出现
  static List<LyricLine> _applyOffset(List<LyricLine> lines, int offsetMs) {
    Duration shift(Duration d) {
      final ms = d.inMilliseconds - offsetMs;
      return Duration(milliseconds: ms < 0 ? 0 : ms);
    }

    return [
      for (final l in lines)
        LyricLine(
          time: shift(l.time),
          endTime: l.endTime == null ? null : shift(l.endTime!),
          text: l.text,
          translation: l.translation,
          words: [
            for (final w in l.words)
              LyricWord(
                time: shift(w.time),
                endTime: w.endTime == null ? null : shift(w.endTime!),
                text: w.text,
              ),
          ],
        ),
    ];
  }

  static List<LyricWord> _parseWords(String raw, Duration start, Duration? end) {
    final matches = _wordTag.allMatches(raw).toList();
    if (matches.isEmpty) return const [];
    final words = <LyricWord>[];
    for (var i = 0; i < matches.length; i++) {
      final m = matches[i];
      final textStart = m.end;
      final textEnd = i + 1 < matches.length ? matches[i + 1].start : raw.length;
      final text = raw.substring(textStart, textEnd);
      if (text.isEmpty) continue;
      words.add(LyricWord(
        time: _parseStamp(m),
        endTime: i + 1 < matches.length ? _parseStamp(matches[i + 1]) : end,
        text: text,
      ));
    }
    return words;
  }

  /// 把外挂翻译按时间戳（容差 400ms）合并进主歌词
  static void mergeTranslation(
      List<LyricLine> lines, Map<Duration, String> translations) {
    if (translations.isEmpty) return;
    for (final line in lines) {
      String? best;
      var bestDelta = const Duration(milliseconds: 400);
      translations.forEach((time, text) {
        final delta = time - line.time;
        final abs = delta.isNegative ? -delta : delta;
        if (abs <= bestDelta && text.trim().isNotEmpty) {
          bestDelta = abs;
          best = text;
        }
      });
      // 外挂翻译覆盖行内翻译（而不是叠加），且与主文本相同的不要
      if (best != null && best!.trim() != line.text.trim()) {
        line.translation = best;
      }
    }
  }
}
