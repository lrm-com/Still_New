import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/sorting.dart';
import '../models/models.dart';
import 'scanner.dart';

/// 音乐库：文件夹管理 + 索引（歌曲 / 专辑 / 艺术家 / 文件夹树）+ 持久化
class LibraryService extends ChangeNotifier {
  LibraryService();

  final List<String> _folders = [];
  final Map<String, Song> _songsByPath = {};
  final Map<String, Album> _albums = {};
  final Map<String, Artist> _artists = {};
  final Map<String, FolderNode> _folderRoots = {};

  Future<void> _scanTail = Future<void>.value();

  Future<void> _serializeScan(Future<void> Function() action) {
    final next = _scanTail.then((_) => action());
    _scanTail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  bool _scanning = false;
  ScanProgress _progress = const ScanProgress(done: 0, total: 0);
  bool _ready = false;

  late Directory _dataDir;
  late Directory _coverDir;

  List<String> get folders => List.unmodifiable(_folders);
  /// 可用歌曲（不含标记为不可读的文件）
  List<Song> get songs =>
      _songsByPath.values.where((s) => !s.unreadable).toList(growable: false);

  /// 含不可读文件的全部条目
  List<Song> get allSongs => _songsByPath.values.toList(growable: false);

  /// 不可读文件（丢失 / 解码失败），在「不可读文件」页集中管理
  List<Song> get unreadableSongs =>
      _songsByPath.values.where((s) => s.unreadable).toList(growable: false);
  List<Album> get albums => _albums.values.toList(growable: false);
  List<Artist> get artists => _artists.values.toList(growable: false);
  List<FolderNode> get folderRoots => _folderRoots.values.toList(growable: false);
  bool get scanning => _scanning;
  bool get ready => _ready;
  ScanProgress get progress => _progress;
  int get songCount => _songsByPath.length;

  /// 专辑键 -> 年份，供「艺术家」排序做二级排序使用
  Map<String, int?> get albumYears =>
      {for (final a in _albums.values) a.key: a.year};

  Song? songByPath(String path) => _songsByPath[p.normalize(path)];

  /// 播放失败 / 文件丢失时标记
  Future<void> markUnreadable(String path, {bool value = true}) async {
    final song = _songsByPath[path];
    if (song == null || song.unreadable == value) return;
    _songsByPath[path] = song.copyWith(unreadable: value);
    _rebuildIndexes();
    await _persist();
    notifyListeners();
  }

  /// 从音乐库中移除若干条目（不会删除磁盘文件）
  Future<void> forget(Iterable<String> paths) async {
    var changed = false;
    for (final path in paths) {
      if (_songsByPath.remove(path) != null) changed = true;
    }
    if (!changed) return;
    _rebuildIndexes();
    await _persist();
    notifyListeners();
  }

  /// 重新检查不可读文件是否已恢复
  Future<void> recheckUnreadable() async {
    for (final song in unreadableSongs) {
      if (File(song.path).existsSync()) {
        _songsByPath[song.path] = song.copyWith(unreadable: false);
      }
    }
    _rebuildIndexes();
    await _persist();
    notifyListeners();
  }
  Album? albumByKey(String key) => _albums[key];
  Artist? artistByName(String name) => _artists[name];

  Future<void> init() async {
    final support = await getApplicationSupportDirectory();
    _dataDir = Directory(p.join(support.path, 'Still'));
    _coverDir = Directory(p.join(_dataDir.path, 'covers'));
    if (!await _dataDir.exists()) await _dataDir.create(recursive: true);
    if (!await _coverDir.exists()) await _coverDir.create(recursive: true);
    await _load();
    _ready = true;
    notifyListeners();
    // 原项目启动时会对已添加目录做一次增量扫描（标题栏显示「正在扫描音乐」），
    // 这样外部新增/删除的文件无需手动刷新即可生效。
    if (_folders.isNotEmpty) {
      unawaited(rescan());
    }
  }

  File get _indexFile => File(p.join(_dataDir.path, 'library.json'));

  Future<void> _load() async {
    try {
      if (!await _indexFile.exists()) return;
      final raw = jsonDecode(await _indexFile.readAsString()) as Map<String, dynamic>;
      _folders
        ..clear()
        ..addAll((raw['folders'] as List? ?? []).cast<String>());
      final list = (raw['songs'] as List? ?? [])
          .map((e) => Song.fromJson((e as Map).cast<String, dynamic>()));
      _songsByPath
        ..clear()
        ..addEntries(list.map((s) => MapEntry(s.path, s)));
      _rebuildIndexes();
    } catch (e) {
      debugPrint('[Library] load failed: $e');
    }
  }

  Future<void> _persist() async {
    try {
      await _indexFile.writeAsString(jsonEncode({
        'version': 2,
        'folders': _folders,
        'songs': _songsByPath.values.map((e) => e.toJson()).toList(),
      }));
    } catch (e) {
      debugPrint('[Library] persist failed: $e');
    }
  }

  // ---------------------------------------------------------------------
  // 文件夹管理
  // ---------------------------------------------------------------------
  Future<void> addFolder(String path) => addFolders([path]);

  /// Batch directory imports so a multi-file drop triggers one scan and one
  /// title-bar progress capsule instead of rescanning each directory in turn.
  Future<void> addFolders(Iterable<String> paths) async {
    var changed = false;
    for (final path in paths) {
      final norm = p.normalize(path);
      if (!_folders.contains(norm)) {
        _folders.add(norm);
        changed = true;
      }
    }
    if (!changed) return;
    notifyListeners();
    await rescan();
  }

  Future<void> removeFolder(String path) async {
    final norm = p.normalize(path);
    _folders.remove(norm);
    _songsByPath.removeWhere((k, v) => p.isWithin(norm, k) || k == norm);
    _rebuildIndexes();
    notifyListeners();
    await _persist();
  }

  Future<void> refreshSongFromFile(String path) =>
      _serializeScan(() => _refreshSongFromFile(path));

  Future<void> _refreshSongFromFile(String path) async {
    final norm = p.normalize(path);
    final scanner = MediaScanner(coverCacheDir: _coverDir);
    final song = await scanner.readFile(norm, previous: _songsByPath[norm]);
    if (song == null) return;
    _songsByPath[norm] = song;
    _rebuildIndexes();
    await _persist();
    notifyListeners();
  }

  Future<void> rescan({bool force = false}) =>
      _serializeScan(() => _rescan(force: force));

  Future<void> _rescan({bool force = false}) async {
    if (_scanning) return;
    _scanning = true;
    _progress = const ScanProgress(done: 0, total: 0);
    notifyListeners();
    try {
      final scanner = MediaScanner(coverCacheDir: _coverDir);
      final found = await scanner.scanFolders(
        _folders,
        previous: force ? const {} : Map.of(_songsByPath),
        onProgress: (pr) {
          _progress = pr;
          notifyListeners();
        },
      );
      _songsByPath
        ..clear()
        ..addEntries(found.map((s) => MapEntry(s.path, s)));
      _rebuildIndexes();
      await _persist();
    } finally {
      _scanning = false;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------
  // 索引构建
  // ---------------------------------------------------------------------
  void _rebuildIndexes() {
    _albums.clear();
    _artists.clear();
    _folderRoots.clear();

    // 专辑
    final albumBuckets = <String, List<Song>>{};
    for (final s in songs) {
      albumBuckets.putIfAbsent(s.albumKey, () => []).add(s);
    }
    albumBuckets.forEach((key, list) {
      final first = list.first;
      _albums[key] = Album(
        key: key,
        name: first.album,
        albumArtist:
            first.albumArtist.isNotEmpty ? first.albumArtist : first.primaryArtist,
        songs: list,
      );
    });

    // 艺术家（歌曲里出现的每个艺术家 + 专辑艺术家）
    final artistSongs = <String, List<Song>>{};
    final artistAlbums = <String, Set<String>>{};
    for (final s in songs) {
      for (final a in s.artists) {
        artistSongs.putIfAbsent(a, () => []).add(s);
        artistAlbums.putIfAbsent(a, () => {}).add(s.albumKey);
      }
      if (s.albumArtist.isNotEmpty) {
        for (final a in Song.splitArtists(s.albumArtist)) {
          artistAlbums.putIfAbsent(a, () => {}).add(s.albumKey);
          artistSongs.putIfAbsent(a, () => []);
        }
      }
    }
    artistSongs.forEach((name, list) {
      final albums = (artistAlbums[name] ?? {})
          .map((k) => _albums[k])
          .whereType<Album>()
          .toList()
        ..sort((a, b) {
          final ya = a.year, yb = b.year;
          if (ya == null && yb == null) return a.name.compareTo(b.name);
          if (ya == null) return 1;
          if (yb == null) return -1;
          return yb.compareTo(ya); // 专辑网格默认新 -> 旧
        });
      _artists[name] = Artist(name: name, songs: list, albums: albums);
    });

    // 文件夹树
    for (final root in _folders) {
      final node = FolderNode(path: root, name: p.basename(root).isEmpty ? root : p.basename(root));
      _folderRoots[root] = node;
    }
    for (final s in songs) {
      final root = _folders.firstWhere(
        (f) => p.isWithin(f, s.path),
        orElse: () => '',
      );
      if (root.isEmpty) continue;
      var node = _folderRoots[root]!;
      final rel = p.relative(p.dirname(s.path), from: root);
      if (rel != '.' && rel.isNotEmpty) {
        for (final seg in p.split(rel)) {
          var child = node.children.where((c) => c.name == seg).firstOrNull;
          if (child == null) {
            child = FolderNode(path: p.join(node.path, seg), name: seg);
            node.children.add(child);
          }
          node = child;
        }
      }
      node.songs.add(s);
    }
    for (final n in _folderRoots.values) {
      _sortFolder(n);
    }
  }

  void _sortFolder(FolderNode n) {
    n.children.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    n.songs.sort((a, b) {
      final d = a.discNumber.compareTo(b.discNumber);
      if (d != 0) return d;
      final t = a.trackNumber.compareTo(b.trackNumber);
      if (t != 0) return t;
      return a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase());
    });
    for (final c in n.children) {
      _sortFolder(c);
    }
  }

  // ---------------------------------------------------------------------
  // 查询
  // ---------------------------------------------------------------------
  /// 曲风（流派）聚合：曲风名 → 歌曲，按歌曲数倒序；空标签归入「未知曲风」
  Map<String, List<Song>> get genres {
    final map = <String, List<Song>>{};
    for (final s in songs) {
      final raw = s.genre.trim();
      // 一首歌可能有多个流派：Pop; Rock / Pop,Rock
      final names = raw.isEmpty
          ? const ['未知曲风']
          : raw
              .split(RegExp(r'[;,/、]'))
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
      for (final n in (names.isEmpty ? const ['未知曲风'] : names)) {
        map.putIfAbsent(n, () => []).add(s);
      }
    }
    final entries = map.entries.toList()
      ..sort((a, b) {
        if (a.key == '未知曲风') return 1;
        if (b.key == '未知曲风') return -1;
        final c = b.value.length.compareTo(a.value.length);
        return c != 0 ? c : a.key.toLowerCase().compareTo(b.key.toLowerCase());
      });
    return {for (final e in entries) e.key: e.value};
  }

  List<Song> songsOfGenre(String genre) => genres[genre] ?? const [];

  List<Song> sortedSongs(SortSpec spec) =>
      sortSongs(songs, spec, albumYears: albumYears);

  List<Song> search(String q) {
    final k = q.trim().toLowerCase();
    if (k.isEmpty) return const [];
    return songs
        .where((s) =>
            s.title.toLowerCase().contains(k) ||
            s.artistsRaw.toLowerCase().contains(k) ||
            s.album.toLowerCase().contains(k))
        .toList();
  }

  /// 曲风名列表（按歌曲数倒序，与 [genres] 同序）
  List<String> get genreNames => genres.keys.toList(growable: false);
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
