import 'package:path/path.dart' as p;

/// ---------------------------------------------------------------------------
/// 歌曲 / Track
/// 字段与原项目 (lrm-com/Still) 的 Track 对齐
/// ---------------------------------------------------------------------------
class Song {
  Song({
    required this.path,
    required this.title,
    required this.artistsRaw,
    required this.album,
    required this.albumArtist,
    required this.trackNumber,
    required this.discNumber,
    required this.year,
    required this.duration,
    required this.coverPath,
    required this.dateAdded,
    required this.dateModified,
    this.createdAt,
    this.fileSize = 0,
    this.container = '',
    this.codec = '',
    this.bitrate = 0,
    this.sampleRate = 0,
    this.bitsPerSample = 0,
    this.channels = 0,
    this.lossless,
    this.tagTypes = const [],
    this.probeVersion = 0,
    this.embeddedLyrics,
    this.genre = '',
    this.unreadable = false,
  });

  final String path;
  final String title;
  final String artistsRaw;
  final String album;
  final String albumArtist;
  final int trackNumber;
  final int discNumber;
  final int? year;
  final Duration duration;
  final String? coverPath;
  final DateTime dateAdded;
  final DateTime dateModified;
  final DateTime? createdAt;

  // ---- 音频规格（歌曲信息页展示）----
  final int fileSize;
  final String container;
  final String codec;
  final int bitrate;
  final int sampleRate;
  final int bitsPerSample;
  final int channels;
  final bool? lossless;
  final List<String> tagTypes;

  /// 音频流探测逻辑版本；升级探测实现后旧缓存会按需回填。
  final int probeVersion;

  final String? embeddedLyrics;
  final String genre;

  /// 文件丢失 / 无法解码 → 进入「不可读文件」页
  final bool unreadable;

  String get fileName => p.basename(path);
  String get dirPath => p.dirname(path);
  String get extension => p.extension(path).replaceFirst('.', '').toUpperCase();

  /// 位深是否是该格式有意义的属性（有损编码没有“位深”）。
  bool get bitDepthApplicable {
    if (lossless != null) return lossless!;
    return const {'FLAC', 'WAV', 'AIFF', 'AIF', 'ALAC', 'APE', 'DSF', 'DFF'}
        .contains(extension);
  }

  List<String> get artists => splitArtists(artistsRaw);
  String get artist => artistsRaw.isEmpty ? '未知艺术家' : artistsRaw;
  String get primaryArtist => artists.first;
  String get albumKey =>
      albumKeyOf(album, albumArtist.isEmpty ? primaryArtist : albumArtist);

  Song copyWith({bool? unreadable}) => Song(
        path: path,
        title: title,
        artistsRaw: artistsRaw,
        album: album,
        albumArtist: albumArtist,
        trackNumber: trackNumber,
        discNumber: discNumber,
        year: year,
        duration: duration,
        coverPath: coverPath,
        dateAdded: dateAdded,
        dateModified: dateModified,
        createdAt: createdAt,
        fileSize: fileSize,
        container: container,
        codec: codec,
        bitrate: bitrate,
        sampleRate: sampleRate,
        bitsPerSample: bitsPerSample,
        channels: channels,
        lossless: lossless,
        tagTypes: tagTypes,
        probeVersion: probeVersion,
        embeddedLyrics: embeddedLyrics,
        genre: genre,
        unreadable: unreadable ?? this.unreadable,
      );

  static String albumKeyOf(String album, String albumArtist) =>
      '${album.trim().toLowerCase()}\u0000${albumArtist.trim().toLowerCase()}';

  static final RegExp _artistSplitter = RegExp(
    r'\s*(?:/|;|、|,|&|\bfeat\.?\b|\bft\.?\b|\bvs\.?\b|\bwith\b)\s*',
    caseSensitive: false,
  );

  static List<String> splitArtists(String raw) {
    if (raw.trim().isEmpty) return const ['未知艺术家'];
    final parts = raw
        .split(_artistSplitter)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return parts.isEmpty ? const ['未知艺术家'] : parts;
  }

  Map<String, dynamic> toJson() => {
        'path': path,
        'title': title,
        'artistsRaw': artistsRaw,
        'album': album,
        'albumArtist': albumArtist,
        'trackNumber': trackNumber,
        'discNumber': discNumber,
        'year': year,
        'duration': duration.inMilliseconds,
        'coverPath': coverPath,
        'dateAdded': dateAdded.millisecondsSinceEpoch,
        'dateModified': dateModified.millisecondsSinceEpoch,
        'createdAt': createdAt?.millisecondsSinceEpoch,
        'fileSize': fileSize,
        'container': container,
        'codec': codec,
        'bitrate': bitrate,
        'sampleRate': sampleRate,
        'bitsPerSample': bitsPerSample,
        'channels': channels,
        'lossless': lossless,
        'tagTypes': tagTypes,
        'probeVersion': probeVersion,
        'embeddedLyrics': embeddedLyrics,
        'genre': genre,
        'unreadable': unreadable,
      };

  factory Song.fromJson(Map<String, dynamic> j) => Song(
        path: j['path'] as String,
        title: j['title'] as String? ?? '',
        artistsRaw: j['artistsRaw'] as String? ?? '',
        album: j['album'] as String? ?? '',
        albumArtist: j['albumArtist'] as String? ?? '',
        trackNumber: j['trackNumber'] as int? ?? 0,
        discNumber: j['discNumber'] as int? ?? 1,
        year: j['year'] as int?,
        duration: Duration(milliseconds: j['duration'] as int? ?? 0),
        coverPath: j['coverPath'] as String?,
        dateAdded: DateTime.fromMillisecondsSinceEpoch(j['dateAdded'] as int? ?? 0),
        dateModified:
            DateTime.fromMillisecondsSinceEpoch(j['dateModified'] as int? ?? 0),
        createdAt: j['createdAt'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(j['createdAt'] as int),
        fileSize: j['fileSize'] as int? ?? 0,
        container: j['container'] as String? ?? '',
        codec: j['codec'] as String? ?? '',
        bitrate: j['bitrate'] as int? ?? 0,
        sampleRate: j['sampleRate'] as int? ?? 0,
        bitsPerSample: j['bitsPerSample'] as int? ?? 0,
        channels: j['channels'] as int? ?? 0,
        lossless: j['lossless'] as bool?,
        tagTypes: (j['tagTypes'] as List? ?? const []).cast<String>(),
        probeVersion: j['probeVersion'] as int? ?? 0,
        embeddedLyrics: j['embeddedLyrics'] as String?,
        genre: j['genre'] as String? ?? '',
        unreadable: j['unreadable'] as bool? ?? false,
      );
}

/// ---------------------------------------------------------------------------
/// 专辑 / 艺术家 / 文件夹 / 歌单
/// ---------------------------------------------------------------------------
class Album {
  Album({
    required this.key,
    required this.name,
    required this.albumArtist,
    required this.songs,
  });

  final String key;
  final String name;
  final String albumArtist;
  final List<Song> songs;

  int? get year {
    final years = songs.map((s) => s.year).whereType<int>().toList()..sort();
    return years.isEmpty ? null : years.first;
  }

  String? get coverPath {
    for (final s in songs) {
      if (s.coverPath != null) return s.coverPath;
    }
    return null;
  }

  Duration get duration => songs.fold(Duration.zero, (a, b) => a + b.duration);

  List<String> get allArtists {
    final counter = <String, int>{};
    for (final s in songs) {
      for (final a in s.artists) {
        counter[a] = (counter[a] ?? 0) + 1;
      }
    }
    final list = counter.keys.toList()
      ..sort((a, b) => counter[b]!.compareTo(counter[a]!));
    return list;
  }

  List<Song> get orderedSongs {
    final list = [...songs];
    list.sort((a, b) {
      final d = a.discNumber.compareTo(b.discNumber);
      if (d != 0) return d;
      final t = a.trackNumber.compareTo(b.trackNumber);
      if (t != 0) return t;
      return a.title.compareTo(b.title);
    });
    return list;
  }

  Map<int, List<Song>> get discs {
    final map = <int, List<Song>>{};
    for (final s in orderedSongs) {
      map.putIfAbsent(s.discNumber <= 0 ? 1 : s.discNumber, () => []).add(s);
    }
    return map;
  }
}

class Artist {
  Artist({required this.name, required this.songs, required this.albums});

  final String name;
  final List<Song> songs;
  final List<Album> albums;

  String? get coverPath {
    for (final a in albums) {
      if (a.coverPath != null) return a.coverPath;
    }
    for (final s in songs) {
      if (s.coverPath != null) return s.coverPath;
    }
    return null;
  }

  int get latestYear {
    var y = 0;
    for (final a in albums) {
      if ((a.year ?? 0) > y) y = a.year ?? 0;
    }
    return y;
  }
}

class FolderNode {
  FolderNode({required this.path, required this.name});

  final String path;
  final String name;
  final List<FolderNode> children = [];
  final List<Song> songs = [];

  int get totalCount =>
      songs.length + children.fold<int>(0, (a, b) => a + b.totalCount);

  List<Song> get allSongs => [...songs, ...children.expand((c) => c.allSongs)];
}

class Playlist {
  Playlist({
    required this.id,
    required this.name,
    required this.songPaths,
    required this.createdAt,
    this.coverPath,
    this.description = '',
  });

  final String id;
  String name;
  String description;
  String? coverPath;
  final List<String> songPaths;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'coverPath': coverPath,
        'songPaths': songPaths,
        'createdAt': createdAt.millisecondsSinceEpoch,
      };

  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
        id: j['id'] as String,
        name: j['name'] as String,
        description: j['description'] as String? ?? '',
        coverPath: j['coverPath'] as String?,
        songPaths: (j['songPaths'] as List).cast<String>(),
        createdAt:
            DateTime.fromMillisecondsSinceEpoch(j['createdAt'] as int? ?? 0),
      );
}

/// ---------------------------------------------------------------------------
/// 歌词
/// ---------------------------------------------------------------------------

/// 增强 LRC 的逐字时间 `<00:12.34>字`
class LyricWord {
  const LyricWord({required this.time, required this.text, this.endTime});
  final Duration time;
  final Duration? endTime;
  final String text;
}

class LyricLine {
  LyricLine({
    required this.time,
    required this.text,
    this.translation,
    this.romaji,
    this.endTime,
    this.words = const [],
  });

  final Duration time;
  final Duration? endTime;
  final String text;
  final List<LyricWord> words;
  String? translation;

  /// 音译（罗马音）行，日语/韩语歌的 .lrc 里偶尔会带，复制歌词时可单独勾选
  String? romaji;

  bool get hasTranslation =>
      translation != null && translation!.trim().isNotEmpty;
  bool get hasWords => words.isNotEmpty;
  bool get isBlank => text.trim().isEmpty;

  /// 逐字高亮进度 0..1
  double progressAt(Duration position) {
    final end = endTime;
    if (end == null || end <= time) return position >= time ? 1 : 0;
    return ((position - time).inMilliseconds / (end - time).inMilliseconds)
        .clamp(0.0, 1.0);
  }
}

/// 一个歌词来源（本地 .lrc / .tlrc / .txt / 内嵌），可在全屏歌词里切换
class LyricSource {
  LyricSource({
    required this.id,
    required this.label,
    required this.lines,
    required this.kind, // 'local' | 'embedded'
    this.synced = true,
  });

  final String id;
  final String label;
  final List<LyricLine> lines;
  final String kind;
  final bool synced;

  bool get isEmpty => lines.isEmpty;
  bool get hasTranslation => lines.any((l) => l.hasTranslation);
  bool get hasWords => lines.any((l) => l.hasWords);

  static final LyricSource none =
      LyricSource(id: 'none', label: '无歌词', lines: const [], kind: 'local');

  int indexAt(Duration position) {
    if (lines.isEmpty) return -1;
    int lo = 0, hi = lines.length - 1, ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].time <= position) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }
}
