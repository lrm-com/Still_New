import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// 纯 Dart 二进制音频流与标签探测器。
///
/// 弥补 `audio_metadata_reader` 不暴露位深（bitsPerSample）、声道数（channels）、
/// 无损标记（lossless）、容器/编码（container/codec）、标签类型（tagTypes），
/// 以及在 WAV / AIFF / ALAC / M4A / AAC / APE / DSF / VBR MP3 上缺失码率或采样率的问题。
/// 全程使用 [RandomAccessFile] 按块读取头尾几 KB，无需将整首无损音频读入内存。
///
/// 每次修改解析逻辑时递增 [kAudioProbeVersion]，旧音乐库会按需回填。
const int kAudioProbeVersion = 2;

class AudioProbeResult {
  const AudioProbeResult({
    this.container = '',
    this.codec = '',
    this.bitrate = 0,
    this.sampleRate = 0,
    this.bitsPerSample = 0,
    this.channels = 0,
    this.durationMs = 0,
    this.lossless,
    this.tagTypes = const [],
  });

  final String container;
  final String codec;

  /// 比特率（bps，如 1411200 表示 1,411 kbps）
  final int bitrate;

  /// 采样率（Hz，如 44100 / 48000 / 96000）
  final int sampleRate;

  /// 位深（仅 PCM / 无损等有意义，有损感知编码如 MP3/AAC/Vorbis/Opus 为 0）
  final int bitsPerSample;

  /// 声道数（1 = 单声道，2 = 立体声…）
  final int channels;

  /// 时长（毫秒）
  final int durationMs;

  /// 是否无损编码
  final bool? lossless;

  /// 检测到的标签类型列表（如 `ID3v2.3`、`VorbisComment`、`iTunes`、`APEv2`）
  final List<String> tagTypes;
}

class AudioProbe {
  const AudioProbe._();

  static AudioProbeResult probe(File file) {
    RandomAccessFile? raf;
    try {
      if (!file.existsSync()) return const AudioProbeResult();
      raf = file.openSync(mode: FileMode.read);
      final fileLen = raf.lengthSync();
      if (fileLen < 12) return const AudioProbeResult();

      final ext = p.extension(file.path).replaceFirst('.', '').toUpperCase();
      final tags = <String>[];

      // 1. 检测文件头部的 ID3v2 标签（FLAC / MP3 / AAC / WAV / DSF 等都有可能前置 ID3v2）
      var audioStart = 0;
      final head10 = _readAt(raf, 0, math.min(10, fileLen));
      if (head10.length >= 10 &&
          head10[0] == 0x49 &&
          head10[1] == 0x44 &&
          head10[2] == 0x33) {
        final verMajor = head10[3];
        final flags = head10[5];
        final tagSize = _syncSafe32(head10, 6);
        final footer = (flags & 0x10) != 0 ? 10 : 0;
        audioStart = (10 + tagSize + footer).clamp(0, fileLen);
        _addTag(tags, 'ID3v2.$verMajor');
      }

      // 2. 检测文件尾部的 ID3v1 与 APEv2 标签
      var audioEnd = fileLen;
      if (fileLen >= 128) {
        final tail128 = _readAt(raf, fileLen - 128, 3);
        if (tail128.length == 3 &&
            tail128[0] == 0x54 && // T
            tail128[1] == 0x41 && // A
            tail128[2] == 0x47) { // G
          audioEnd -= 128;
          _addTag(tags, 'ID3v1');
        }
      }
      if (audioEnd >= 32) {
        final apeFoot = _readAt(raf, audioEnd - 32, 32);
        if (_ascii(apeFoot, 0, 8) == 'APETAGEX') {
          final apeSize = _u32LE(apeFoot, 12);
          final apeFlags = _u32LE(apeFoot, 20);
          final hasHeader = (apeFlags & 0x80000000) != 0 ? 32 : 0;
          if (apeSize > 0 && apeSize + hasHeader <= audioEnd) {
            audioEnd -= (apeSize + hasHeader);
          }
          _addTag(tags, 'APEv2');
        }
      }

      // 3. 按魔数分派解析音频流
      final magic = _readAt(raf, audioStart, math.min(64, fileLen - audioStart));
      if (magic.length < 4) {
        return AudioProbeResult(container: ext, tagTypes: tags);
      }

      final sig4 = _ascii(magic, 0, 4);

      if (sig4 == 'fLaC') {
        return _probeFlac(raf, audioStart, audioEnd, fileLen, tags);
      }
      if ((sig4 == 'RIFF' || sig4 == 'RF64') &&
          magic.length >= 12 &&
          _ascii(magic, 8, 4) == 'WAVE') {
        return _probeWav(raf, audioStart, fileLen, tags);
      }
      if (sig4 == 'FORM' &&
          magic.length >= 12 &&
          (_ascii(magic, 8, 4) == 'AIFF' || _ascii(magic, 8, 4) == 'AIFC')) {
        return _probeAiff(raf, audioStart, fileLen, tags);
      }
      if (magic.length >= 8 && _ascii(magic, 4, 4) == 'ftyp') {
        return _probeMp4(raf, audioStart, fileLen, ext, tags);
      }
      if (sig4 == 'OggS') {
        return _probeOgg(raf, audioStart, fileLen, tags);
      }
      if (sig4 == 'MAC ') {
        return _probeApe(raf, audioStart, audioEnd, tags);
      }
      if (sig4 == 'DSD ') {
        return _probeDsf(raf, audioStart, fileLen, tags);
      }
      if (sig4 == 'FRM8' &&
          magic.length >= 12 &&
          _ascii(magic, 8, 4) == 'DSD ') {
        return _probeDff(raf, audioStart, fileLen, tags);
      }
      if (magic.length >= 16 && _isAsfGuid(magic, 0)) {
        return _probeAsf(raf, audioStart, fileLen, tags);
      }

      // ADTS AAC 或 MPEG Audio (MP3/MP2/MP1)
      if (ext == 'AAC') {
        final adts = _probeAdts(raf, audioStart, audioEnd, tags);
        if (adts != null) return adts;
      }
      final mpeg = _probeMpeg(raf, audioStart, audioEnd, tags);
      if (mpeg != null) return mpeg;
      final adtsFallback = _probeAdts(raf, audioStart, audioEnd, tags);
      if (adtsFallback != null) return adtsFallback;

      return AudioProbeResult(
        container: ext,
        codec: ext,
        lossless: _guessLosslessByExt(ext),
        tagTypes: tags,
      );
    } catch (_) {
      return const AudioProbeResult();
    } finally {
      try {
        raf?.closeSync();
      } catch (_) {}
    }
  }

  // ------------------------------------------------------------------- FLAC
  static AudioProbeResult _probeFlac(
    RandomAccessFile raf,
    int start,
    int audioEnd,
    int fileLen,
    List<String> tags,
  ) {
    var pos = start + 4; // skip 'fLaC'
    var sampleRate = 0;
    var channels = 0;
    var bitsPerSample = 0;
    var totalSamples = 0;

    while (pos + 4 <= fileLen) {
      final bh = _readAt(raf, pos, 4);
      if (bh.length < 4) break;
      final isLast = (bh[0] & 0x80) != 0;
      final blockType = bh[0] & 0x7F;
      final blockLen = (bh[1] << 16) | (bh[2] << 8) | bh[3];
      pos += 4;

      if (blockType == 0 && blockLen >= 34 && pos + 34 <= fileLen) {
        final si = _readAt(raf, pos, 34);
        sampleRate = (si[10] << 12) | (si[11] << 4) | (si[12] >> 4);
        channels = ((si[12] >> 1) & 0x07) + 1;
        bitsPerSample = (((si[12] & 0x01) << 4) | (si[13] >> 4)) + 1;
        final hi4 = si[13] & 0x0F;
        final lo32 = _u32BE(si, 14);
        totalSamples = (hi4 * 0x100000000) + lo32;
      } else if (blockType == 4) {
        _addTag(tags, 'VorbisComment');
      }

      pos += blockLen;
      if (isLast) break;
    }

    final durationMs = (sampleRate > 0 && totalSamples > 0)
        ? (totalSamples * 1000 / sampleRate).round()
        : 0;
    final payloadBytes = (audioEnd - pos).clamp(0, fileLen);
    final bitrate = durationMs > 0
        ? ((payloadBytes > 0 ? payloadBytes : fileLen) * 8 * 1000 / durationMs)
            .round()
        : 0;

    return AudioProbeResult(
      container: 'FLAC',
      codec: 'FLAC',
      bitrate: bitrate,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      channels: channels,
      durationMs: durationMs,
      lossless: true,
      tagTypes: tags,
    );
  }

  // ------------------------------------------------------------------- WAV
  static AudioProbeResult _probeWav(
    RandomAccessFile raf,
    int start,
    int fileLen,
    List<String> tags,
  ) {
    var pos = start + 12;
    var audioFormat = 0;
    var subFormat = 0;
    var channels = 0;
    var sampleRate = 0;
    var byteRate = 0;
    var bitsPerSample = 0;
    var dataSize = 0;
    var ds64DataSize = 0;

    while (pos + 8 <= fileLen) {
      final ch = _readAt(raf, pos, 8);
      if (ch.length < 8) break;
      final id = _ascii(ch, 0, 4);
      final size = _u32LE(ch, 4);
      final dataPos = pos + 8;

      if (id == 'ds64' && size >= 16 && dataPos + 16 <= fileLen) {
        final b = _readAt(raf, dataPos, 16);
        ds64DataSize = _u64LE(b, 8);
      } else if (id == 'fmt ' && size >= 16 && dataPos + 16 <= fileLen) {
        final b = _readAt(raf, dataPos, math.min(size, 40));
        audioFormat = _u16LE(b, 0);
        channels = _u16LE(b, 2);
        sampleRate = _u32LE(b, 4);
        byteRate = _u32LE(b, 8);
        bitsPerSample = _u16LE(b, 14);
        if (audioFormat == 0xFFFE && b.length >= 26) {
          final validBits = _u16LE(b, 18);
          if (validBits > 0) bitsPerSample = validBits;
          subFormat = _u16LE(b, 24);
        }
      } else if (id == 'data') {
        dataSize = (size == 0xFFFFFFFF && ds64DataSize > 0) ? ds64DataSize : size;
      } else if (id == 'LIST' && size >= 4 && dataPos + 4 <= fileLen) {
        final sub = _ascii(_readAt(raf, dataPos, 4), 0, 4);
        if (sub == 'INFO') _addTag(tags, 'RIFF INFO');
      } else if ((id == 'id3 ' || id == 'ID3 ') &&
          size >= 10 &&
          dataPos + 4 <= fileLen) {
        final ih = _readAt(raf, dataPos, 4);
        if (_ascii(ih, 0, 3) == 'ID3') _addTag(tags, 'ID3v2.${ih[3]}');
      }

      if (size == 0xFFFFFFFF && id == 'data') break;
      final step = 8 + size + (size & 1);
      if (step <= 0) break;
      pos += step;
    }

    final effFmt = audioFormat == 0xFFFE ? subFormat : audioFormat;
    final (codec, lossless) = switch (effFmt) {
      1 => ('PCM', true),
      3 => ('PCM Float', true),
      6 => ('A-Law', false),
      7 => ('μ-Law', false),
      0x0055 => ('MP3', false),
      _ => ('PCM', audioFormat == 1 || audioFormat == 3 ? true : null),
    };

    final computedByteRate = byteRate > 0
        ? byteRate
        : (sampleRate * channels * (bitsPerSample >> 3));
    final durationMs = (computedByteRate > 0 && dataSize > 0)
        ? (dataSize * 1000 / computedByteRate).round()
        : 0;
    final bitrate = computedByteRate > 0
        ? computedByteRate * 8
        : (sampleRate * channels * bitsPerSample);

    return AudioProbeResult(
      container: 'WAV',
      codec: codec,
      bitrate: bitrate,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      channels: channels,
      durationMs: durationMs,
      lossless: lossless,
      tagTypes: tags,
    );
  }

  // ------------------------------------------------------------------ AIFF
  static AudioProbeResult _probeAiff(
    RandomAccessFile raf,
    int start,
    int fileLen,
    List<String> tags,
  ) {
    final formHdr = _readAt(raf, start, 12);
    final isAifc = _ascii(formHdr, 8, 4) == 'AIFC';
    var pos = start + 12;
    var channels = 0;
    var frames = 0;
    var bitsPerSample = 0;
    var sampleRate = 0;
    var codec = 'PCM';
    bool? lossless = true;

    while (pos + 8 <= fileLen) {
      final ch = _readAt(raf, pos, 8);
      if (ch.length < 8) break;
      final id = _ascii(ch, 0, 4);
      final size = _u32BE(ch, 4);
      final dataPos = pos + 8;

      if (id == 'COMM' && size >= 18 && dataPos + 18 <= fileLen) {
        final b = _readAt(raf, dataPos, math.min(size, 26));
        channels = _u16BE(b, 0);
        frames = _u32BE(b, 2);
        bitsPerSample = _u16BE(b, 6);
        sampleRate = _ieee80ToInt(b, 8);
        if (isAifc && b.length >= 22) {
          final comp = _ascii(b, 18, 4);
          switch (comp) {
            case 'NONE':
            case 'twos':
            case 'sowt':
            case 'in24':
            case 'in32':
              codec = 'PCM';
              lossless = true;
            case 'fl32':
            case 'fl64':
            case 'FL32':
            case 'FL64':
              codec = 'PCM Float';
              lossless = true;
            default:
              codec = comp.trim().isEmpty ? 'AIFC' : comp.trim();
              lossless = false;
          }
        }
      } else if ((id == 'ID3 ' || id == 'id3 ') && dataPos + 4 <= fileLen) {
        final ih = _readAt(raf, dataPos, 4);
        if (_ascii(ih, 0, 3) == 'ID3') _addTag(tags, 'ID3v2.${ih[3]}');
      }

      final step = 8 + size + (size & 1);
      if (step <= 0) break;
      pos += step;
    }

    final durationMs = (sampleRate > 0 && frames > 0)
        ? (frames * 1000 / sampleRate).round()
        : 0;
    final bitrate = durationMs > 0
        ? ((fileLen * 8 * 1000) / durationMs).round()
        : (sampleRate * channels * bitsPerSample);

    return AudioProbeResult(
      container: isAifc ? 'AIFC' : 'AIFF',
      codec: codec,
      bitrate: bitrate,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      channels: channels,
      durationMs: durationMs,
      lossless: lossless,
      tagTypes: tags,
    );
  }

  // --------------------------------------------------------- MP3 / MPEG
  static const _mpegSampleRates = <List<int>>[
    [11025, 12000, 8000, 0], // MPEG 2.5
    [0, 0, 0, 0], // reserved
    [22050, 24000, 16000, 0], // MPEG 2
    [44100, 48000, 32000, 0], // MPEG 1
  ];

  static const _mpegBitratesV1L1 = [
    0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448, 0
  ];
  static const _mpegBitratesV1L2 = [
    0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 0
  ];
  static const _mpegBitratesV1L3 = [
    0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0
  ];
  static const _mpegBitratesV2L1 = [
    0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256, 0
  ];
  static const _mpegBitratesV2L23 = [
    0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0
  ];

  static AudioProbeResult? _probeMpeg(
    RandomAccessFile raf,
    int audioStart,
    int audioEnd,
    List<String> tags,
  ) {
    final avail = audioEnd - audioStart;
    if (avail < 16) return null;
    final scanLen = math.min(65536, avail);
    final buf = _readAt(raf, audioStart, scanLen);

    for (var i = 0; i + 4 < buf.length; i++) {
      if (buf[i] != 0xFF || (buf[i + 1] & 0xE0) != 0xE0) continue;
      final verBits = (buf[i + 1] >> 3) & 0x03;
      final layerBits = (buf[i + 1] >> 1) & 0x03;
      final brIdx = (buf[i + 2] >> 4) & 0x0F;
      final srIdx = (buf[i + 2] >> 2) & 0x03;
      final padding = (buf[i + 2] >> 1) & 0x01;
      final chanMode = (buf[i + 3] >> 6) & 0x03;

      if (verBits == 1 || layerBits == 0 || brIdx == 0 || brIdx == 15 || srIdx == 3) {
        continue;
      }

      final sr = _mpegSampleRates[verBits][srIdx];
      final kbps = switch ((verBits == 3, layerBits)) {
        (true, 3) => _mpegBitratesV1L1[brIdx],
        (true, 2) => _mpegBitratesV1L2[brIdx],
        (true, 1) => _mpegBitratesV1L3[brIdx],
        (false, 3) => _mpegBitratesV2L1[brIdx],
        _ => _mpegBitratesV2L23[brIdx],
      };
      if (sr <= 0 || kbps <= 0) continue;

      final samplesPerFrame = switch ((verBits == 3, layerBits)) {
        (_, 3) => 384,
        (false, 1) => 576,
        _ => 1152,
      };
      final frameLen = layerBits == 3
          ? ((12 * kbps * 1000 ~/ sr + padding) * 4)
          : (((samplesPerFrame ~/ 8) * kbps * 1000 ~/ sr) + padding);
      if (frameLen < 24) continue;

      // 检查 Xing / Info / VBRI 头或验证下一帧同步字，排除伪同步字节
      final mono = chanMode == 3;
      final xingOff = i + 4 + (verBits == 3 ? (mono ? 17 : 32) : (mono ? 9 : 17));
      var vbrFrames = 0;
      var vbrBytes = 0;
      var hasVbrHeader = false;

      if (xingOff + 16 <= buf.length) {
        final xTag = _ascii(buf, xingOff, 4);
        if (xTag == 'Xing' || xTag == 'Info') {
          hasVbrHeader = true;
          final flags = _u32BE(buf, xingOff + 4);
          var cursor = xingOff + 8;
          if ((flags & 0x01) != 0 && cursor + 4 <= buf.length) {
            vbrFrames = _u32BE(buf, cursor);
            cursor += 4;
          }
          if ((flags & 0x02) != 0 && cursor + 4 <= buf.length) {
            vbrBytes = _u32BE(buf, cursor);
          }
        }
      }
      if (!hasVbrHeader && i + 4 + 32 + 26 <= buf.length) {
        final vbriOff = i + 4 + 32;
        if (_ascii(buf, vbriOff, 4) == 'VBRI') {
          hasVbrHeader = true;
          vbrBytes = _u32BE(buf, vbriOff + 10);
          vbrFrames = _u32BE(buf, vbriOff + 14);
        }
      }

      if (!hasVbrHeader) {
        final nextPos = i + frameLen;
        if (nextPos + 2 < buf.length) {
          if (buf[nextPos] != 0xFF || (buf[nextPos + 1] & 0xE0) != 0xE0) {
            continue;
          }
          final nextVer = (buf[nextPos + 1] >> 3) & 0x03;
          final nextLayer = (buf[nextPos + 1] >> 1) & 0x03;
          if (nextVer != verBits || nextLayer != layerBits) continue;
        }
      }

      final codec = switch (layerBits) {
        3 => 'MP1',
        2 => 'MP2',
        _ => 'MP3',
      };
      final channels = mono ? 1 : 2;
      final streamBytes = (audioEnd - (audioStart + i)).clamp(1, audioEnd);

      int durationMs;
      int bitrate;
      if (vbrFrames > 0) {
        final totalSamples = vbrFrames * samplesPerFrame;
        durationMs = (totalSamples * 1000 / sr).round();
        final bytes = vbrBytes > 0 ? vbrBytes : streamBytes;
        bitrate = durationMs > 0 ? ((bytes * 8 * 1000) / durationMs).round() : kbps * 1000;
      } else {
        bitrate = kbps * 1000;
        durationMs = ((streamBytes * 8) / kbps).round();
      }

      return AudioProbeResult(
        container: 'MPEG',
        codec: codec,
        bitrate: bitrate,
        sampleRate: sr,
        bitsPerSample: 0,
        channels: channels,
        durationMs: durationMs,
        lossless: false,
        tagTypes: tags,
      );
    }
    return null;
  }

  // ------------------------------------------------------- MP4 / M4A / ALAC
  static const _aacSampleRates = [
    96000, 88200, 64000, 48000, 44100, 32000, 24000,
    22050, 16000, 12000, 11025, 8000, 7350
  ];

  static AudioProbeResult _probeMp4(
    RandomAccessFile raf,
    int start,
    int fileLen,
    String ext,
    List<String> tags,
  ) {
    final st = _Mp4ProbeState(
      container: ext == 'MP4' ? 'MP4' : 'M4A',
    );
    _walkMp4Boxes(raf, start, fileLen, fileLen, st, tags, depth: 0);

    final durationMs = st.audioDurationMs > 0 ? st.audioDurationMs : st.anyDurationMs;
    var bitrate = st.avgBitrate;
    if (bitrate <= 0 && durationMs > 0) {
      final payload = st.mdatBytes > 0 ? st.mdatBytes : fileLen;
      bitrate = ((payload * 8 * 1000) / durationMs).round();
    }

    return AudioProbeResult(
      container: st.container,
      codec: st.codec.isEmpty ? (ext == 'ALAC' ? 'ALAC' : 'AAC') : st.codec,
      bitrate: bitrate,
      sampleRate: st.sampleRate,
      bitsPerSample: st.bitsPerSample,
      channels: st.channels,
      durationMs: durationMs,
      lossless: st.lossless,
      tagTypes: tags,
    );
  }

  static void _walkMp4Boxes(
    RandomAccessFile raf,
    int start,
    int end,
    int fileLen,
    _Mp4ProbeState st,
    List<String> tags, {
    required int depth,
  }) {
    if (depth > 8) return;
    var pos = start;
    while (pos + 8 <= end && pos + 8 <= fileLen) {
      final hdr = _readAt(raf, pos, 16);
      if (hdr.length < 8) break;
      var boxSize = _u32BE(hdr, 0);
      final type = _ascii(hdr, 4, 4);
      var headerLen = 8;
      if (boxSize == 1) {
        if (hdr.length < 16) break;
        boxSize = _u64BE(hdr, 8);
        headerLen = 16;
      } else if (boxSize == 0) {
        boxSize = end - pos;
      }
      if (boxSize < headerLen) break;
      final boxEnd = (pos + boxSize).clamp(pos, math.min(end, fileLen)).toInt();
      final bodyStart = pos + headerLen;
      final bodyLen = boxEnd - bodyStart;

      switch (type) {
        case 'moov':
        case 'mdia':
        case 'minf':
        case 'stbl':
        case 'udta':
          _walkMp4Boxes(raf, bodyStart, boxEnd, fileLen, st, tags, depth: depth + 1);
        case 'trak':
          st.currentTrakDurationMs = 0;
          st.currentTrakIsAudio = false;
          _walkMp4Boxes(raf, bodyStart, boxEnd, fileLen, st, tags, depth: depth + 1);
          if (st.currentTrakIsAudio && st.currentTrakDurationMs > 0) {
            st.audioDurationMs = st.currentTrakDurationMs;
          }
        case 'meta':
          if (bodyLen > 4) {
            _walkMp4Boxes(raf, bodyStart + 4, boxEnd, fileLen, st, tags, depth: depth + 1);
          }
        case 'ilst':
          _addTag(tags, 'iTunes');
        case 'mdat':
          st.mdatBytes += bodyLen;
        case 'mdhd':
          if (bodyLen >= 20) {
            final b = _readAt(raf, bodyStart, math.min(bodyLen, 36));
            final ver = b[0];
            int timescale = 0;
            int dur = 0;
            if (ver == 0 && b.length >= 20) {
              timescale = _u32BE(b, 12);
              dur = _u32BE(b, 16);
            } else if (ver == 1 && b.length >= 32) {
              timescale = _u32BE(b, 20);
              dur = _u64BE(b, 24);
            }
            if (timescale > 0 && dur > 0 && dur != 0xFFFFFFFF) {
              final ms = (dur * 1000 / timescale).round();
              st.currentTrakDurationMs = ms;
              if (st.anyDurationMs <= 0) st.anyDurationMs = ms;
            }
          }
        case 'stsd':
          if (bodyLen >= 16) {
            final b = _readAt(raf, bodyStart, math.min(bodyLen, 512));
            _parseMp4Stsd(b, st);
          }
      }
      pos = boxEnd;
    }
  }

  static void _parseMp4Stsd(Uint8List b, _Mp4ProbeState st) {
    if (b.length < 16) return;
    final count = _u32BE(b, 4);
    if (count < 1) return;
    final entrySize = _u32BE(b, 8);
    if (entrySize < 16) return;
    final entryType = _ascii(b, 12, 4);
    final entryEnd = math.min(8 + entrySize, b.length);

    if (entryType == 'alac') {
      st.currentTrakIsAudio = true;
      st.codec = 'ALAC';
      st.lossless = true;
      if (entryEnd >= 8 + 36) {
        st.channels = _u16BE(b, 8 + 24);
        st.bitsPerSample = _u16BE(b, 8 + 26);
        st.sampleRate = _u32BE(b, 8 + 32) >> 16;
      }
      // 内部 alac SpecificConfig 子盒含准确的 24-bit 位深与 96k/192k 采样率
      var sub = 8 + 36;
      while (sub + 8 <= entryEnd) {
        final sz = _u32BE(b, sub);
        final tp = _ascii(b, sub + 4, 4);
        if (sz < 8 || sub + sz > entryEnd) break;
        if (tp == 'alac' && sz >= 36) {
          final cfg = sub + 12; // 8 header + 4 version/flags
          if (cfg + 24 <= entryEnd) {
            final bps = b[cfg + 5];
            final ch = b[cfg + 9];
            final avgBr = _u32BE(b, cfg + 16);
            final sr = _u32BE(b, cfg + 20);
            if (bps > 0) st.bitsPerSample = bps;
            if (ch > 0) st.channels = ch;
            if (avgBr > 0) st.avgBitrate = avgBr;
            if (sr > 0) st.sampleRate = sr;
          }
        }
        sub += sz;
      }
    } else if (entryType == 'mp4a') {
      st.currentTrakIsAudio = true;
      st.codec = 'AAC';
      st.lossless = false;
      st.bitsPerSample = 0;
      if (entryEnd >= 8 + 36) {
        st.channels = _u16BE(b, 8 + 24);
        st.sampleRate = _u32BE(b, 8 + 32) >> 16;
      }
      var sub = 8 + 36;
      while (sub + 8 <= entryEnd) {
        final sz = _u32BE(b, sub);
        final tp = _ascii(b, sub + 4, 4);
        if (sz < 8 || sub + sz > entryEnd) break;
        if (tp == 'esds') {
          _parseEsds(b, sub + 12, sub + sz, st);
        }
        sub += sz;
      }
    } else if (entryType == 'fLaC') {
      st.currentTrakIsAudio = true;
      st.codec = 'FLAC';
      st.lossless = true;
      if (entryEnd >= 8 + 36) {
        st.channels = _u16BE(b, 8 + 24);
        st.bitsPerSample = _u16BE(b, 8 + 26);
        st.sampleRate = _u32BE(b, 8 + 32) >> 16;
      }
    } else if (entryType == 'Opus') {
      st.currentTrakIsAudio = true;
      st.codec = 'Opus';
      st.lossless = false;
      st.sampleRate = 48000;
      if (entryEnd >= 8 + 36) {
        st.channels = _u16BE(b, 8 + 24);
      }
    }
  }

  static void _parseEsds(Uint8List b, int start, int end, _Mp4ProbeState st) {
    var i = start;
    while (i + 2 < end) {
      final tag = b[i++];
      var len = 0;
      for (var k = 0; k < 4 && i < end; k++) {
        final c = b[i++];
        len = (len << 7) | (c & 0x7F);
        if ((c & 0x80) == 0) break;
      }
      if (tag == 0x03) {
        // ES_Descriptor: skip ES_ID(2) + flags(1) + optional dependsOn/URL/OCR
        if (i + 3 > end) return;
        final flags = b[i + 2];
        i += 3;
        if ((flags & 0x80) != 0) i += 2;
        if ((flags & 0x40) != 0 && i < end) i += 1 + b[i];
        if ((flags & 0x20) != 0) i += 2;
      } else if (tag == 0x04) {
        // DecoderConfigDescriptor: objectType(1) + streamType(1) + bufferSize(3) + maxBr(4) + avgBr(4)
        if (i + 13 > end) return;
        final objType = b[i];
        if (objType == 0x69 || objType == 0x6B) st.codec = 'MP3';
        final maxBr = _u32BE(b, i + 5);
        final avgBr = _u32BE(b, i + 9);
        if (avgBr > 0) {
          st.avgBitrate = avgBr;
        } else if (maxBr > 0) {
          st.avgBitrate = maxBr;
        }
        i += 13;
      } else if (tag == 0x05) {
        // AudioSpecificConfig
        if (i + 2 <= end) {
          var aot = (b[i] >> 3) & 0x1F;
          var bitPos = i * 8 + 5;
          if (aot == 31) {
            aot = 32 + _readBits(b, bitPos, 6);
            bitPos += 6;
          }
          final freqIdx = _readBits(b, bitPos, 4);
          bitPos += 4;
          int sr = 0;
          if (freqIdx == 15) {
            sr = _readBits(b, bitPos, 24);
            bitPos += 24;
          } else if (freqIdx < _aacSampleRates.length) {
            sr = _aacSampleRates[freqIdx];
          }
          final chCfg = _readBits(b, bitPos, 4);
          if (sr > 0) st.sampleRate = sr;
          if (chCfg > 0 && chCfg <= 7) {
            st.channels = chCfg == 7 ? 8 : chCfg;
          }
        }
        return;
      } else {
        i += len;
      }
    }
  }

  // --------------------------------------------------------------- OGG
  static AudioProbeResult _probeOgg(
    RandomAccessFile raf,
    int start,
    int fileLen,
    List<String> tags,
  ) {
    final head = _readAt(raf, start, math.min(512, fileLen - start));
    if (head.length < 35 || _ascii(head, 0, 4) != 'OggS') {
      return AudioProbeResult(container: 'OGG', tagTypes: tags);
    }
    final segCount = head[26];
    if (27 + segCount >= head.length) {
      return AudioProbeResult(container: 'OGG', tagTypes: tags);
    }
    final pktStart = 27 + segCount;
    final pkt = head.sublist(pktStart);

    var codec = 'Vorbis';
    var channels = 0;
    var sampleRate = 0;
    var bitsPerSample = 0;
    var nominalBr = 0;
    var preSkip = 0;
    bool? lossless = false;

    if (pkt.length >= 30 && pkt[0] == 1 && _ascii(pkt, 1, 6) == 'vorbis') {
      codec = 'Vorbis';
      channels = pkt[11];
      sampleRate = _u32LE(pkt, 12);
      nominalBr = _i32LE(pkt, 20);
      _addTag(tags, 'VorbisComment');
    } else if (pkt.length >= 19 && _ascii(pkt, 0, 8) == 'OpusHead') {
      codec = 'Opus';
      channels = pkt[9];
      preSkip = _u16LE(pkt, 10);
      final origSr = _u32LE(pkt, 12);
      sampleRate = origSr > 0 ? origSr : 48000;
      _addTag(tags, 'VorbisComment');
    } else if (pkt.length >= 51 && pkt[0] == 0x7F && _ascii(pkt, 1, 4) == 'FLAC') {
      codec = 'FLAC';
      lossless = true;
      // 13..17 = 'fLaC' + block header, STREAMINFO at 17..51
      if (_ascii(pkt, 9, 4) == 'fLaC' && pkt.length >= 51) {
        final si = pkt.sublist(17, 51);
        sampleRate = (si[10] << 12) | (si[11] << 4) | (si[12] >> 4);
        channels = ((si[12] >> 1) & 0x07) + 1;
        bitsPerSample = (((si[12] & 0x01) << 4) | (si[13] >> 4)) + 1;
      }
      _addTag(tags, 'VorbisComment');
    }

    // 扫描末尾 OggS 页提取 granulePosition 计算精确时长
    final tailLen = math.min(65536, fileLen - start);
    final tail = _readAt(raf, fileLen - tailLen, tailLen);
    var granule = 0;
    for (var i = tail.length - 27; i >= 0; i--) {
      if (tail[i] == 0x4F && // O
          tail[i + 1] == 0x67 && // g
          tail[i + 2] == 0x67 && // g
          tail[i + 3] == 0x53 && // S
          tail[i + 4] == 0) {
        final g = _u64LE(tail, i + 6);
        if (g > 0 && g != 0xFFFFFFFFFFFFFFFF) {
          granule = g;
          break;
        }
      }
    }

    final granuleRate = codec == 'Opus' ? 48000 : sampleRate;
    final validSamples = codec == 'Opus' ? math.max(0, granule - preSkip) : granule;
    final durationMs = (granuleRate > 0 && validSamples > 0)
        ? (validSamples * 1000 / granuleRate).round()
        : 0;
    final bitrate = durationMs > 0
        ? (((fileLen - start) * 8 * 1000) / durationMs).round()
        : (nominalBr > 0 ? nominalBr : 0);

    return AudioProbeResult(
      container: 'OGG',
      codec: codec,
      bitrate: bitrate,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      channels: channels,
      durationMs: durationMs,
      lossless: lossless,
      tagTypes: tags,
    );
  }

  // ------------------------------------------------------------- ADTS AAC
  static AudioProbeResult? _probeAdts(
    RandomAccessFile raf,
    int audioStart,
    int audioEnd,
    List<String> tags,
  ) {
    final avail = audioEnd - audioStart;
    if (avail < 16) return null;
    final buf = _readAt(raf, audioStart, math.min(16384, avail));
    for (var i = 0; i + 9 < buf.length; i++) {
      if (buf[i] != 0xFF || (buf[i + 1] & 0xF6) != 0xF0) continue;
      final srIdx = (buf[i + 2] >> 2) & 0x0F;
      if (srIdx >= _aacSampleRates.length) continue;
      final chCfg = ((buf[i + 2] & 0x01) << 2) | ((buf[i + 3] >> 6) & 0x03);
      final frameLen = ((buf[i + 3] & 0x03) << 11) |
          (buf[i + 4] << 3) |
          ((buf[i + 5] >> 5) & 0x07);
      if (frameLen < 7) continue;
      if (i + frameLen + 2 < buf.length) {
        if (buf[i + frameLen] != 0xFF || (buf[i + frameLen + 1] & 0xF6) != 0xF0) {
          continue;
        }
      }
      final sr = _aacSampleRates[srIdx];
      final channels = chCfg == 7 ? 8 : (chCfg == 0 ? 2 : chCfg);
      final bitrate = ((frameLen * 8 * sr) / 1024).round();
      final durationMs = bitrate > 0 ? (((audioEnd - audioStart) * 8 * 1000) / bitrate).round() : 0;
      return AudioProbeResult(
        container: 'AAC',
        codec: 'AAC',
        bitrate: bitrate,
        sampleRate: sr,
        bitsPerSample: 0,
        channels: channels,
        durationMs: durationMs,
        lossless: false,
        tagTypes: tags,
      );
    }
    return null;
  }

  // ------------------------------------------------------------------ APE
  static AudioProbeResult _probeApe(
    RandomAccessFile raf,
    int start,
    int audioEnd,
    List<String> tags,
  ) {
    final b = _readAt(raf, start, math.min(128, audioEnd - start));
    if (b.length < 32) {
      return AudioProbeResult(container: 'APE', codec: 'APE', lossless: true, tagTypes: tags);
    }
    final version = _u16LE(b, 4);
    var sampleRate = 0;
    var bitsPerSample = 0;
    var channels = 0;
    var totalSamples = 0;

    if (version >= 3980) {
      final descBytes = _u32LE(b, 8);
      final hdrOff = descBytes.clamp(32, b.length);
      if (hdrOff + 24 <= b.length) {
        final blocksPerFrame = _u32LE(b, hdrOff + 4);
        final finalFrameBlocks = _u32LE(b, hdrOff + 8);
        final totalFrames = _u32LE(b, hdrOff + 12);
        bitsPerSample = _u16LE(b, hdrOff + 16);
        channels = _u16LE(b, hdrOff + 18);
        sampleRate = _u32LE(b, hdrOff + 20);
        if (totalFrames > 0) {
          totalSamples = (totalFrames - 1) * blocksPerFrame + finalFrameBlocks;
        }
      }
    } else {
      final flags = _u16LE(b, 6);
      channels = _u16LE(b, 8);
      sampleRate = _u32LE(b, 10);
      bitsPerSample = (flags & 0x01) != 0 ? 8 : ((flags & 0x08) != 0 ? 24 : 16);
      final totalFrames = _u32LE(b, 24);
      final finalBlocks = _u32LE(b, 28);
      final blocksPerFrame = (version >= 3900 || (version >= 3800 && _u16LE(b, 4) == 4000))
          ? 73728
          : 9216;
      if (totalFrames > 0) {
        totalSamples = (totalFrames - 1) * blocksPerFrame + finalBlocks;
      }
    }

    final durationMs = (sampleRate > 0 && totalSamples > 0)
        ? (totalSamples * 1000 / sampleRate).round()
        : 0;
    final bitrate = durationMs > 0
        ? (((audioEnd - start) * 8 * 1000) / durationMs).round()
        : 0;

    return AudioProbeResult(
      container: 'APE',
      codec: 'APE',
      bitrate: bitrate,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      channels: channels,
      durationMs: durationMs,
      lossless: true,
      tagTypes: tags,
    );
  }

  // ------------------------------------------------------------- DSF / DFF
  static AudioProbeResult _probeDsf(
    RandomAccessFile raf,
    int start,
    int fileLen,
    List<String> tags,
  ) {
    final b = _readAt(raf, start, math.min(92, fileLen - start));
    if (b.length < 80) {
      return AudioProbeResult(container: 'DSF', codec: 'DSD', bitsPerSample: 1, lossless: true, tagTypes: tags);
    }
    final metaPtr = _u64LE(b, 20);
    if (metaPtr > 0 && metaPtr + 4 <= fileLen) {
      final id3 = _readAt(raf, metaPtr, 4);
      if (_ascii(id3, 0, 3) == 'ID3') _addTag(tags, 'ID3v2.${id3[3]}');
    }
    // 'fmt ' chunk starts at offset 28
    final channels = _u32LE(b, 28 + 24);
    final sampleRate = _u32LE(b, 28 + 28);
    final bits = _u32LE(b, 28 + 32);
    final sampleCount = _u64LE(b, 28 + 36);
    final durationMs = (sampleRate > 0 && sampleCount > 0)
        ? (sampleCount * 1000 / sampleRate).round()
        : 0;
    final bitrate = (sampleRate > 0 && channels > 0)
        ? sampleRate * channels * (bits > 0 ? bits : 1)
        : 0;
    return AudioProbeResult(
      container: 'DSF',
      codec: 'DSD',
      bitrate: bitrate,
      sampleRate: sampleRate,
      bitsPerSample: bits > 0 ? bits : 1,
      channels: channels,
      durationMs: durationMs,
      lossless: true,
      tagTypes: tags,
    );
  }

  static AudioProbeResult _probeDff(
    RandomAccessFile raf,
    int start,
    int fileLen,
    List<String> tags,
  ) {
    final b = _readAt(raf, start, math.min(4096, fileLen - start));
    var sampleRate = 0;
    var channels = 0;
    for (var i = 16; i + 16 < b.length; i++) {
      final id = _ascii(b, i, 4);
      if (id == 'FS  ' && i + 16 <= b.length) {
        sampleRate = _u32BE(b, i + 12);
      } else if (id == 'CHNL' && i + 14 <= b.length) {
        channels = _u16BE(b, i + 12);
      }
    }
    final bitrate = sampleRate * channels;
    final durationMs = bitrate > 0 ? ((fileLen * 8 * 1000) / bitrate).round() : 0;
    return AudioProbeResult(
      container: 'DFF',
      codec: 'DSD',
      bitrate: bitrate,
      sampleRate: sampleRate,
      bitsPerSample: 1,
      channels: channels,
      durationMs: durationMs,
      lossless: true,
      tagTypes: tags,
    );
  }

  // ------------------------------------------------------------- WMA / ASF
  static const _asfHdrGuid = <int>[
    0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11,
    0xA6, 0xD9, 0x00, 0xAA, 0x00, 0x62, 0xCE, 0x6C,
  ];
  static const _asfFilePropGuid = <int>[
    0xA1, 0xDC, 0xAB, 0x8C, 0x47, 0xA9, 0xCF, 0x11,
    0x8E, 0xE4, 0x00, 0xC0, 0x0C, 0x20, 0x53, 0x65,
  ];
  static const _asfStreamPropGuid = <int>[
    0x91, 0x07, 0xDC, 0xB7, 0xB7, 0xA9, 0xCF, 0x11,
    0x8E, 0xE6, 0x00, 0xC0, 0x0C, 0x20, 0x53, 0x65,
  ];
  static const _asfAudioMediaGuid = <int>[
    0x40, 0x9E, 0x69, 0xF8, 0x4D, 0x5B, 0xCF, 0x11,
    0xA8, 0xFD, 0x00, 0x80, 0x5F, 0x5C, 0x44, 0x2B,
  ];

  static bool _isAsfGuid(Uint8List b, int off) => _matchGuid(b, off, _asfHdrGuid);

  static bool _matchGuid(Uint8List b, int off, List<int> guid) {
    if (off + 16 > b.length) return false;
    for (var i = 0; i < 16; i++) {
      if (b[off + i] != guid[i]) return false;
    }
    return true;
  }

  static AudioProbeResult _probeAsf(
    RandomAccessFile raf,
    int start,
    int fileLen,
    List<String> tags,
  ) {
    _addTag(tags, 'ASF');
    final head = _readAt(raf, start, math.min(16384, fileLen - start));
    if (head.length < 30) {
      return AudioProbeResult(container: 'WMA', codec: 'WMA', tagTypes: tags);
    }
    final hdrSize = _u64LE(head, 16).clamp(30, head.length);
    var pos = 30;
    var durationMs = 0;
    var bitrate = 0;
    var sampleRate = 0;
    var channels = 0;
    var bitsPerSample = 0;
    var codec = 'WMA';
    bool? lossless = false;

    while (pos + 24 <= hdrSize) {
      final objSize = _u64LE(head, pos + 16);
      if (objSize < 24 || pos + objSize > hdrSize) break;
      if (_matchGuid(head, pos, _asfFilePropGuid) && objSize >= 104) {
        final playDur100ns = _u64LE(head, pos + 64);
        final prerollMs = _u64LE(head, pos + 80);
        durationMs = math.max(0, (playDur100ns ~/ 10000) - prerollMs);
        bitrate = _u32LE(head, pos + 96);
      } else if (_matchGuid(head, pos, _asfStreamPropGuid) && objSize >= 78 + 16) {
        if (_matchGuid(head, pos + 24, _asfAudioMediaGuid)) {
          final wf = pos + 78;
          final fmtTag = _u16LE(head, wf);
          channels = _u16LE(head, wf + 2);
          sampleRate = _u32LE(head, wf + 4);
          final avgBytes = _u32LE(head, wf + 8);
          bitsPerSample = _u16LE(head, wf + 14);
          if (avgBytes > 0) bitrate = avgBytes * 8;
          if (fmtTag == 0x0163) {
            codec = 'WMA Lossless';
            lossless = true;
          } else if (fmtTag == 0x0162) {
            codec = 'WMA Pro';
            lossless = false;
            bitsPerSample = 0;
          } else {
            codec = 'WMA';
            lossless = false;
            bitsPerSample = 0;
          }
        }
      }
      pos += objSize;
    }

    return AudioProbeResult(
      container: 'WMA',
      codec: codec,
      bitrate: bitrate,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      channels: channels,
      durationMs: durationMs,
      lossless: lossless,
      tagTypes: tags,
    );
  }

  // ------------------------------------------------------------- 工具函数
  static bool? _guessLosslessByExt(String ext) => switch (ext) {
        'FLAC' || 'WAV' || 'AIFF' || 'AIF' || 'APE' || 'ALAC' || 'DSF' || 'DFF' => true,
        'MP3' || 'AAC' || 'OGG' || 'OPUS' => false,
        _ => null,
      };

  static void _addTag(List<String> tags, String t) {
    if (!tags.contains(t)) tags.add(t);
  }

  static Uint8List _readAt(RandomAccessFile raf, int offset, int length) {
    if (length <= 0) return Uint8List(0);
    raf.setPositionSync(offset);
    return raf.readSync(length);
  }

  static String _ascii(Uint8List b, int off, int len) {
    if (off < 0 || off + len > b.length) return '';
    final codes = <int>[];
    for (var i = 0; i < len; i++) {
      codes.add(b[off + i]);
    }
    return String.fromCharCodes(codes);
  }

  static int _syncSafe32(Uint8List b, int o) =>
      ((b[o] & 0x7F) << 21) |
      ((b[o + 1] & 0x7F) << 14) |
      ((b[o + 2] & 0x7F) << 7) |
      (b[o + 3] & 0x7F);

  static int _u16LE(Uint8List b, int o) => b[o] | (b[o + 1] << 8);
  static int _u16BE(Uint8List b, int o) => (b[o] << 8) | b[o + 1];

  static int _u32LE(Uint8List b, int o) =>
      b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | ((b[o + 3] & 0xFF) * 0x1000000);

  static int _u32BE(Uint8List b, int o) =>
      ((b[o] & 0xFF) * 0x1000000) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

  static int _i32LE(Uint8List b, int o) {
    final u = _u32LE(b, o);
    return u >= 0x80000000 ? u - 0x100000000 : u;
  }

  static int _u64LE(Uint8List b, int o) {
    final lo = _u32LE(b, o);
    final hi = _u32LE(b, o + 4);
    return hi * 0x100000000 + lo;
  }

  static int _u64BE(Uint8List b, int o) {
    final hi = _u32BE(b, o);
    final lo = _u32BE(b, o + 4);
    return hi * 0x100000000 + lo;
  }

  static int _readBits(Uint8List b, int bitOffset, int bitCount) {
    var val = 0;
    for (var k = 0; k < bitCount; k++) {
      final byteIdx = (bitOffset + k) >> 3;
      final bitIdx = 7 - ((bitOffset + k) & 7);
      if (byteIdx >= b.length) break;
      val = (val << 1) | ((b[byteIdx] >> bitIdx) & 1);
    }
    return val;
  }

  /// AIFF COMM 块中的 80-bit IEEE 754 扩展精度浮点数 → 整数采样率
  static int _ieee80ToInt(Uint8List b, int o) {
    if (o + 10 > b.length) return 0;
    final exp = ((b[o] & 0x7F) << 8) | b[o + 1];
    final hiMant = _u32BE(b, o + 2);
    final loMant = _u32BE(b, o + 6);
    if (exp == 0 && hiMant == 0 && loMant == 0) return 0;
    final mantissa = hiMant * 4294967296.0 + loMant.toDouble();
    final value = mantissa * math.pow(2.0, exp - 16383 - 63);
    return value.isFinite ? value.round() : 0;
  }
}

class _Mp4ProbeState {
  _Mp4ProbeState({required this.container});

  final String container;
  String codec = '';
  int sampleRate = 0;
  int bitsPerSample = 0;
  int channels = 0;
  int avgBitrate = 0;
  int mdatBytes = 0;
  int audioDurationMs = 0;
  int anyDurationMs = 0;
  int currentTrakDurationMs = 0;
  bool currentTrakIsAudio = false;
  bool? lossless;
}
