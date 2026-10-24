import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/models.dart';

/// 歌词服务 —— 与原项目一致地提供「多歌词源」，并兼容 SPlayer 常用的逐字格式：
///
/// * 本地：`<同名>.yrc`、`<同名>.qrc`、`<同名>.lrc`、`<同名>.tlrc`、`<同名>.txt`、`lyrics.lrc`
///   以及 `<同名>.zh/.trans/.translation/.cn.lrc`（作为翻译合并进主歌词）
/// * 内嵌：ID3 USLT / MP4 ©lyr / Vorbis LYRICS
///
/// 解析支持：
/// * 一行多时间戳
/// * 同一时间戳两行 → 第二行视为翻译（第三行若存在视为音译）
/// * 行内翻译标记（`原文 (翻译: xxx)` / `原文 翻译：xxx`）
/// * 增强 LRC 逐字时间 `[00:10.00]<00:10.00>你<00:10.40>好`
/// * YRC 逐字时间 `[10000,2500](10000,400,0)你(10400,600,0)好`
/// * QRC 逐字时间 `[10000,2500]你(10000,400)好(10400,600)`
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

      // 1. 本地歌词文件（逐字格式优先排前）
      final candidates = <String, String>{
        '$base.yrc': 'YRC',
        '$base.qrc': 'QRC',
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
          synced: lines.any((l) => l.time > Duration.zero || l.hasWords),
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
            synced: lines.any((l) => l.time > Duration.zero || l.hasWords),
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
  /// YRC / QRC 行头：`[startMs,durationMs]`
  static final RegExp _msLineTag = RegExp(r'^\[(\d+),(\d+)\](.*)$');
  /// YRC 逐字：`(startMs,durationMs,flag)词` 或 `(startMs,durationMs)词`
  static final RegExp _yrcWordTag = RegExp(r'\((\d+),(\d+)(?:,\d+)?\)([^\(]*)');
  /// QRC 逐字：`词(startMs,durationMs)`
  static final RegExp _qrcWordTag = RegExp(r'([^\(\)]+)\((\d+),(\d+)\)');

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
    final yrcLines = <LyricLine>[];
    final plain = <String>[];
    var hasTimeTag = false;
    var offsetMs = 0;

    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trimRight();
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;

      // 跳过 YRC 顶部的 JSON 元信息行（如 `{"t":0,"c":[{"tx":"作词: ..."}]}`）
      if (trimmed.startsWith('{') && trimmed.endsWith('}') && trimmed.contains('"c"')) {
        continue;
      }

      final off = _offsetTag.firstMatch(trimmed);
      if (off != null) {
        offsetMs = int.parse(off.group(1)!);
        continue;
      }

      // YRC / QRC 行：`[startMs,durationMs]...`
      final msMatch = _msLineTag.firstMatch(trimmed);
      if (msMatch != null) {
        hasTimeTag = true;
        final parsed = _parseMsLine(msMatch);
        if (parsed != null) yrcLines.add(parsed);
        continue;
      }

      final stamps = _timeTag.allMatches(line).toList();
      if (stamps.isEmpty) {
        if (!_metaTag.hasMatch(trimmed)) plain.add(trimmed);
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

    // 若包含 YRC/QRC 行，将同文件内的标准时间戳翻译行合并进去
    if (yrcLines.isNotEmpty) {
      yrcLines.sort((a, b) => a.time.compareTo(b.time));
      if (buckets.isNotEmpty) {
        final transMap = <Duration, String>{};
        buckets.forEach((ms, list) {
          final nonEmpty = list.where((e) => e.trim().isNotEmpty).toList();
          if (nonEmpty.isNotEmpty) {
            transMap[Duration(milliseconds: ms)] = nonEmpty.last.trim();
          }
        });
        mergeTranslation(yrcLines, transMap);
      }
      return offsetMs == 0 ? yrcLines : _applyOffset(yrcLines, offsetMs);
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
      String? translation;
      if (group.length > 1) {
        final seen = <String>{mainRaw.trim()};
        final parts = <String>[];
        for (final tStr in group.sublist(1)) {
          final key = tStr.trim();
          if (key.isEmpty || !seen.add(key)) continue;
          parts.add(key);
        }
        translation = parts.isEmpty ? null : parts.join(' ');
      }

      // 增强 LRC 逐字时间 `<mm:ss.xx>`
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

  /// 解析 YRC (`(start,dur,0)词`) 或 QRC (`词(start,dur)`) 单行
  static LyricLine? _parseMsLine(RegExpMatch lineMatch) {
    final lineStartMs = int.tryParse(lineMatch.group(1)!) ?? 0;
    final lineDurMs = int.tryParse(lineMatch.group(2)!) ?? 0;
    final body = lineMatch.group(3) ?? '';
    final lineStart = Duration(milliseconds: lineStartMs);
    final lineEnd = Duration(milliseconds: lineStartMs + lineDurMs);

    final words = <LyricWord>[];
    final buf = StringBuffer();

    if (body.trimLeft().startsWith('(')) {
      // YRC: (startMs,durMs,flag)text
      for (final m in _yrcWordTag.allMatches(body)) {
        final wStart = int.tryParse(m.group(1)!) ?? lineStartMs;
        final wDur = int.tryParse(m.group(2)!) ?? 0;
        final wText = m.group(3) ?? '';
        if (wText.isEmpty) continue;
        buf.write(wText);
        words.add(LyricWord(
          time: Duration(milliseconds: wStart),
          endTime: Duration(milliseconds: wStart + wDur),
          text: wText,
        ));
      }
    } else {
      // QRC: text(startMs,durMs)
      for (final m in _qrcWordTag.allMatches(body)) {
        final wText = m.group(1) ?? '';
        final wStart = int.tryParse(m.group(2)!) ?? lineStartMs;
        final wDur = int.tryParse(m.group(3)!) ?? 0;
        if (wText.isEmpty) continue;
        buf.write(wText);
        words.add(LyricWord(
          time: Duration(milliseconds: wStart),
          endTime: Duration(milliseconds: wStart + wDur),
          text: wText,
        ));
      }
    }

    if (words.isEmpty) {
      final plainText = body.trim();
      if (plainText.isEmpty) return null;
      return LyricLine(time: lineStart, endTime: lineEnd, text: plainText);
    }

    return LyricLine(
      time: lineStart,
      endTime: lineEnd,
      text: buf.toString().trim(),
      words: words,
    );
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
      if (best != null && best!.trim() != line.text.trim()) {
        line.translation = best;
      }
    }
  }
}
