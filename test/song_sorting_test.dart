import 'package:flutter_test/flutter_test.dart';
import 'package:still/core/sorting.dart';
import 'package:still/models/models.dart';

Song song({
  required String title,
  String artists = '未知艺术家',
  String album = '未知专辑',
  String albumArtist = '',
  int track = 0,
  int disc = 0,
  int? year,
  int seconds = 180,
  String path = '',
}) {
  final now = DateTime(2026, 1, 1);
  return Song(
    path: path.isEmpty ? '/music/$artists/$album/$title.flac' : path,
    title: title,
    artistsRaw: artists,
    album: album,
    albumArtist: albumArtist,
    trackNumber: track,
    discNumber: disc,
    year: year,
    duration: Duration(seconds: seconds),
    coverPath: null,
    dateAdded: now,
    dateModified: now,
  );
}

void main() {
  group('按艺术家排序：二级按专辑年份（旧 → 新）', () {
    final songs = [
      song(title: 'B2', artists: 'Beta', album: '2020 专辑', year: 2020, track: 2),
      song(title: 'B1', artists: 'Beta', album: '2020 专辑', year: 2020, track: 1),
      song(title: 'A-new', artists: 'Alpha', album: '新专', year: 2021),
      song(title: 'A-old', artists: 'Alpha', album: '旧专', year: 2005),
      song(title: 'A-mid', artists: 'Alpha', album: '中专', year: 2013),
    ];

    test('艺术家升序，同艺术家内专辑年份由旧到新，同专辑内按音轨号', () {
      final sorted = sortSongs(songs, const SortSpec(SortField.artist));
      expect(sorted.map((e) => e.title).toList(),
          ['A-old', 'A-mid', 'A-new', 'B1', 'B2']);
    });

    test('降序就是升序的严格逆序', () {
      final asc = sortSongs(songs, const SortSpec(SortField.artist));
      final desc =
          sortSongs(songs, const SortSpec(SortField.artist, SortOrder.desc));
      expect(desc.map((e) => e.title).toList(),
          asc.reversed.map((e) => e.title).toList());
    });

    test('albumYears 覆盖单曲缺失的年份', () {
      final noYear = [
        song(title: 'X', artists: 'Alpha', album: '后出的专辑'),
        song(title: 'Y', artists: 'Alpha', album: '先出的专辑'),
      ];
      final years = {
        noYear[0].albumKey: 2022,
        noYear[1].albumKey: 1999,
      };
      final sorted = sortSongs(noYear, const SortSpec(SortField.artist),
          albumYears: years);
      expect(sorted.map((e) => e.title).toList(), ['Y', 'X']);
    });

    test('年份缺失的专辑排在有年份的之后（按文本兜底而不是崩）', () {
      final mixed = [
        song(title: 'N', artists: 'Alpha', album: '无年份专辑'),
        song(title: 'O', artists: 'Alpha', album: '有年份专辑', year: 2001),
      ];
      final sorted = sortSongs(mixed, const SortSpec(SortField.artist));
      expect(sorted.first.title, 'O');
    });
  });

  group('其它排序字段', () {
    test('专辑排序内部按碟号 + 音轨号', () {
      final songs = [
        song(title: 'd2t1', album: '专辑', disc: 2, track: 1),
        song(title: 'd1t2', album: '专辑', disc: 1, track: 2),
        song(title: 'd1t1', album: '专辑', disc: 1, track: 1),
      ];
      final sorted = sortSongs(songs, const SortSpec(SortField.album));
      expect(sorted.map((e) => e.title).toList(), ['d1t1', 'd1t2', 'd2t1']);
    });

    test('时长 / 标题排序', () {
      final songs = [
        song(title: '长', seconds: 300),
        song(title: '短', seconds: 60),
      ];
      expect(sortSongs(songs, const SortSpec(SortField.duration)).first.title,
          '短');
      expect(
          sortSongs([song(title: 'b'), song(title: 'a')],
              const SortSpec(SortField.title)).first.title,
          'a');
    });

    test('排序不修改入参列表', () {
      final input = [song(title: 'b'), song(title: 'a')];
      final before = input.map((e) => e.title).toList();
      sortSongs(input, const SortSpec(SortField.title));
      expect(input.map((e) => e.title).toList(), before);
    });
  });

  group('艺术家拆分与专辑键', () {
    test('多艺术家按常见分隔符拆分', () {
      final s = song(title: 't', artists: 'Alan Walker / Iselin Solheim');
      expect(s.artists.length, 2);
      expect(s.primaryArtist, 'Alan Walker');
    });

    test('albumArtist 为空时用主艺术家组 albumKey', () {
      final a = song(title: '1', artists: 'A', album: '同名专辑');
      final b = song(title: '2', artists: 'B', album: '同名专辑');
      expect(a.albumKey == b.albumKey, isFalse);
    });

    test('同一 albumArtist 下同名专辑合并为一个 albumKey', () {
      final a = song(title: '1', artists: 'A', album: '专', albumArtist: 'VA');
      final b = song(title: '2', artists: 'B', album: '专', albumArtist: 'VA');
      expect(a.albumKey, b.albumKey);
    });
  });

  group('字母索引适用字段', () {
    test('只有文本型字段启用索引条', () {
      expect(usesAlphaIndex(SortField.title), isTrue);
      expect(usesAlphaIndex(SortField.artist), isTrue);
      expect(usesAlphaIndex(SortField.duration), isFalse);
      expect(usesAlphaIndex(SortField.year), isFalse);
    });
  });
}
