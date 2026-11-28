import 'package:flutter_test/flutter_test.dart';
import 'package:still/services/lyrics_service.dart';
import 'package:still/ui/widgets/karaoke_text.dart';

Duration ms(int v) => Duration(milliseconds: v);

void main() {
  group('parseLrc 基本解析', () {
    test('时间戳按时间排序，毫秒精度 1/2/3 位都认', () {
      final lines = LyricsService.parseLrc('''
[ti:Demo]
[ar:Someone]
[00:05.5]第二行
[00:01.25]第一行
[00:10.125]第三行
''');
      expect(lines.map((e) => e.text).toList(), ['第一行', '第二行', '第三行']);
      expect(lines[0].time, ms(1250));
      expect(lines[1].time, ms(5500));
      expect(lines[2].time, ms(10125));
    });

    test('endTime 取下一行时间，最后一行为 null', () {
      final lines = LyricsService.parseLrc('[00:00.00]a\n[00:03.00]b\n');
      expect(lines.first.endTime, ms(3000));
      expect(lines.last.endTime, isNull);
    });

    test('一行多时间戳会展开成多行', () {
      final lines =
          LyricsService.parseLrc('[00:01.00][00:31.00][01:01.00]副歌\n');
      expect(lines.length, 3);
      expect(lines.map((e) => e.time).toList(), [ms(1000), ms(31000), ms(61000)]);
      expect(lines.every((e) => e.text == '副歌'), isTrue);
    });

    test('元数据标签不会被当成歌词', () {
      final lines = LyricsService.parseLrc('[al:Album]\n[by:me]\n[00:01.00]词\n');
      expect(lines.length, 1);
      expect(lines.single.text, '词');
    });

    test('没有任何时间戳 → 纯文本歌词，时间全为 0', () {
      final lines = LyricsService.parseLrc('第一句\n第二句\n\n第三句\n');
      expect(lines.length, 3);
      expect(lines.every((e) => e.time == Duration.zero), isTrue);
    });
  });

  group('翻译', () {
    test('同一时间戳的第二行视为翻译', () {
      final lines = LyricsService.parseLrc('[00:01.00]Hello\n[00:01.00]你好\n');
      expect(lines.length, 1);
      expect(lines.single.text, 'Hello');
      expect(lines.single.translation, '你好');
      expect(lines.single.hasTranslation, isTrue);
    });

    test('括号内行内翻译标记', () {
      final lines = LyricsService.parseLrc('[00:01.00]Hello（翻译：你好）\n');
      expect(lines.single.text, 'Hello');
      expect(lines.single.translation, '你好');
    });

    test('冒号式行内翻译标记', () {
      final lines = LyricsService.parseLrc('[00:01.00]Hello 翻译：你好\n');
      expect(lines.single.text, 'Hello');
      expect(lines.single.translation, '你好');
    });

    test('没有翻译时 hasTranslation 为 false', () {
      final lines = LyricsService.parseLrc('[00:01.00]Hello\n');
      expect(lines.single.hasTranslation, isFalse);
    });

    test('mergeTranslation 在 400ms 容差内贴合', () {
      final lines = LyricsService.parseLrc('[00:01.00]Hello\n[00:05.00]World\n');
      LyricsService.mergeTranslation(lines, {
        ms(1200): '你好', // 容差内
        ms(9000): '太远了', // 容差外
      });
      expect(lines[0].translation, '你好');
      expect(lines[1].translation, isNull);
    });
  });

  group('增强 LRC 逐字时间', () {
    test('逐字标记被拆成 words 且主文本去掉尖括号', () {
      final lines = LyricsService
          .parseLrc('[00:10.00]<00:10.00>你<00:10.40>好<00:11.00>呀\n[00:20.00]尾\n');
      final line = lines.first;
      expect(line.text, '你好呀');
      expect(line.words.map((w) => w.text).toList(), ['你', '好', '呀']);
      expect(line.words[0].time, ms(10000));
      expect(line.words[1].time, ms(10400));
      expect(line.words[1].endTime, ms(11000));
      // 最后一个字的结束时间回落到本行 endTime
      expect(line.words.last.endTime, ms(20000));
    });

    test('普通行的 words 为空', () {
      final lines = LyricsService.parseLrc('[00:01.00]普通一行\n');
      expect(lines.single.words, isEmpty);
    });
  });

  group('[offset:±ms] 标签', () {
    test('正数让歌词整体提前，行与逐字时间一起位移', () {
      final lines = LyricsService.parseLrc(
          '[offset:+500]\n[00:10.00]<00:10.00>你<00:10.40>好\n[00:20.00]尾\n');
      expect(lines[0].time, ms(9500));
      expect(lines[0].endTime, ms(19500));
      expect(lines[0].words[0].time, ms(9500));
      expect(lines[0].words[1].time, ms(9900));
      expect(lines[1].time, ms(19500));
    });

    test('负数让歌词延后', () {
      final lines = LyricsService.parseLrc('[offset:-800]\n[00:10.00]词\n');
      expect(lines.single.time, ms(10800));
    });

    test('位移不会把时间推成负数', () {
      final lines = LyricsService.parseLrc('[offset:+5000]\n[00:01.00]词\n');
      expect(lines.single.time, Duration.zero);
    });

    test('没有 offset 标签时时间保持原样', () {
      final lines = LyricsService.parseLrc('[00:10.00]词\n');
      expect(lines.single.time, ms(10000));
    });
  });

  group('译文去重（第九轮）', () {
    test('同一时间戳里重复的译文只保留一条', () {
      final lines = LyricsService.parseLrc(
          '[00:01.00]Begging you please don\'t go\n'
          '[00:01.00]心中乞求你不要离开\n'
          '[00:01.00]心中乞求你不要离开\n');
      expect(lines.single.translation, '心中乞求你不要离开');
    });

    test('与主文本相同的「译文」会被丢掉', () {
      final lines = LyricsService.parseLrc('[00:01.00]Hello\n[00:01.00]Hello\n');
      expect(lines.single.text, 'Hello');
      expect(lines.single.hasTranslation, isFalse);
    });

    test('不同的多条译文仍然保留并用空格连接', () {
      final lines = LyricsService.parseLrc(
          '[00:01.00]Hello\n[00:01.00]你好\n[00:01.00]こんにちは\n');
      expect(lines.single.translation, '你好 こんにちは');
    });

    test('外挂翻译覆盖行内翻译而不是追加', () {
      final lines = LyricsService.parseLrc('[00:01.00]Hello\n[00:01.00]旧译文\n');
      LyricsService.mergeTranslation(lines, {ms(1000): '新译文'});
      expect(lines.single.translation, '新译文');
    });

    test('外挂翻译与主文本相同则不覆盖', () {
      final lines = LyricsService.parseLrc('[00:01.00]Hello\n[00:01.00]你好\n');
      LyricsService.mergeTranslation(lines, {ms(1000): 'Hello'});
      expect(lines.single.translation, '你好');
    });
  });

  group('LyricLine 查询', () {
    test('逐字进度在词区间内线性推进', () {
      final line = LyricsService
          .parseLrc('[00:00.00]<00:00.00>ab<00:01.00>cd\n[00:02.00]x\n')
          .first;
      expect(line.words.length, 2);
      final w = line.words.first;
      expect(w.time, Duration.zero);
      expect(w.endTime, ms(1000));
    });
  });

  group('YRC / QRC 逐字歌词解析与 SPlayer 词间预热推进', () {
    test('网易云 YRC 行与逐字时间戳及头部 JSON 跳过', () {
      final lines = LyricsService.parseLrc('''
{"t":0,"c":[{"tx":"作词 : 测试"}]}
[10000,1500](10000,400,0)你(10400,500,0)好(10900,600,0)世界
[10000.00]Hello World
''');
      expect(lines.length, 1);
      final line = lines.single;
      expect(line.time, ms(10000));
      expect(line.endTime, ms(11500));
      expect(line.text, '你好世界');
      expect(line.words.map((w) => w.text).toList(), ['你', '好', '世界']);
      expect(line.words[0].time, ms(10000));
      expect(line.words[0].endTime, ms(10400));
      expect(line.words[2].time, ms(10900));
      expect(line.words[2].endTime, ms(11500));
    });

    test('QQ 音乐 QRC 行逐字解析', () {
      final lines = LyricsService.parseLrc(
        '[5000,1200]星(5000,300)光(5300,400)落(5700,500)\n',
      );
      expect(lines.length, 1);
      final line = lines.single;
      expect(line.time, ms(5000));
      expect(line.endTime, ms(6200));
      expect(line.text, '星光落');
      expect(line.words.length, 3);
      expect(line.words[1].text, '光');
      expect(line.words[1].time, ms(5300));
      expect(line.words[1].endTime, ms(5700));
    });

    test('computeWordSweepProgress 含 300ms 提前量与首词边界保护', () {
      // 行内第 2 个词 [10500..11000]，SPlayer 提前 300ms → 10200ms 起步
      final beforePreRoll = computeWordSweepProgress(
        preRoll: true,
        wordStartMs: 10500,
        wordEndMs: 11000,
        lineStartMs: 10000,
        currentMs: 10100,
      );
      final midPreRoll = computeWordSweepProgress(
        preRoll: true,
        wordStartMs: 10500,
        wordEndMs: 11000,
        lineStartMs: 10000,
        currentMs: 10300,
      );
      final done = computeWordSweepProgress(
        preRoll: true,
        wordStartMs: 10500,
        wordEndMs: 11000,
        lineStartMs: 10000,
        currentMs: 11000,
      );
      expect(beforePreRoll, 0.0);
      expect(midPreRoll, greaterThan(0.0));
      expect(done, 1.0);

      // 首词不会跨出 lineStartMs 提前启动
      final firstBeforeLine = computeWordSweepProgress(
        preRoll: true,
        wordStartMs: 10000,
        wordEndMs: 10400,
        lineStartMs: 10000,
        currentMs: 9960,
      );
      expect(firstBeforeLine, 0.0);
    });
  });
}
