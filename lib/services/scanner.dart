import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:audio_metadata_reader/audio_metadata_reader.dart';

import '../models/models.dart';

const kAudioExtensions = <String>{
  '.mp3', '.flac', '.wav', '.m4a', '.aac', '.ogg', '.opus',
  '.wma', '.ape', '.alac', '.aiff', '.aif', '.dsf', '.dff', '.mp4',
};

/// 扫描进度
class ScanProgress {
  const ScanProgress({required this.done, required this.total, this.current = ''});
  final int done;
  final int total;
  final String current;
  double get value => total == 0 ? 0 : done / total;
}

/// 元数据读取 + 封面抽取。
///
/// - 封面以「专辑键」为单位去重，写入 <cacheDir>/covers/<md5>.jpg
/// - 真正的标签解析放在 Isolate 中执行，避免卡 UI
class MediaScanner {
  MediaScanner({required this.coverCacheDir});

  final Directory coverCacheDir;

  /// Force-read one file, bypassing the library's unchanged-file cache.
  Future<Song?> readFile(String path) async {
    final raw = await Isolate.run(() => _readBatch([path]));
    if (raw.isEmpty) return null;
    return _materialize(raw.first);
  }

  /// 递归列出目录下所有音频文件
  static Future<List<File>> listAudioFiles(String root) async {
    final dir = Directory(root);
    if (!await dir.exists()) return [];
    final out = <File>[];
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final ext = p.extension(e.path).toLowerCase();
      if (kAudioExtensions.contains(ext)) out.add(e);
    }
    return out;
  }

  /// 扫描一批文件夹，返回歌曲列表
  Future<List<Song>> scanFolders(
    List<String> folders, {
    Map<String, Song> previous = const {},
    void Function(ScanProgress)? onProgress,
  }) async {
    if (!await coverCacheDir.exists()) {
      await coverCacheDir.create(recursive: true);
    }

    final files = <File>[];
    for (final f in folders) {
      files.addAll(await listAudioFiles(f));
    }
    // 去重（文件夹可能相互包含）
    final seen = <String>{};
    files.retainWhere((f) => seen.add(p.normalize(f.path)));

    final result = <Song>[];
    const batchSize = 24;
    var done = 0;

    for (var i = 0; i < files.length; i += batchSize) {
      final batch = files.sublist(
          i, (i + batchSize) > files.length ? files.length : i + batchSize);

      // 增量扫描：文件未修改则复用旧记录
      final toRead = <String>[];
      for (final f in batch) {
        final old = previous[p.normalize(f.path)];
        final stat = await f.stat();
        if (old != null &&
            old.dateModified.millisecondsSinceEpoch ==
                stat.modified.millisecondsSinceEpoch) {
          result.add(old);
        } else {
          toRead.add(f.path);
        }
      }

      if (toRead.isNotEmpty) {
        final raws = await Isolate.run(() => _readBatch(toRead));
        for (final raw in raws) {
          result.add(await _materialize(raw));
        }
      }

      done += batch.length;
      onProgress?.call(ScanProgress(
        done: done,
        total: files.length,
        current: p.basename(batch.last.path),
      ));
    }
    return result;
  }

  /// 把 isolate 返回的原始数据落地（写封面文件 + 构造 Song）
  Future<Song> _materialize(_RawTrack raw) async {
    String? coverPath;
    if (raw.picture != null && raw.picture!.isNotEmpty) {
      final key = Song.albumKeyOf(raw.album, raw.albumArtist.isEmpty ? raw.artist : raw.albumArtist);
      final name = md5.convert(key.codeUnits).toString();
      final file = File(p.join(coverCacheDir.path, '$name.img'));
      if (!await file.exists()) {
        await file.writeAsBytes(raw.picture!, flush: false);
      }
      coverPath = file.path;
    } else {
      // 回退：同目录下的 cover.jpg / folder.jpg
      for (final n in const ['cover.jpg', 'cover.png', 'folder.jpg', 'front.jpg']) {
        final f = File(p.join(p.dirname(raw.path), n));
        if (await f.exists()) {
          coverPath = f.path;
          break;
        }
      }
    }

    return Song(
      path: p.normalize(raw.path),
      title: raw.title.isEmpty ? p.basenameWithoutExtension(raw.path) : raw.title,
      artistsRaw: raw.artist,
      album: raw.album.isEmpty ? '未知专辑' : raw.album,
      albumArtist: raw.albumArtist,
      trackNumber: raw.track,
      discNumber: raw.disc <= 0 ? 1 : raw.disc,
      year: raw.year,
      duration: Duration(milliseconds: raw.durationMs),
      sampleRate: raw.sampleRate,
      bitrate: raw.bitrate,
      fileSize: raw.fileSize,
      container: raw.container.isEmpty ? p.extension(raw.path).replaceFirst('.', '').toUpperCase() : raw.container,
      codec: raw.codec.isEmpty ? p.extension(raw.path).replaceFirst('.', '').toUpperCase() : raw.codec,
      bitsPerSample: raw.bitsPerSample,
      channels: raw.channels,
      lossless: raw.lossless,
      tagTypes: raw.tagTypes,
      coverPath: coverPath,
      dateAdded: DateTime.now(),
      dateModified: DateTime.fromMillisecondsSinceEpoch(raw.modifiedMs),
      embeddedLyrics: raw.lyrics,
      genre: raw.genre,
    );
  }
}

/// isolate 内执行：纯计算 + 文件读取
List<_RawTrack> _readBatch(List<String> paths) {
  final out = <_RawTrack>[];
  for (final path in paths) {
    try {
      final file = File(path);
      final stat = file.statSync();
      final meta = readMetadata(file, getImage: true);

      List<int>? pic;
      try {
        final pics = meta.pictures;
        if (pics.isNotEmpty) pic = pics.first.bytes;
      } catch (_) {}

      String? lyrics;
      try {
        // 部分版本以 lyrics 字段暴露 USLT/©lyr
        final dyn = meta as dynamic;
        final l = dyn.lyrics;
        if (l is String && l.trim().isNotEmpty) lyrics = l;
      } catch (_) {}

      out.add(_RawTrack(
        path: path,
        title: meta.title ?? '',
        artist: meta.artist ?? '',
        album: meta.album ?? '',
        albumArtist: _tryString(meta, 'albumArtist'),
        genre: _tryStrings(meta, 'genre').join(', '),
        track: meta.trackNumber ?? 0,
        disc: _tryInt(meta, 'discNumber') ?? 1,
        year: meta.year?.year,
        durationMs: (meta.duration ?? Duration.zero).inMilliseconds,
        sampleRate: meta.sampleRate ?? 0,
        bitrate: meta.bitrate ?? 0,
        fileSize: stat.size,
        container: _tryString(meta, 'container'),
        codec: _tryString(meta, 'codec'),
        bitsPerSample: _tryInt(meta, 'bitsPerSample') ?? 0,
        channels: _tryInt(meta, 'channels') ?? 0,
        lossless: _tryBool(meta, 'lossless'),
        tagTypes: _tryStrings(meta, 'tagTypes'),
        modifiedMs: stat.modified.millisecondsSinceEpoch,
        picture: pic,
        lyrics: lyrics,
      ));
    } catch (_) {
      // 解析失败的文件也收录，只用文件名兜底
      try {
        final stat = File(path).statSync();
        out.add(_RawTrack(
          path: path,
          title: p.basenameWithoutExtension(path),
          artist: '',
          album: '未知专辑',
          albumArtist: '',
          genre: '',
          track: 0,
          disc: 1,
          year: null,
          durationMs: 0,
          sampleRate: 0,
          bitrate: 0,
          fileSize: stat.size,
          container: p.extension(path).replaceFirst('.', '').toUpperCase(),
          codec: '', bitsPerSample: 0, channels: 0, lossless: null, tagTypes: const [],
          modifiedMs: stat.modified.millisecondsSinceEpoch,
          picture: null,
          lyrics: null,
        ));
      } catch (_) {}
    }
  }
  return out;
}

String _tryString(Object meta, String field) {
  try {
    final dynamic m = meta;
    final Object? r = switch (field) {
      'albumArtist' => m.albumArtist,
      'genre' => m.genres,
      'container' => m.container,
      'codec' => m.codec,
      _ => null,
    };
    if (r is String) return r;
    if (r is List && r.isNotEmpty) return r.first.toString();
  } catch (_) {}
  return '';
}

int? _tryInt(Object meta, String field) {
  try {
    final dynamic m = meta;
    final Object? v = switch (field) {
      'discNumber' => m.discNumber,
      'bitsPerSample' => m.bitsPerSample,
      'channels' => m.channels,
      _ => null,
    };
    if (v is int) return v;
    if (v is num) return v.round();
  } catch (_) {}
  return null;
}

bool? _tryBool(Object meta, String field) {
  try {
    final dynamic m = meta;
    final Object? v = field == 'lossless' ? m.lossless : null;
    if (v is bool) return v;
  } catch (_) {}
  return null;
}

List<String> _tryStrings(Object meta, String field) {
  try {
    final dynamic m = meta;
    final Object? v = field == 'tagTypes' ? m.tagTypes : (field == 'genre' ? m.genres : null);
    if (v is Iterable) return v.map((e) => e.toString()).toList();
  } catch (_) {}
  return const [];
}

class _RawTrack {
  _RawTrack({
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    required this.albumArtist,
    required this.genre,
    required this.track,
    required this.disc,
    required this.year,
    required this.durationMs,
    required this.sampleRate,
    required this.bitrate,
    required this.fileSize,
    required this.container,
    required this.codec,
    required this.bitsPerSample,
    required this.channels,
    required this.lossless,
    required this.tagTypes,
    required this.modifiedMs,
    required this.picture,
    required this.lyrics,
  });

  final String path;
  final String title;
  final String artist;
  final String album;
  final String albumArtist;
  final String genre;
  final int track;
  final int disc;
  final int? year;
  final int durationMs;
  final int sampleRate;
  final int bitrate;
  final int fileSize;
  final String container;
  final String codec;
  final int bitsPerSample;
  final int channels;
  final bool? lossless;
  final List<String> tagTypes;
  final int modifiedMs;
  final List<int>? picture;
  final String? lyrics;
}
