import 'package:flutter_test/flutter_test.dart';
import 'package:still/audio/audio_engine.dart';

void main() {
  group('EQ 预设表', () {
    test('每个预设的频段数与 kEqBands 一致', () {
      expect(kEqBands.length, 10);
      for (final e in kEqPresets.entries) {
        expect(e.value.length, kEqBands.length, reason: '预设「${e.key}」频段数不对');
      }
    });

    test('预设增益都在 ±12 dB 滑杆范围内', () {
      for (final e in kEqPresets.entries) {
        for (final g in e.value) {
          expect(g, inInclusiveRange(-12, 12), reason: '预设「${e.key}」超出范围');
        }
      }
    });

    test('存在「关闭」预设且全为 0', () {
      expect(kEqPresets.containsKey('关闭'), isTrue);
      expect(kEqPresets['关闭']!.every((g) => g == 0), isTrue);
    });

    test('中心频率单调递增，覆盖 31Hz–16kHz', () {
      for (var i = 1; i < kEqBands.length; i++) {
        expect(kEqBands[i] > kEqBands[i - 1], isTrue);
      }
      expect(kEqBands.first, 31);
      expect(kEqBands.last, 16000);
    });
  });

  group('mpv 滤镜链生成', () {
    test('关闭 EQ → 空链', () {
      expect(
          buildMpvAudioFilterChain(
              enabled: false, gains: List.filled(10, 6), preamp: 3),
          '');
    });

    test('全零增益且无前置增益 → 空链（不白挂滤镜）', () {
      expect(
          buildMpvAudioFilterChain(
              enabled: true, gains: List.filled(10, 0), preamp: 0),
          '');
    });

    test('单个频段 → 左右声道各一条 anequalizer', () {
      final gains = List.filled(10, 0.0)..[0] = 6;
      final chain =
          buildMpvAudioFilterChain(enabled: true, gains: gains, preamp: 0);
      expect(chain.startsWith('lavfi=[anequalizer='), isTrue);
      expect('c0 f=31 w=30 g=6.00 t=0'.allMatches(chain).length, 1);
      expect(chain.contains('c1 f=31 w=30 g=6.00 t=0'), isTrue);
      expect(chain.contains('volume='), isFalse);
    });

    test('带宽为 0.7×中心频率，下限 30Hz', () {
      final gains = List.filled(10, 0.0)..[5] = -3; // 1000Hz
      final chain =
          buildMpvAudioFilterChain(enabled: true, gains: gains, preamp: 0);
      expect(chain.contains('f=1000 w=700 g=-3.00'), isTrue);
    });

    test('前置增益单独挂 volume 并用逗号接在后面', () {
      final gains = List.filled(10, 0.0)..[1] = 2;
      final chain =
          buildMpvAudioFilterChain(enabled: true, gains: gains, preamp: -2.5);
      expect(chain.split(',').length, 2);
      expect(chain.endsWith('lavfi=[volume=-2.50dB]'), isTrue);
    });

    test('只有前置增益时也生效', () {
      final chain = buildMpvAudioFilterChain(
          enabled: true, gains: List.filled(10, 0), preamp: 4);
      expect(chain, 'lavfi=[volume=4.00dB]');
    });

    test('增益列表短于频段数不会越界', () {
      final chain =
          buildMpvAudioFilterChain(enabled: true, gains: [3, 3], preamp: 0);
      expect(chain.contains('f=31'), isTrue);
      expect(chain.contains('f=16000'), isFalse);
    });
  });
}
