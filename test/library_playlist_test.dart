import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:still/models/models.dart';
import 'package:still/services/library_service.dart';
import 'package:still/services/playlist_service.dart';

/// 把 path_provider 指到临时目录，避免测试写到真实用户目录
class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

Song song({
  required String path,
  required String title,
  String artists = 'Alpha',
  String album = '专辑一',
  String albumArtist = '',
  int track = 1,
  int? year = 2010,
  String? cover,
}) {
  final now = DateTime(2026, 1, 1);
  return Song(
    path: path,
    title: title,
    artistsRaw: artists,
    album: album,
    albumArtist: albumArtist,
    trackNumber: track,
    discNumber: 1,
    year: year,
    duration: const Duration(minutes: 3),
    coverPath: cover,
    dateAdded: now,
    dateModified: now,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late Directory musicA;
  late Directory musicB;

  Future<LibraryService> bootLibrary(List<Song> songs,
      {List<String> folders = const []}) async {
    final dataDir = Directory(p.join(tmp.path, 'Still'))
      ..createSync(recursive: true);
    File(p.join(dataDir.path, 'library.json')).writeAsStringSync(jsonEncode({
      'folders': folders,
      'songs': songs.map((e) => e.toJson()).toList(),
    }));
    final lib = LibraryService();
    await lib.init();
    return lib;
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('still_test_');
    musicA = Directory(p.join(tmp.path, 'music', 'rock'))
      ..createSync(recursive: true);
    musicB = Directory(p.join(tmp.path, 'music', 'pop'))
      ..createSync(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('LibraryService 索引', () {
    test('从 library.json 恢复歌曲，并建出专辑 / 艺术家索引', () async {
      final lib = await bootLibrary([
        song(path: p.join(musicA.path, 'a1.mp3'), title: 'A1', track: 1),
        song(path: p.join(musicA.path, 'a2.mp3'), title: 'A2', track: 2),
        song(
            path: p.join(musicB.path, 'b1.mp3'),
            title: 'B1',
            artists: 'Beta',
            album: '专辑二',
            year: 1999),
      ]);

      expect(lib.songCount, 3);
      expect(lib.albums.length, 2);
      expect(lib.artists.length, 2);
      expect(lib.ready, isTrue);

      final albumOne =
          lib.albums.firstWhere((a) => a.name == '专辑一');
      expect(albumOne.songs.length, 2);
      expect(albumOne.year, 2010);
      expect(lib.artistByName('Beta')!.songs.single.title, 'B1');
    });

    test('albumYears 映射供「艺术家」二级排序使用', () async {
      final lib = await bootLibrary([
        song(path: p.join(musicA.path, 'a1.mp3'), title: 'A1'),
        song(
            path: p.join(musicB.path, 'b1.mp3'),
            title: 'B1',
            album: '专辑二',
            year: 1999),
      ]);
      final years = lib.albumYears;
      expect(years.length, 2);
      expect(years.values.toList()..sort(), [1999, 2010]);
    });

    test('专辑年份取组内最早的一年', () async {
      final lib = await bootLibrary([
        song(path: p.join(musicA.path, 'a1.mp3'), title: 'A1', year: 2015),
        song(path: p.join(musicA.path, 'a2.mp3'), title: 'A2', year: 2011),
      ]);
      expect(lib.albums.single.year, 2011);
    });

    test('文件夹树按目录层级建出来', () async {
      final lib = await bootLibrary(
        [
          song(path: p.join(musicA.path, 'a1.mp3'), title: 'A1'),
          song(path: p.join(musicB.path, 'b1.mp3'), title: 'B1'),
        ],
        folders: [p.join(tmp.path, 'music')],
      );
      expect(lib.folderRoots.length, 1);
      final root = lib.folderRoots.single;
      expect(root.children.map((e) => e.name).toList()..sort(),
          ['pop', 'rock']);
    });

    test('markUnreadable 把歌曲移出可用列表，recheck 后恢复', () async {
      final path = p.join(musicA.path, 'a1.mp3');
      File(path).writeAsStringSync('x'); // 文件真实存在，便于 recheck 恢复
      final lib = await bootLibrary([song(path: path, title: 'A1')]);

      await lib.markUnreadable(path);
      expect(lib.songs, isEmpty);
      expect(lib.unreadableSongs.single.title, 'A1');
      expect(lib.allSongs.length, 1);

      await lib.recheckUnreadable();
      expect(lib.unreadableSongs, isEmpty);
      expect(lib.songs.length, 1);
    });

    test('forget 从库里移除但不删磁盘文件', () async {
      final path = p.join(musicA.path, 'a1.mp3');
      File(path).writeAsStringSync('x');
      final lib = await bootLibrary([song(path: path, title: 'A1')]);

      await lib.forget([path]);
      expect(lib.songCount, 0);
      expect(lib.albums, isEmpty);
      expect(File(path).existsSync(), isTrue);
    });

    test('索引变化会落盘，重启后仍然一致', () async {
      final path = p.join(musicA.path, 'a1.mp3');
      final lib = await bootLibrary([
        song(path: path, title: 'A1'),
        song(path: p.join(musicA.path, 'a2.mp3'), title: 'A2', track: 2),
      ]);
      await lib.forget([path]);

      final again = LibraryService();
      await again.init();
      expect(again.songCount, 1);
      expect(again.songs.single.title, 'A2');
    });
  });

  group('PlaylistService', () {
    late LibraryService lib;
    late PlaylistService pls;
    late Song s1;
    late Song s2;

    setUp(() async {
      s1 = song(path: p.join(musicA.path, 'a1.mp3'), title: 'A1');
      s2 = song(
          path: p.join(musicB.path, 'b1.mp3'),
          title: 'B1',
          cover: p.join(tmp.path, 'cover.jpg'));
      lib = await bootLibrary([s1, s2]);
      pls = PlaylistService(lib);
      await pls.init();
    });

    test('新建歌单并解析出歌曲对象', () async {
      final pl = pls.create('我的歌单', songs: [s1]);
      expect(pls.playlists.length, 1);
      expect(pl.name, '我的歌单');
      expect(pls.songsOf(pl).single.title, 'A1');
    });

    test('添加歌曲去重，不会出现同一首两次', () async {
      final pl = pls.create('去重');
      pls.addSongs(pl, [s1, s2]);
      pls.addSongs(pl, [s1]);
      expect(pl.songPaths.length, 2);
    });

    test('移除歌曲 / 重命名 / 删除歌单', () async {
      final pl = pls.create('临时', songs: [s1, s2]);
      pls.removeSong(pl, s1);
      expect(pls.songsOf(pl).single.title, 'B1');

      pls.rename(pl, '改名了');
      expect(pls.playlists.single.name, '改名了');

      pls.remove(pl);
      expect(pls.playlists, isEmpty);
    });

    test('拖拽排序按 ReorderableListView 的下标语义', () async {
      final pl = pls.create('排序', songs: [s1, s2]);
      pls.reorder(pl, 0, 2); // 把第一首拖到末尾
      expect(pls.songsOf(pl).map((e) => e.title).toList(), ['B1', 'A1']);
    });

    test('封面回落到第一首有封面的歌', () async {
      final pl = pls.create('封面', songs: [s1, s2]);
      expect(pls.coverOf(pl), s2.coverPath);
    });

    test('库里没有的路径在 songsOf 里被安静跳过', () async {
      final pl = pls.create('含失效项', songs: [s1]);
      pl.songPaths.add('/not/in/library.mp3');
      expect(pls.songsOf(pl).length, 1);
    });

    test('收藏开关与收藏列表', () async {
      pls.toggleFavorite(s1);
      expect(pls.isFavorite(s1), isTrue);
      expect(pls.favoriteSongs.single.title, 'A1');
      pls.toggleFavorite(s1);
      expect(pls.isFavorite(s1), isFalse);
      expect(pls.favoriteSongs, isEmpty);
    });

    test('歌单与收藏会持久化，重启后读回', () async {
      final pl = pls.create('持久化', songs: [s1]);
      pls.addSongs(pl, [s2]);
      pls.toggleFavorite(s2);
      // 等一拍，让 _persist 的异步写入完成
      await Future<void>.delayed(const Duration(milliseconds: 120));

      final again = PlaylistService(lib);
      await again.init();
      expect(again.playlists.single.name, '持久化');
      expect(again.playlists.single.songPaths.length, 2);
      expect(again.favorites.contains(s2.path), isTrue);
    });
  });
}
