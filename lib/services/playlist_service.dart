import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'library_service.dart';

class PlaylistService extends ChangeNotifier {
  PlaylistService(this._library);

  final LibraryService _library;
  final List<Playlist> _playlists = [];
  final Set<String> _favorites = {};
  late File _file;

  List<Playlist> get playlists => List.unmodifiable(_playlists);
  Set<String> get favorites => Set.unmodifiable(_favorites);

  bool isFavorite(Song s) => _favorites.contains(s.path);

  Future<void> init() async {
    final dir = await getApplicationSupportDirectory();
    _file = File(p.join(dir.path, 'Still', 'playlists.json'));
    if (await _file.exists()) {
      try {
        final raw = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
        _playlists
          ..clear()
          ..addAll((raw['playlists'] as List? ?? [])
              .map((e) => Playlist.fromJson((e as Map).cast<String, dynamic>())));
        _favorites
          ..clear()
          ..addAll((raw['favorites'] as List? ?? []).cast<String>());
      } catch (e) {
        debugPrint('[Playlist] load failed $e');
      }
    }
    notifyListeners();
  }

  Future<void> _persist() async {
    try {
      if (!await _file.parent.exists()) await _file.parent.create(recursive: true);
      await _file.writeAsString(jsonEncode({
        'playlists': _playlists.map((e) => e.toJson()).toList(),
        'favorites': _favorites.toList(),
      }));
    } catch (e) {
      debugPrint('[Playlist] persist failed $e');
    }
  }

  List<Song> songsOf(Playlist pl) =>
      pl.songPaths.map(_library.songByPath).whereType<Song>().toList();

  String? coverOf(Playlist pl) {
    if (pl.coverPath != null) return pl.coverPath;
    for (final s in songsOf(pl)) {
      if (s.coverPath != null) return s.coverPath;
    }
    return null;
  }

  Playlist create(String name, {List<Song> songs = const []}) {
    final pl = Playlist(
      id: '${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(9999)}',
      name: name,
      songPaths: songs.map((e) => e.path).toList(),
      createdAt: DateTime.now(),
    );
    _playlists.add(pl);
    notifyListeners();
    _persist();
    return pl;
  }

  void rename(Playlist pl, String name) {
    pl.name = name;
    notifyListeners();
    _persist();
  }

  void remove(Playlist pl) {
    _playlists.remove(pl);
    notifyListeners();
    _persist();
  }

  void addSongs(Playlist pl, List<Song> songs) {
    for (final s in songs) {
      if (!pl.songPaths.contains(s.path)) pl.songPaths.add(s.path);
    }
    notifyListeners();
    _persist();
  }

  void removeSong(Playlist pl, Song s) {
    pl.songPaths.remove(s.path);
    notifyListeners();
    _persist();
  }

  void reorder(Playlist pl, int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex -= 1;
    final item = pl.songPaths.removeAt(oldIndex);
    pl.songPaths.insert(newIndex, item);
    notifyListeners();
    _persist();
  }

  /// 一次性按某个字段重排整个歌单（歌单页的「按字段重排」）
  void reorderAll(Playlist pl, List<String> paths) {
    pl.songPaths
      ..clear()
      ..addAll(paths);
    _persist();
    notifyListeners();
  }

  void toggleFavorite(Song s) {
    if (!_favorites.remove(s.path)) _favorites.add(s.path);
    notifyListeners();
    _persist();
  }

  List<Song> get favoriteSongs =>
      _favorites.map(_library.songByPath).whereType<Song>().toList();
}
