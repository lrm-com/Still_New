import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/models.dart';
import 'audio_probe.dart';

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

/// 元数据读取 + 音频流探测 + 封面抽取。
///
/// - 封面以「专辑键」为单位去重，写入 <cacheDir>/covers/<md5>.img
/// - 真正的标签解析与二进制流头探测放在 Isolate 中执行，避免卡 UI
class MediaScanner {
  MediaScanner({required this.coverCacheDir});

  final Directory coverCacheDir;

  /// 强制重新读取单个音频文件（绕过未修改缓存）。
  Future<Song?> readFile(String path, {Song? previous}) async {
    final raw = await Isolate.run(() => _readBatch([path]));
    if (raw.isEmpty) return null;
    return _materialize(
      raw.first,
      previous: previous,
      overwriteCover: true,
    );
  }

  /// 判断旧缓存记录是否缺失音频技术参数（用于升级后无感回填位深/码率/声道/无损/创建时间）
  static bool needsTechnicalBackfill(Song s) {
    if (s.probeVersion < kAudioProbeVersion) return true;
    if (s.channels <= 0 ||
        s.lossless == null ||
        s.sampleRate <= 0 ||
        s.bitrate <= 0 ||
        s.createdAt == null ||
        (s.bitrate > 0 && s.bitrate < 5000) ||
        s.tagTypes.isEmpty ||
        s.codec.isEmpty) {
      return true;
    }
    // 已知无损格式必须能给出位深；不再依赖 lossless==true（旧记录可能误写 false）。
    if (s.bitDepthApplicable && s.bitsPerSample <= 0) return true;
    return false;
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

      // 增量扫描：文件未修改且技术规格已完整时直接复用旧记录
      final toRead = <String>[];
      for (final f in batch) {
        final norm = p.normalize(f.path);
        final old = previous[norm];
        final stat = await f.stat();
        if (old != null &&
            old.dateModified.millisecondsSinceEpoch ==
                stat.modified.millisecondsSinceEpoch &&
            !needsTechnicalBackfill(old)) {
          result.add(old);
        } else {
          toRead.add(f.path);
        }
      }

      if (toRead.isNotEmpty) {
        final raws = await Isolate.run(() => _readBatch(toRead));
        for (final raw in raws) {
          final old = previous[p.normalize(raw.path)];
          result.add(await _materialize(raw, previous: old));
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
  Future<Song> _materialize(
    _RawTrack raw, {
    Song? previous,
    bool overwriteCover = false,
  }) async {
    String? coverPath;
    if (raw.picture != null && raw.picture!.isNotEmpty) {
      final key = Song.albumKeyOf(
          raw.album, raw.albumArtist.isEmpty ? raw.artist : raw.albumArtist);
      final name = md5.convert(key.codeUnits).toString();
      final file = File(p.join(coverCacheDir.path, '$name.img'));
      if (overwriteCover || !await file.exists()) {
        await file.writeAsBytes(raw.picture!, flush: false);
      }
      coverPath = file.path;
    } else {
      // 回退：同目录下的封面图（对齐原项目 COVER_NAMES）
      const coverNames = [
        'cover.jpg', 'cover.jpeg', 'cover.png',
        'folder.jpg', 'folder.jpeg', 'folder.png',
        'front.jpg', 'front.jpeg', 'front.png',
        'album.jpg', 'album.jpeg', 'album.png',
        'artwork.jpg', 'artwork.jpeg', 'artwork.png',
      ];
      for (final n in coverNames) {
        final f = File(p.join(p.dirname(raw.path), n));
        if (await f.exists()) {
          coverPath = f.path;
          break;
        }
      }
    }

    final extUpper = p.extension(raw.path).replaceFirst('.', '').toUpperCase();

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
      container: raw.container.isEmpty ? extUpper : raw.container,
      codec: raw.codec.isEmpty ? extUpper : raw.codec,
      bitsPerSample: raw.bitsPerSample,
      channels: raw.channels,
      lossless: raw.lossless,
      tagTypes: raw.tagTypes,
      probeVersion: kAudioProbeVersion,
      coverPath: coverPath,
      dateAdded: previous?.dateAdded ?? DateTime.now(),
      dateModified: DateTime.fromMillisecondsSinceEpoch(raw.modifiedMs),
      createdAt: raw.createdMs != null && raw.createdMs! > 0
          ? DateTime.fromMillisecondsSinceEpoch(raw.createdMs!)
          : previous?.createdAt,
      embeddedLyrics: raw.lyrics,
      genre: raw.genre,
      unreadable: previous?.unreadable ?? false,
    );
  }
}

/// 统一把码率归一到 bps（部分元数据解析器可能返回 kbps 如 320 / 1411）
int _normalizeBitrateBps(int raw) {
  if (raw <= 0) return 0;
  if (raw < 5000) return raw * 1000;
  return raw;
}

/// isolate 内执行：纯计算 + 文件读取
List<_RawTrack> _readBatch(List<String> paths) {
  final out = <_RawTrack>[];
  for (final path in paths) {
    try {
      final file = File(path);
      final stat = file.statSync();
      final probe = AudioProbe.probe(file);

      Object? metaObj;
      try {
        metaObj = readMetadata(file, getImage: true);
      } catch (_) {}

      var title = '';
      var artist = '';
      var album = '';
      var albumArtist = '';
      var genre = '';
      var track = 0;
      var disc = 1;
      int? year;
      var metaDurationMs = 0;
      var metaSampleRate = 0;
      var metaBitrate = 0;
      List<int>? pic;
      String? lyrics;

      if (metaObj is AudioMetadata) {
        title = metaObj.title?.trim() ?? '';
        artist = metaObj.artist?.trim() ?? '';
        album = metaObj.album?.trim() ?? '';
        albumArtist = _tryString(metaObj, 'albumArtist').trim();
        genre = _tryStrings(metaObj, 'genre').join(', ');
        track = metaObj.trackNumber ?? 0;
        disc = _tryInt(metaObj, 'discNumber') ?? 1;
        year = metaObj.year?.year;
        metaDurationMs = (metaObj.duration ?? Duration.zero).inMilliseconds;
        metaSampleRate = metaObj.sampleRate ?? 0;
        metaBitrate = _normalizeBitrateBps(metaObj.bitrate ?? 0);

        try {
          final pics = metaObj.pictures;
          if (pics.isNotEmpty) pic = pics.first.bytes;
        } catch (_) {}

        try {
          final dyn = metaObj as dynamic;
          final l = dyn.lyrics;
          if (l is String && l.trim().isNotEmpty) lyrics = l;
        } catch (_) {}
      }

      final durationMs = metaDurationMs > 0 ? metaDurationMs : probe.durationMs;
      final sampleRate = probe.sampleRate > 0 ? probe.sampleRate : metaSampleRate;
      var bitrate = probe.bitrate > 0 ? probe.bitrate : metaBitrate;
      if (bitrate <= 0 && durationMs > 0 && stat.size > 0) {
        bitrate = ((stat.size * 8 * 1000) / durationMs).round();
      }

      final metaTags = metaObj != null ? _tryStrings(metaObj, 'tagTypes') : const <String>[];
      final mergedTags = <String>[
        ...probe.tagTypes,
        for (final t in metaTags)
          if (!probe.tagTypes.contains(t)) t,
      ];

      final extUpper = p.extension(path).replaceFirst('.', '').toUpperCase();
      final changedMs = stat.changed.millisecondsSinceEpoch;
      final modifiedMs = stat.modified.millisecondsSinceEpoch;

      out.add(_RawTrack(
        path: path,
        title: title,
        artist: artist,
        album: album,
        albumArtist: albumArtist,
        genre: genre,
        track: track,
        disc: disc,
        year: year,
        durationMs: durationMs,
        sampleRate: sampleRate,
        bitrate: bitrate,
        fileSize: stat.size,
        container: probe.container.isNotEmpty
            ? probe.container
            : (metaObj != null && _tryString(metaObj, 'container').isNotEmpty
                ? _tryString(metaObj, 'container')
                : extUpper),
        codec: probe.codec.isNotEmpty
            ? probe.codec
            : (metaObj != null && _tryString(metaObj, 'codec').isNotEmpty
                ? _tryString(metaObj, 'codec')
                : extUpper),
        bitsPerSample: probe.bitsPerSample > 0
            ? probe.bitsPerSample
            : (metaObj != null ? (_tryInt(metaObj, 'bitsPerSample') ?? 0) : 0),
        channels: probe.channels > 0
            ? probe.channels
            : (metaObj != null ? (_tryInt(metaObj, 'channels') ?? 0) : 0),
        lossless: probe.lossless ?? (metaObj != null ? _tryBool(metaObj, 'lossless') : null),
        tagTypes: mergedTags,
        modifiedMs: modifiedMs,
        createdMs: changedMs > 0 ? changedMs : modifiedMs,
        picture: pic,
        lyrics: lyrics,
      ));
    } catch (_) {
      // 完全不可读时仍用文件名兜底收录
      try {
        final stat = File(path).statSync();
        final extUpper = p.extension(path).replaceFirst('.', '').toUpperCase();
        final changedMs = stat.changed.millisecondsSinceEpoch;
        final modifiedMs = stat.modified.millisecondsSinceEpoch;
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
          container: extUpper,
          codec: extUpper,
          bitsPerSample: 0,
          channels: 0,
          lossless: null,
          tagTypes: const [],
          modifiedMs: modifiedMs,
          createdMs: changedMs > 0 ? changedMs : modifiedMs,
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
    final Object? v =
        field == 'tagTypes' ? m.tagTypes : (field == 'genre' ? m.genres : null);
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
    required this.createdMs,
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
  final int? createdMs;
  final List<int>? picture;
  final String? lyrics;
}
