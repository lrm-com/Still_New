import 'package:characters/characters.dart';

/// 拼音搜索：移植自原项目 `getPinyinSearchVariants` / `matchesPinyinSearch`。
///
/// 支持三种命中方式（任一命中即可）：
/// 1. 原文（去重音、小写）包含关键字   —— "star" 命中 "Starlight"
/// 2. 全拼包含关键字                  —— "xiaoxing" 命中 "小星星"
/// 3. 首字母缩写包含关键字             —— "xxx" 命中 "小星星"

/// 常用汉字 → 全拼（合并了原项目 PINYIN_CHAR_MAP + SEARCH_PINYIN_CHAR_MAP）
const Map<String, String> kPinyinCharMap = {
  '啊': 'a', '阿': 'a', '爱': 'ai', '艾': 'ai', '安': 'an', '暗': 'an', '八': 'ba', '把': 'ba',
  '爸': 'ba', '白': 'bai', '百': 'bai', '半': 'ban', '北': 'bei', '悲': 'bei', '别': 'bie', '不': 'bu',
  '擦': 'ca', '蔡': 'cai', '参': 'can', '曾': 'ceng', '茶': 'cha', '唱': 'chang', '长': 'chang', '超': 'chao',
  '辰': 'chen', '陈': 'chen', '城': 'cheng', '成': 'cheng', '吃': 'chi', '冲': 'chong', '出': 'chu', '春': 'chun',
  '错': 'cuo', '大': 'da', '丹': 'dan', '当': 'dang', '到': 'dao', '德': 'de', '的': 'de', '灯': 'deng',
  '邓': 'deng', '低': 'di', '地': 'di', '点': 'dian', '东': 'dong', '冬': 'dong', '都': 'dou', '独': 'du',
  '短': 'duan', '额': 'e', '恩': 'en', '儿': 'er', '尔': 'er', '发': 'fa', '凡': 'fan', '方': 'fang',
  '菲': 'fei', '飞': 'fei', '风': 'feng', '佛': 'fo', '馥': 'fu', '该': 'gai', '干': 'gan', '高': 'gao',
  '哥': 'ge', '格': 'ge', '歌': 'ge', '给': 'gei', '更': 'geng', '孤': 'gu', '光': 'guang', '国': 'guo',
  '哈': 'ha', '海': 'hai', '韩': 'han', '好': 'hao', '浩': 'hao', '和': 'he', '黑': 'hei', '红': 'hong',
  '华': 'hua', '花': 'hua', '坏': 'huai', '欢': 'huan', '黄': 'huang', '会': 'hui', '回': 'hui', '火': 'huo',
  '击': 'ji', '季': 'ji', '记': 'ji', '佳': 'jia', '家': 'jia', '间': 'jian', '杰': 'jie', '界': 'jie',
  '近': 'jin', '金': 'jin', '敬': 'jing', '静': 'jing', '九': 'jiu', '就': 'jiu', '旧': 'jiu', '俊': 'jun',
  '咖': 'ka', '开': 'kai', '看': 'kan', '珂': 'ke', '空': 'kong', '哭': 'ku', '来': 'lai', '兰': 'lan',
  '蓝': 'lan', '丽': 'li', '李': 'li', '梨': 'li', '离': 'li', '里': 'li', '亮': 'liang', '靓': 'liang',
  '林': 'lin', '刘': 'liu', '龙': 'long', '路': 'lu', '伦': 'lun', '绿': 'lv', '妈': 'ma', '慢': 'man',
  '毛': 'mao', '猫': 'mao', '没': 'mei', '美': 'mei', '们': 'men', '梦': 'meng', '秒': 'miao', '明': 'ming',
  '末': 'mo', '拿': 'na', '南': 'nan', '你': 'ni', '年': 'nian', '鸟': 'niao', '哦': 'o', '噢': 'o',
  '啪': 'pa', '怕': 'pa', '朋': 'peng', '平': 'ping', '七': 'qi', '期': 'qi', '棋': 'qi', '千': 'qian',
  '强': 'qiang', '青': 'qing', '秋': 'qiu', '去': 'qu', '曲': 'qu', '然': 'ran', '人': 'ren', '日': 'ri',
  '荣': 'rong', '如': 'ru', '茹': 'ru', '撒': 'sa', '三': 'san', '山': 'shan', '上': 'shang', '伤': 'shang',
  '少': 'shao', '深': 'shen', '声': 'sheng', '生': 'sheng', '世': 'shi', '时': 'shi', '是': 'shi', '手': 'shou',
  '水': 'shui', '孙': 'sun', '他': 'ta', '塌': 'ta', '她': 'ta', '它': 'ta', '腾': 'teng', '天': 'tian',
  '田': 'tian', '听': 'ting', '同': 'tong', '挖': 'wa', '晚': 'wan', '王': 'wang', '位': 'wei', '我': 'wo',
  '五': 'wu', '舞': 'wu', '喜': 'xi', '希': 'xi', '昔': 'xi', '西': 'xi', '下': 'xia', '夏': 'xia',
  '仙': 'xian', '想': 'xiang', '小': 'xiao', '笑': 'xiao', '萧': 'xiao', '信': 'xin', '心': 'xin', '星': 'xing',
  '徐': 'xu', '许': 'xu', '学': 'xue', '薛': 'xue', '雪': 'xue', '迅': 'xun', '压': 'ya', '雅': 'ya',
  '鸭': 'ya', '燕': 'yan', '眼': 'yan', '言': 'yan', '颜': 'yan', '杨': 'yang', '样': 'yang', '要': 'yao',
  '也': 'ye', '夜': 'ye', '一': 'yi', '依': 'yi', '奕': 'yi', '怡': 'yi', '易': 'yi', '银': 'yin',
  '音': 'yin', '莹': 'ying', '颖': 'ying', '永': 'yong', '又': 'you', '友': 'you', '有': 'you', '由': 'you',
  '与': 'yu', '雨': 'yu', '鱼': 'yu', '远': 'yuan', '乐': 'yue', '月': 'yue', '粤': 'yue', '云': 'yun',
  '芸': 'yun', '匝': 'za', '再': 'zai', '在': 'zai', '站': 'zhan', '张': 'zhang', '赵': 'zhao', '甄': 'zhen',
  '针': 'zhen', '郑': 'zheng', '之': 'zhi', '只': 'zhi', '中': 'zhong', '周': 'zhou', '姿': 'zi', '子': 'zi',
  '紫': 'zi', '自': 'zi', '走': 'zou', '祖': 'zu', '最': 'zui',
};

/// 声母边界表（搜索用，含更细的 c/e/g/l 边界）
const List<List<String>> kSearchPinyinBoundaries = [
  ['a', '阿'], ['b', '芭'], ['c', '擦'], ['d', '搭'], ['e', '蛾'], ['f', '发'],
  ['g', '噶'], ['h', '哈'], ['j', '击'], ['k', '喀'], ['l', '拉'], ['m', '妈'],
  ['n', '拿'], ['o', '哦'], ['p', '啪'], ['q', '期'], ['r', '然'], ['s', '撒'],
  ['t', '塌'], ['w', '挖'], ['x', '昔'], ['y', '压'], ['z', '匝'],
];

final RegExp _cjk = RegExp(r'[\u3400-\u9fff\uf900-\ufaff]');
final RegExp _diacritics = RegExp(r'[\u0300-\u036f]');
final RegExp _alnum = RegExp(r'[a-z0-9]');

bool containsCjk(String s) => _cjk.hasMatch(s);

/// 去重音 + 去首尾空格 + 小写
String normalizeSearchText(String text) =>
    text.trim().replaceAll(_diacritics, '').toLowerCase();

/// 单个汉字的声母（搜索用，小写）
String searchPinyinInitial(String char) {
  var initial = '';
  for (final pair in kSearchPinyinBoundaries) {
    if (char.compareTo(pair[1]) >= 0) initial = pair[0];
  }
  return initial.isEmpty ? '#' : initial;
}

/// 返回 [原文, 全拼, 首字母] 三种可搜索变体
List<String> pinyinSearchVariants(String text) {
  final normalized = normalizeSearchText(text);
  final pinyin = StringBuffer();
  final initials = StringBuffer();

  for (final char in text.characters) {
    final mapped = kPinyinCharMap[char];
    if (mapped != null) {
      pinyin.write(mapped);
      initials.write(mapped[0]);
    } else if (containsCjk(char)) {
      final initial = searchPinyinInitial(char);
      pinyin.write(initial);
      initials.write(initial);
    } else {
      final n = normalizeSearchText(char);
      pinyin.write(n);
      if (_alnum.hasMatch(n)) initials.write(n);
    }
  }
  return [normalized, pinyin.toString(), initials.toString()]
      .where((e) => e.isNotEmpty)
      .toList();
}

/// 任一字段命中关键字（空关键字恒为 true）
bool matchesPinyinSearch(List<Object?> fields, String rawKeyword) {
  final keyword = normalizeSearchText(rawKeyword);
  if (keyword.isEmpty) return true;
  final compactKeyword = keyword.replaceAll(RegExp(r'\s+'), '');
  final haystack =
      fields.expand((f) => pinyinSearchVariants('${f ?? ''}')).join(' ');
  final compactHaystack = haystack.replaceAll(RegExp(r'\s+'), '');
  return haystack.contains(keyword) ||
      (compactKeyword.isNotEmpty && compactHaystack.contains(compactKeyword));
}
