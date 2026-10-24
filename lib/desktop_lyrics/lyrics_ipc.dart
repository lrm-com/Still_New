/// 桌面歌词主进程 ⇄ 子进程的控制通道（127.0.0.1 回环 TCP，换行分隔 JSON）。
///
/// 协议在 v2 基础上支持：
/// * 握手：`hello(token)` → `welcome` / `reject`
/// * 就绪：`ready`（服务端内置状态位记忆，彻底消除广播流订阅晚于消息到达的丢包竞态）
/// * 数据推送：
///   - `state`（兼容单帧状态及复合消息下发）
///   - `visibility`（常驻热进程显隐切换，实现 `<10ms` 秒开）
/// * 反向指令：`cmd(m, a)`
/// * 保活与收尾：`ping` / `pong` / `bye`
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

const int kLyricsProtocolVersion = 2;

/// 消息类型
abstract final class LyricsMsg {
  static const String hello = 'hello';
  static const String welcome = 'welcome';
  static const String reject = 'reject';
  static const String ready = 'ready';
  static const String state = 'state';
  static const String visibility = 'visibility';
  static const String cmd = 'cmd';
  static const String ping = 'ping';
  static const String pong = 'pong';
  static const String bye = 'bye';
}

/// 子进程退出码 —— 父进程据此给出可读错误诊断。
abstract final class LyricsExitCode {
  /// 收到 `bye`，正常收尾
  static const int ok = 0;

  /// 命令行里没有 `--ipc=` / `--token=`
  static const int badArgs = 10;

  /// 连不上父进程的回环端口
  static const int connectFailed = 11;

  /// 令牌或协议版本不匹配
  static const int rejected = 12;

  /// 连接断了或心跳超时 —— 父进程已退出
  static const int linkLost = 13;

  /// 窗口初始化本身抛了异常
  static const int startupError = 14;

  static String describe(int code) => switch (code) {
        ok => '正常退出',
        badArgs => '子进程没拿到控制通道参数',
        connectFailed => '子进程连不上本机控制端口（检查安全软件是否拦截了 127.0.0.1 回环连接）',
        rejected => '控制通道握手被拒（令牌/协议版本不匹配，请重新编译后再试）',
        linkLost => '控制通道断开',
        startupError => '子进程窗口初始化失败（详见 still-lyrics.log）',
        _ => '异常退出（code=$code）',
      };
}

/// 一行 JSON 编解码（两侧共用，顺带保证所有消息都带版本号）
abstract final class LyricsWire {
  static String encode(Map<String, Object?> msg) =>
      '${jsonEncode({'v': kLyricsProtocolVersion, ...msg})}\n';

  static Map<String, dynamic>? decode(String line) {
    final s = line.trim();
    if (s.isEmpty || !s.startsWith('{')) return null;
    try {
      final m = jsonDecode(s);
      return m is Map ? m.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }

  /// CLI `--init=<base64Url>` 首帧快照编解码
  static String encodeInitArg(Map<String, Object?> payload) =>
      base64Url.encode(utf8.encode(jsonEncode(payload)));

  static Map<String, dynamic>? decodeInitArg(String raw) {
    try {
      final normalized = base64Url.normalize(raw);
      final decoded = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } catch (_) {}
    return null;
  }

  /// 把 socket 的字节流切成一条条 JSON 消息（容忍半包 / 粘包）
  static Stream<Map<String, dynamic>> frames(Stream<List<int>> raw) => raw
      .cast<List<int>>()
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .map(decode)
      .where((m) => m != null)
      .cast<Map<String, dynamic>>();
}

/// ---------------------------------------------------------------- 父进程侧
class LyricsIpcServer {
  LyricsIpcServer._(this._server, this.token);

  final ServerSocket _server;

  /// 一次性令牌：只有带着它的连接才会被接受
  final String token;

  int get port => _server.port;
  String get host => _server.address.address;

  Socket? _client;
  StreamSubscription<Map<String, dynamic>>? _sub;
  StreamSubscription<Socket>? _accepts;
  Timer? _ping;

  final _messages = StreamController<Map<String, dynamic>>.broadcast();
  final _handshake = Completer<void>();
  final _ready = Completer<void>();

  /// 子进程挂了 / 连接断了（只会触发一次）
  void Function()? onDisconnect;
  bool _disconnectFired = false;

  bool get connected => _client != null;
  bool get isReady => _ready.isCompleted;

  /// 来自子进程的消息（已剔除心跳）
  Stream<Map<String, dynamic>> get messages => _messages.stream;

  /// 心跳间隔（测试里可调小）
  Duration _pingInterval = const Duration(seconds: 2);

  static Future<LyricsIpcServer> bind({
    Duration pingInterval = const Duration(seconds: 2),
  }) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final rnd = Random.secure();
    final token =
        base64Url.encode(List<int>.generate(18, (_) => rnd.nextInt(256)));
    final ipc = LyricsIpcServer._(server, token).._pingInterval = pingInterval;
    ipc._listen();
    return ipc;
  }

  void _listen() {
    _accepts = _server.listen((socket) {
      if (_client != null) {
        // 已经有子进程连上了，后来的一律拒绝（防止同机其它进程插队）
        socket.destroy();
        return;
      }
      socket.setOption(SocketOption.tcpNoDelay, true);
      _bind(socket);
    });
  }

  void _bind(Socket socket) {
    var greeted = false;
    _sub = LyricsWire.frames(socket).listen(
      (msg) {
        final type = msg['t'];
        if (!greeted) {
          if (type != LyricsMsg.hello ||
              msg['token'] != token ||
              msg['v'] != kLyricsProtocolVersion) {
            socket.write(LyricsWire.encode({
              't': LyricsMsg.reject,
              'reason': type != LyricsMsg.hello
                  ? '第一条消息不是 hello'
                  : (msg['token'] != token ? '令牌不匹配' : '协议版本不匹配'),
            }));
            socket.flush().whenComplete(socket.destroy);
            return;
          }
          greeted = true;
          _client = socket;
          socket.write(LyricsWire.encode({'t': LyricsMsg.welcome}));
          _startPing();
          if (!_handshake.isCompleted) _handshake.complete();
          _messages.add(msg);
          return;
        }
        if (type == LyricsMsg.pong) return;
        if (type == LyricsMsg.ready && !_ready.isCompleted) {
          _ready.complete();
        }
        _messages.add(msg);
      },
      onError: (_) => _dropped(),
      onDone: _dropped,
      cancelOnError: false,
    );
  }

  void _startPing() {
    _ping?.cancel();
    _ping = Timer.periodic(_pingInterval, (_) => send({'t': LyricsMsg.ping}));
  }

  void _dropped() {
    _ping?.cancel();
    _ping = null;
    _client = null;
    if (_disconnectFired) return;
    _disconnectFired = true;
    onDisconnect?.call();
  }

  /// 等子进程完成握手
  Future<bool> waitForClient(Duration timeout) async {
    if (_handshake.isCompleted) return true;
    await Future.any([
      _handshake.future,
      Future<void>.delayed(timeout),
    ]);
    return _handshake.isCompleted;
  }

  /// 等子进程上报首帧 `ready`（即使 `ready` 在调用本方法前已到达也会立即返回 `true`）
  Future<bool> waitForReady(Duration timeout) async {
    if (_ready.isCompleted) return true;
    await Future.any([
      _ready.future,
      Future<void>.delayed(timeout),
    ]);
    return _ready.isCompleted;
  }

  void send(Map<String, Object?> msg) {
    final socket = _client;
    if (socket == null) return;
    try {
      socket.write(LyricsWire.encode(msg));
    } catch (_) {
      _dropped();
    }
  }

  /// 推送状态数据帧
  void sendState(Map<String, Object?> payload) =>
      send({'t': LyricsMsg.state, 'd': payload});

  /// 控制热驻留子进程显隐（无需销毁重建进程）
  void sendVisibility(bool visible) =>
      send({'t': LyricsMsg.visibility, 'visible': visible});

  /// 请求子进程自行退出
  void sendBye() => send({'t': LyricsMsg.bye});

  Future<void> dispose() async {
    final socket = _client;
    _dropped();
    await _sub?.cancel();
    _sub = null;
    await _accepts?.cancel();
    _accepts = null;
    try {
      socket?.destroy();
    } catch (_) {}
    try {
      await _server.close();
    } catch (_) {}
    if (!_messages.isClosed) await _messages.close();
  }
}

/// ---------------------------------------------------------------- 子进程侧
class LyricsIpcClient {
  LyricsIpcClient._(this._socket, this.linkTimeout);

  final Socket _socket;

  /// 多久收不到任何消息就认定父进程没了（父进程每 2 秒发一次 ping）
  final Duration linkTimeout;

  final _states = StreamController<Map<String, dynamic>>.broadcast();
  final _closed = Completer<int>();
  Timer? _watchdog;
  StreamSubscription<Map<String, dynamic>>? _sub;

  /// 父进程推过来的状态快照（含 `visibility` 控制帧）
  Stream<Map<String, dynamic>> get states => _states.stream;

  /// 通道结束：值是建议的退出码（[LyricsExitCode]）
  Future<int> get closed => _closed.future;

  /// 连接父进程并完成握手。失败时抛 [LyricsIpcException]。
  static Future<LyricsIpcClient> connect({
    required String host,
    required int port,
    required String token,
    Duration linkTimeout = const Duration(seconds: 12),
    Duration connectTimeout = const Duration(seconds: 3),
    int attempts = 8,
    void Function(String stage)? onStage,
  }) async {
    Object? lastError;
    for (var i = 0; i < attempts; i++) {
      try {
        onStage?.call('connect #${i + 1} → $host:$port');
        final socket = await Socket.connect(host, port, timeout: connectTimeout);
        socket.setOption(SocketOption.tcpNoDelay, true);
        final client = LyricsIpcClient._(socket, linkTimeout);
        await client._handshake(token, onStage);
        return client;
      } on LyricsIpcException {
        rethrow; // 握手被拒不重试
      } catch (e) {
        lastError = e;
        await Future<void>.delayed(const Duration(milliseconds: 160));
      }
    }
    throw LyricsIpcException(
      LyricsExitCode.connectFailed,
      '连接 $host:$port 失败（试了 $attempts 次）：$lastError',
    );
  }

  Future<void> _handshake(String token, void Function(String)? onStage) async {
    final welcome = Completer<Map<String, dynamic>>();
    _sub = LyricsWire.frames(_socket).listen(
      (msg) {
        _petWatchdog();
        switch (msg['t']) {
          case LyricsMsg.welcome:
            if (!welcome.isCompleted) welcome.complete(msg);
          case LyricsMsg.reject:
            if (!welcome.isCompleted) welcome.complete(msg);
          case LyricsMsg.ping:
            send({'t': LyricsMsg.pong});
          case LyricsMsg.state:
            final d = msg['d'];
            if (d is Map) _states.add(d.cast<String, dynamic>());
          case LyricsMsg.visibility:
            _states.add({
              '_kind': 'visibility',
              'visible': msg['visible'] == true,
            });
          case LyricsMsg.bye:
            _finish(LyricsExitCode.ok);
        }
      },
      onError: (_) => _finish(LyricsExitCode.linkLost),
      onDone: () => _finish(LyricsExitCode.linkLost),
      cancelOnError: false,
    );

    send({'t': LyricsMsg.hello, 'token': token, 'pid': pid});
    onStage?.call('hello 已发出，等 welcome');

    final reply = await Future.any([
      welcome.future,
      Future<Map<String, dynamic>>.delayed(
          const Duration(seconds: 4), () => const {'t': 'timeout'}),
    ]);
    if (reply['t'] == LyricsMsg.welcome) {
      _petWatchdog();
      onStage?.call('握手完成');
      return;
    }
    final reason = reply['t'] == 'timeout'
        ? '4 秒内没等到 welcome'
        : '被拒绝：${reply['reason']}';
    await _dispose();
    throw LyricsIpcException(LyricsExitCode.rejected, reason);
  }

  void _petWatchdog() {
    _watchdog?.cancel();
    _watchdog = Timer(linkTimeout, () => _finish(LyricsExitCode.linkLost));
  }

  void send(Map<String, Object?> msg) {
    try {
      _socket.write(LyricsWire.encode(msg));
    } catch (_) {
      _finish(LyricsExitCode.linkLost);
    }
  }

  /// 上报「窗口已经画出来了」
  void sendReady() => send({'t': LyricsMsg.ready});

  /// 上报用户操作
  void sendCommand(String method, [Object? args]) =>
      send({'t': LyricsMsg.cmd, 'm': method, 'a': args});

  void _finish(int code) {
    if (_closed.isCompleted) return;
    _closed.complete(code);
    unawaited(_dispose());
  }

  Future<void> _dispose() async {
    _watchdog?.cancel();
    _watchdog = null;
    await _sub?.cancel();
    _sub = null;
    try {
      _socket.destroy();
    } catch (_) {}
    if (!_states.isClosed) await _states.close();
  }

  Future<void> close() async {
    _finish(LyricsExitCode.ok);
  }
}

class LyricsIpcException implements Exception {
  LyricsIpcException(this.exitCode, this.message);

  final int exitCode;
  final String message;

  @override
  String toString() => 'LyricsIpcException($exitCode): $message';
}

/// 解析 `--ipc=host:port` / `--token=…` / `--init=…`
class LyricsIpcArgs {
  const LyricsIpcArgs({
    required this.host,
    required this.port,
    required this.token,
    this.initPayload,
  });

  final String host;
  final int port;
  final String token;
  final Map<String, dynamic>? initPayload;

  static LyricsIpcArgs? parse(List<String> args) {
    String? endpoint;
    String? token;
    Map<String, dynamic>? initPayload;
    for (final a in args) {
      if (a.startsWith('--ipc=')) endpoint = a.substring(6);
      if (a.startsWith('--token=')) token = a.substring(8);
      if (a.startsWith('--init=')) {
        initPayload = LyricsWire.decodeInitArg(a.substring(7));
      }
    }
    if (endpoint == null || token == null) return null;
    final i = endpoint.lastIndexOf(':');
    if (i <= 0) return null;
    final port = int.tryParse(endpoint.substring(i + 1));
    if (port == null) return null;
    return LyricsIpcArgs(
      host: endpoint.substring(0, i),
      port: port,
      token: token,
      initPayload: initPayload,
    );
  }
}
