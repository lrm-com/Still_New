import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:still/services/audio_probe.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('still_audio_probe_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('探测 FLAC STREAMINFO（96kHz / 24bit / 立体声 / 无损 / VorbisComment）', () {
    // 构造合法的最小 FLAC 文件：'fLaC' + STREAMINFO block (type 0, len 34) + VORBIS_COMMENT block (last=1, type 4, len 4)
    final bytes = BytesBuilder();
    bytes.add('fLaC'.codeUnits);

    // Block 0: STREAMINFO (not last: 0x00, length: 34)
    bytes.add([0x00, 0x00, 0x00, 34]);
    final si = Uint8List(34);
    final bd = ByteData.sublistView(si);
    bd.setUint16(0, 4096); // min block
    bd.setUint16(2, 4096); // max block
    // sampleRate = 96000 (0x17700), channels = 2 (ch-1 = 1), bps = 24 (bps-1 = 23 = 0x17), totalSamples = 960000 (10s)
    final sr = 96000;
    final chMinus1 = 1;
    final bpsMinus1 = 23;
    final totalSamples = 960000;
    si[10] = (sr >> 12) & 0xFF;
    si[11] = (sr >> 4) & 0xFF;
    si[12] = ((sr & 0x0F) << 4) | ((chMinus1 & 0x07) << 1) | ((bpsMinus1 >> 4) & 0x01);
    si[13] = ((bpsMinus1 & 0x0F) << 4) | ((totalSamples >> 32) & 0x0F);
    bd.setUint32(14, totalSamples & 0xFFFFFFFF);
    bytes.add(si);

    // Block 1: VORBIS_COMMENT (last=1 -> 0x84, len=4)
    bytes.add([0x84, 0x00, 0x00, 0x04, 0, 0, 0, 0]);
    // 填充模拟压缩音频帧载荷（约 180 KB -> ~144 kbps）
    bytes.add(Uint8List(180000));

    final f = File(p.join(tempDir.path, 'sample.flac'))
      ..writeAsBytesSync(bytes.toBytes());
    final r = AudioProbe.probe(f);

    expect(r.container, 'FLAC');
    expect(r.codec, 'FLAC');
    expect(r.sampleRate, 96000);
    expect(r.channels, 2);
    expect(r.bitsPerSample, 24);
    expect(r.lossless, isTrue);
    expect(r.durationMs, 10000);
    expect(r.bitrate, closeTo(144000, 1000));
    expect(r.tagTypes, contains('VorbisComment'));
  });

  test('探测 WAV PCM（44.1kHz / 16bit / 立体声 / 1411.2kbps）', () {
    final dataLen = 44100 * 4 * 2; // 2 秒立体声 16-bit PCM
    final buf = Uint8List(44 + dataLen);
    final bd = ByteData.sublistView(buf);
    buf.setRange(0, 4, 'RIFF'.codeUnits);
    bd.setUint32(4, 36 + dataLen, Endian.little);
    buf.setRange(8, 12, 'WAVE'.codeUnits);
    buf.setRange(12, 16, 'fmt '.codeUnits);
    bd.setUint32(16, 16, Endian.little);
    bd.setUint16(20, 1, Endian.little); // PCM
    bd.setUint16(22, 2, Endian.little); // 2 channels
    bd.setUint32(24, 44100, Endian.little);
    bd.setUint32(28, 176400, Endian.little);
    bd.setUint16(32, 4, Endian.little);
    bd.setUint16(34, 16, Endian.little); // 16-bit
    buf.setRange(36, 40, 'data'.codeUnits);
    bd.setUint32(40, dataLen, Endian.little);

    final f = File(p.join(tempDir.path, 'pcm.wav'))..writeAsBytesSync(buf);
    final r = AudioProbe.probe(f);

    expect(r.container, 'WAV');
    expect(r.codec, 'PCM');
    expect(r.sampleRate, 44100);
    expect(r.channels, 2);
    expect(r.bitsPerSample, 16);
    expect(r.lossless, isTrue);
    expect(r.durationMs, 2000);
    expect(r.bitrate, 1411200);
  });

  test('探测 MP3 ID3v2.4 + CBR 320kbps 帧头', () {
    final bytes = BytesBuilder();
    // ID3v2.4 空头 (10 bytes, synchsafe size = 0)
    bytes.add(['I'.codeUnitAt(0), 'D'.codeUnitAt(0), '3'.codeUnitAt(0), 4, 0, 0, 0, 0, 0, 0]);
    // MPEG1 Layer III, 320kbps (index 14 = 0xE), 44100Hz (index 0), Stereo (mode 0)
    // Frame size = floor(144 * 320000 / 44100) = 1044 bytes; 写两帧以通过双帧同步校验
    for (var i = 0; i < 20; i++) {
      final frame = Uint8List(1044);
      frame[0] = 0xFF;
      frame[1] = 0xFB; // MPEG1, Layer 3, no CRC
      frame[2] = 0xE0; // 320 kbps, 44100 Hz, no padding
      frame[3] = 0x00; // Stereo
      bytes.add(frame);
    }

    final f = File(p.join(tempDir.path, 'cbr320.mp3'))
      ..writeAsBytesSync(bytes.toBytes());
    final r = AudioProbe.probe(f);

    expect(r.container, 'MPEG');
    expect(r.codec, 'MP3');
    expect(r.sampleRate, 44100);
    expect(r.channels, 2);
    expect(r.bitsPerSample, 0);
    expect(r.lossless, isFalse);
    expect(r.bitrate, 320000);
    expect(r.tagTypes, contains('ID3v2.4'));
  });
}
