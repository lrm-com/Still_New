import '../models/models.dart';

/// 排序字段（与原项目 SortKey 对齐）
enum SortField {
  title('标题'),
  artist('艺术家'),
  album('专辑'),
  year('年份'),
  duration('时长'),
  folder('文件夹'),
  fileName('文件名'),
  modifiedAt('修改时间'),
  fileSize('文件大小'),
  dateAdded('添加时间'),
  trackNumber('音轨号');

  const SortField(this.label);
  final String label;
}

enum SortOrder { asc, desc }

class SortSpec {
  const SortSpec(this.field, [this.order = SortOrder.asc]);
  final SortField field;
  final SortOrder order;

  SortSpec copyWith({SortField? field, SortOrder? order}) =>
      SortSpec(field ?? this.field, order ?? this.order);

  String encode() => '${field.name}:${order.name}';

  static SortSpec decode(String? raw,
      [SortSpec fallback = const SortSpec(SortField.title)]) {
    if (raw == null || !raw.contains(':')) return fallback;
    final parts = raw.split(':');
    final f = SortField.values.where((e) => e.name == parts[0]);
    final o = SortOrder.values.where((e) => e.name == parts[1]);
    if (f.isEmpty || o.isEmpty) return fallback;
    return SortSpec(f.first, o.first);
  }
}

/// ---------------------------------------------------------------------------
/// 拼音首字母（移植自原项目的 PINYIN_BOUNDARIES）
/// ---------------------------------------------------------------------------
const _pinyinBoundaries = <List<String>>[
  ['A', '阿'], ['B', '芭'], ['C', '嚓'], ['D', '搭'], ['E', '婀'], ['F', '发'],
  ['G', '旮'], ['H', '哈'], ['J', '击'], ['K', '喀'], ['L', '垃'], ['M', '妈'],
  ['N', '拿'], ['O', '噢'], ['P', '啪'], ['Q', '期'], ['R', '然'], ['S', '撒'],
  ['T', '塌'], ['W', '挖'], ['X', '昔'], ['Y', '压'], ['Z', '匝'],
];

const alphaLetters = <String>[
  '#', 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M',
  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z',
];

/// 取首字母分组（英文直接取首字母，中文按 GB 拼音边界表归类）
String groupKeyOf(String text) {
  final t = text.trim();
  if (t.isEmpty) return '#';
  final c = t[0];
  final upper = c.toUpperCase();
  if (RegExp(r'[A-Z]').hasMatch(upper)) return upper;
  final code = c.codeUnitAt(0);
  if (code < 0x4E00 || code > 0x9FFF) return '#';
  var letter = '#';
  for (final pair in _pinyinBoundaries) {
    if (c.compareTo(pair[1]) >= 0) {
      letter = pair[0];
    } else {
      break;
    }
  }
  return letter;
}

/// 文本比较：先按分组字母（拼音近似），再按码位，保证中英混排稳定
int compareText(String a, String b) {
  final ga = groupKeyOf(a), gb = groupKeyOf(b);
  if (ga != gb) {
    if (ga == '#') return 1;
    if (gb == '#') return -1;
    return ga.compareTo(gb);
  }
  final r = a.toLowerCase().compareTo(b.toLowerCase());
  return r != 0 ? r : a.compareTo(b);
}

int _cmpNullableInt(int? a, int? b) {
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  return a.compareTo(b);
}

int _cmpInAlbum(Song a, Song b) {
  final d = a.discNumber.compareTo(b.discNumber);
  if (d != 0) return d;
  final t = a.trackNumber.compareTo(b.trackNumber);
  if (t != 0) return t;
  return compareText(a.title, b.title);
}

/// 歌曲排序。
///
/// 「艺术家」排序的二级排序为 **专辑年份（旧 → 新）** → 专辑名 → 光盘 → 音轨号。
List<Song> sortSongs(
  List<Song> input,
  SortSpec spec, {
  Map<String, int?>? albumYears,
}) {
  final list = [...input];
  int cmp(Song a, Song b) {
    switch (spec.field) {
      case SortField.title:
        return compareText(a.title, b.title);
      case SortField.album:
        final r = compareText(a.album, b.album);
        return r != 0 ? r : _cmpInAlbum(a, b);
      case SortField.year:
        final r = _cmpNullableInt(a.year, b.year);
        return r != 0 ? r : compareText(a.album, b.album);
      case SortField.duration:
        return a.duration.compareTo(b.duration);
      case SortField.folder:
        final r = compareText(a.dirPath, b.dirPath);
        return r != 0 ? r : compareText(a.fileName, b.fileName);
      case SortField.fileName:
        return compareText(a.fileName, b.fileName);
      case SortField.modifiedAt:
        return a.dateModified.compareTo(b.dateModified);
      case SortField.fileSize:
        return a.fileSize.compareTo(b.fileSize);
      case SortField.dateAdded:
        return a.dateAdded.compareTo(b.dateAdded);
      case SortField.trackNumber:
        return _cmpInAlbum(a, b);
      case SortField.artist:
        final r = compareText(a.primaryArtist, b.primaryArtist);
        if (r != 0) return r;
        final ya = albumYears?[a.albumKey] ?? a.year;
        final yb = albumYears?[b.albumKey] ?? b.year;
        final ry = _cmpNullableInt(ya, yb); // 专辑年份 旧 → 新
        if (ry != 0) return ry;
        final ra = compareText(a.album, b.album);
        if (ra != 0) return ra;
        return _cmpInAlbum(a, b);
    }
  }

  list.sort((a, b) {
    final r = cmp(a, b);
    final v = r != 0 ? r : compareText(a.title, b.title);
    return spec.order == SortOrder.asc ? v : -v;
  });
  return list;
}

List<Album> sortAlbums(List<Album> input, SortSpec spec) {
  final list = [...input];
  int cmp(Album a, Album b) {
    switch (spec.field) {
      case SortField.year:
        final r = _cmpNullableInt(a.year, b.year);
        return r != 0 ? r : compareText(a.name, b.name);
      case SortField.artist:
        final r = compareText(a.albumArtist, b.albumArtist);
        return r != 0 ? r : _cmpNullableInt(a.year, b.year);
      case SortField.duration:
        return a.duration.compareTo(b.duration);
      default:
        return compareText(a.name, b.name);
    }
  }

  list.sort((a, b) {
    final v = cmp(a, b);
    return spec.order == SortOrder.asc ? v : -v;
  });
  return list;
}

List<Artist> sortArtists(List<Artist> input, SortSpec spec) {
  final list = [...input];
  list.sort((a, b) {
    int v;
    switch (spec.field) {
      case SortField.duration:
        v = a.songs.length.compareTo(b.songs.length);
        break;
      case SortField.year:
        v = a.latestYear.compareTo(b.latestYear);
        break;
      default:
        v = compareText(a.name, b.name);
    }
    if (v == 0) v = compareText(a.name, b.name);
    return spec.order == SortOrder.asc ? v : -v;
  });
  return list;
}

/// 该排序字段是否按字母分组（用于 A–Z 快速索引条）
bool usesAlphaIndex(SortField field) =>
    field == SortField.title || field == SortField.artist ||
    field == SortField.album || field == SortField.fileName;

/// 列表分组标签（移植自原项目 getTrackAlphaText / getTrackSectionLabel）：
/// * 艺术家 / 专辑 / 文件夹 / 文件名 排序 → 对应文本的拼音首字母
/// * 年份排序 → 年份本身
/// * 时长 / 大小 / 修改时间 / 加入时间 排序 → 不分组
String? sectionLabelOf(Song song, SortField field) {
  switch (field) {
    case SortField.year:
      return song.year?.toString() ?? '-';
    case SortField.duration:
    case SortField.fileSize:
    case SortField.modifiedAt:
    case SortField.dateAdded:
      return null;
    case SortField.artist:
      return groupKeyOf(song.artistsRaw.isEmpty ? song.title : song.artistsRaw);
    case SortField.album:
      return groupKeyOf(song.album.isEmpty ? song.title : song.album);
    case SortField.folder:
      return groupKeyOf(song.dirPath.isEmpty ? song.title : song.dirPath);
    case SortField.fileName:
      return groupKeyOf(song.fileName);
    default:
      return groupKeyOf(song.title);
  }
}
