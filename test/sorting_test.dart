import 'package:flutter_test/flutter_test.dart';
import 'package:still/core/search.dart';
import 'package:still/core/sorting.dart';

void main() {
  group('groupKeyOf 拼音分组', () {
    test('英文取首字母并大写', () {
      expect(groupKeyOf('Faded'), 'F');
      expect(groupKeyOf('alan walker'), 'A');
    });

    test('中文按拼音首字母（曾经全部错落到 #）', () {
      const cases = {
        '阿': 'A',
        '爱': 'A',
        '错位时空': 'C',
        '孤雏': 'G',
        '花海': 'H',
        '林俊杰': 'L',
        '秒针': 'M',
        '晚风心里吹': 'W',
        '星辰大海': 'X',
        '只对你有感觉': 'Z',
      };
      cases.forEach((text, expected) {
        expect(groupKeyOf(text), expected, reason: '$text 应归入 $expected');
      });
    });

    test('数字与符号归入 #', () {
      expect(groupKeyOf('7 Years'), '#');
      expect(groupKeyOf('…'), '#');
      expect(groupKeyOf('   '), '#');
    });

    test('分组字母都在索引条字母表内', () {
      for (final t in ['阿', 'Faded', '错位时空', '7 Years']) {
        expect(alphaLetters.contains(groupKeyOf(t)), isTrue);
      }
    });
  });

  group('拼音搜索', () {
    test('全拼与首字母都能命中', () {
      expect(matchesPinyinSearch(['小星星'], 'xiaoxing'), isTrue);
      expect(matchesPinyinSearch(['小星星'], 'xxx'), isTrue);
      expect(matchesPinyinSearch(['小星星'], 'abc'), isFalse);
    });

    test('空关键字恒命中；原文直接包含也命中', () {
      expect(matchesPinyinSearch(['Faded'], ''), isTrue);
      expect(matchesPinyinSearch(['Faded', 'Alan Walker'], 'walk'), isTrue);
    });

    test('未收录在字表里的汉字仍可按声母命中', () {
      expect(searchPinyinInitial('雏'), 'c');
      expect(searchPinyinInitial('瑶'), 'y');
    });
  });

  group('SortSpec 编解码', () {
    test('round-trip', () {
      const spec = SortSpec(SortField.artist, SortOrder.desc);
      final decoded = SortSpec.decode(spec.encode());
      expect(decoded.field, SortField.artist);
      expect(decoded.order, SortOrder.desc);
    });

    test('非法输入回落到默认值', () {
      final decoded = SortSpec.decode('garbage');
      expect(decoded.field, SortField.title);
      expect(decoded.order, SortOrder.asc);
    });
  });
}
