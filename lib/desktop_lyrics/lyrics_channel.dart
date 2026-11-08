import 'dart:async';
import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';

import '../models/models.dart';
import '../services/settings_service.dart';
import 'lyrics_ipc.dart';

/// 桌面歌词窗口与主窗口之间的通道抽象。
abstract class LyricsChannel {
  /// 来自主窗口的状态推送
  Stream<Map<String, dynamic>> get updates;

  /// 向主窗口发指令（toggle / next / lock / close / geometry / ready …）
  void send(String method, [dynamic args]);

  /// 当前进程是否独占这个窗口：
  /// true 时才可以安全调用 window_manager 去改无边框 / 置顶 / 透明等窗口属性。
  bool get ownsWindow;
}

/// 独立进程模式 —— 支持先挂载 `runApp` 再异步接入 [LyricsIpcClient]
/// （待连接完成前缓存 `ready` 与用户指令，连接建立瞬间自动冲刷发送）。
class SocketLyricsChannel implements LyricsChannel {
  SocketLyricsChannel([LyricsIpcClient? initialClient]) {
    if (initialClient != null) attach(initialClient);
  }

  LyricsIpcClient? _ipc;
  StreamSubscription<Map<String, dynamic>>? _sub;
  final _controller = StreamController<Map<String, dynamic>>.broadcast();
  final List<(String, dynamic)> _pendingCommands = [];

  void attach(LyricsIpcClient client) {
    _sub?.cancel();
    _ipc = client;
    _sub = client.states.listen(_controller.add);
    if (_pendingCommands.isNotEmpty) {
      final copy = List<(String, dynamic)>.from(_pendingCommands);
      _pendingCommands.clear();
      for (final (m, a) in copy) {
        send(m, a);
      }
    }
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
    await _controller.close();
  }

  @override
  Stream<Map<String, dynamic>> get updates => _controller.stream;

  @override
  void send(String method, [dynamic args]) {
    final ipc = _ipc;
    if (ipc == null) {
      // 保留 ready 或最新指令，待 IPC 握手完成即发出
      if (method == 'ready' && _pendingCommands.any((e) => e.$1 == 'ready')) {
        return;
      }
      _pendingCommands.add((method, args));
      return;
    }
    if (method == 'ready') {
      ipc.sendReady();
      return;
    }
    ipc.sendCommand(method, args);
  }

  @override
  bool get ownsWindow => true;
}

/// 同进程多窗口模式 —— 子窗口侧（兼容保留）
class MultiWindowLyricsChannel implements LyricsChannel {
  MultiWindowLyricsChannel() {
    DesktopMultiWindow.setMethodHandler((call, _) async {
      if (call.method == 'update') {
        final map =
            (jsonDecode(call.arguments as String) as Map).cast<String, dynamic>();
        _controller.add(map);
      }
      return null;
    });
  }

  final _controller = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get updates => _controller.stream;

  @override
  void send(String method, [dynamic args]) {
    DesktopMultiWindow.invokeMethod(0, method, args).catchError((_) => null);
  }

  /// 子窗口和主窗口共用一个进程：window_manager 在这里会操作到错误的窗口，禁止使用。
  @override
  bool get ownsWindow => false;
}

/// 歌词行与桌面歌词数据包编解码器（供主进程控制器与桌面歌词渲染窗口共用）
abstract final class LyricsPayloadCodec {
  static Map<String, Object?> encodeLine(LyricLine line) => {
        't': line.time.inMilliseconds,
        if (line.endTime != null) 'e': line.endTime!.inMilliseconds,
        'x': line.text,
        if (line.translation != null && line.translation!.isNotEmpty)
          'tr': line.translation,
        if (line.words.isNotEmpty)
          'w': [
            for (final w in line.words)
              [
                w.time.inMilliseconds,
                (w.endTime ?? w.time).inMilliseconds,
                w.text,
              ],
          ],
      };

  static LyricLine decodeLine(Map<String, dynamic> m) {
    final rawWords = m['w'];
    final words = <LyricWord>[
      if (rawWords is List)
        for (final item in rawWords)
          if (item is List && item.length >= 3)
            LyricWord(
              time: Duration(milliseconds: (item[0] as num).toInt()),
              endTime: Duration(milliseconds: (item[1] as num).toInt()),
              text: item[2].toString(),
            ),
    ];
    return LyricLine(
      time: Duration(milliseconds: (m['t'] as num?)?.toInt() ?? 0),
      endTime: m['e'] == null
          ? null
          : Duration(milliseconds: (m['e'] as num).toInt()),
      text: (m['x'] ?? '').toString(),
      translation: m['tr'] as String?,
      words: words,
    );
  }

  static Map<String, Object?> encodeStyle(SettingsService s) => {
        '_kind': 'style',
        'locked': s.desktopLyricLocked,
        'opaque': s.desktopLyricOpaque,
        'panelOpacity': s.desktopLyricPanelOpacity,
        'backdropBlur': s.desktopLyricBackdropBlur,
        'doubleLine': s.desktopLyricDoubleLine,
        'showTranslation': s.desktopLyricShowTranslation,
        'wordByWord': s.desktopLyricWordByWord,
        'switchAnimation': s.desktopLyricSwitchAnimation,
        'align': s.desktopLyricAlign.name,
        'fontSize': s.desktopLyricFontSize,
        'secondLineScale': s.desktopLyricSecondLineScale,
        'fontWeight': s.desktopLyricFontWeight,
        'playedColor': s.desktopLyricPlayedColor,
        'pendingColor': s.desktopLyricPendingColor,
        'strokeColor': s.desktopLyricStrokeColor,
        'strokeWidth': s.desktopLyricStrokeWidth,
      };

  static Map<String, Object?> encodeSong({
    required Song? song,
    required LyricSource lyrics,
    required bool hasTranslation,
  }) =>
      {
        '_kind': 'song',
        'songPath': song?.path ?? '',
        'lyricId': lyrics.id,
        'title': song?.title ?? '',
        'artist': song?.artist ?? '',
        'album': song?.album ?? '',
        'cover': song?.coverPath,
        'pureMusic': song != null && lyrics.isEmpty,
        'synced': lyrics.synced,
        'hasTranslation': hasTranslation,
        'lines': [for (final l in lyrics.lines) encodeLine(l)],
      };

  static Map<String, Object?> encodeSync({
    required bool playing,
    required Duration position,
    required int offsetMs,
    required double playbackRate,
  }) =>
      {
        '_kind': 'sync',
        'playing': playing,
        'posMs': position.inMilliseconds,
        'offsetMs': offsetMs,
        'rate': playbackRate,
        'sentAt': DateTime.now().millisecondsSinceEpoch,
      };

  static Map<String, Object?> encodeFullSnapshot({
    required Song? song,
    required LyricSource lyrics,
    required bool hasTranslation,
    required bool playing,
    required Duration position,
    required SettingsService settings,
  }) =>
      {
        '_kind': 'full',
        'song': encodeSong(
          song: song,
          lyrics: lyrics,
          hasTranslation: hasTranslation,
        ),
        'sync': encodeSync(
          playing: playing,
          position: position,
          offsetMs: settings.lyricOffsetMs,
          playbackRate: settings.playbackRate,
        ),
        'style': encodeStyle(settings),
      };
}
