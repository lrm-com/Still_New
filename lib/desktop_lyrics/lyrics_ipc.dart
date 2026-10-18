/// 桌面歌词主进程 ⇄ 子进程的控制通道。
///
/// ## 为什么不用 stdin / stdout
///
/// 旧实现把 JSON 行塞在子进程的标准输入输出里，在 Windows 上会稳定失败：
/// Flutter 的 Windows runner 是 GUI 子系统程序，`wWinMain` 一开始就会
/// `AttachConsole(ATTACH_PARENT_PROCESS)`（父进程带控制台时成功），Debug + 调试器
/// 在场时还会 `AllocConsole()`。两条路径都会重绑进程的标准句柄，
/// `Process.start` 通过 `STARTF_USESTDHANDLES` 传进去的管道读端当场作废，
/// 子进程的 `stdin` 立刻 EOF。再加上 runner 自己会往 stdout 打日志，
/// 标准流从来就不是一条干净的通道。
///
/// 现在改成：父进程在 **127.0.0.1 的随机端口**（`port 0` 由内核分配）起一个
/// 只接受一条连接的 TCP 服务端，把 `--ipc=127.0.0.1:<port> --token=<一次性令牌>`
/// 传给子进程。令牌防的是同机其它进程抢连（回环端口谁都能连）。
///
/// ## 协议
///
/// 换行分隔的 JSON，每条消息都有 `t`（类型）和 `v`（协议版本）：
///
/// | 方向 | 消息 | 说明 |
/// |---|---|---|
/// | 子 → 父 | `{"t":"hello","v":2,"token":…,"pid":…}` | 连上后第一条，必须在 3 秒内 |
/// | 父 → 子 | `{"t":"welcome","v":2}` / `{"t":"reject","reason":…}` | 校验结果 |
/// | 子 → 父 | `{"t":"ready"}` | 窗口已经画出第一帧 |
/// | 父 → 子 | `{"t":"state","d":{…}}` | 歌词 / 样式快照 |
/// | 子 → 父 | `{"t":"cmd","m":"next","a":…}` | 用户在歌词窗口上的操作 |
/// | 父 → 子 | `{"t":"ping"}` → 子 → 父 `{"t":"pong"}` | 心跳，互相确认对方还活着 |
/// | 父 → 子 | `{"t":"bye"}` | 正常关闭 |
///
/// 两侧都只在「连接断开」或「心跳超时」时才收尾 —— 再也没有
/// 「某个标准流 EOF 就 `exit(0)`」这种一碰就碎的规则。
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
  static const String cmd = 'cmd';
  static const String ping = 'ping';
  static const String pong = 'pong';
  static const String bye = 'bye';
}

/// 子进程退出码 —— 父进程据此给出人话错误，而不是笼统的「启动失败」。
abstract final class LyricsExitCode {
  /// 收到 `bye`，正常收尾
  static const int ok = 0;

  /// 命令行里没有 `--ipc=` / `--token=`
  static const int badArgs = 10;

  /// 连不上父进程的回环端口（防火墙 / 安全软件拦了本机回环）
  static const int connectFailed = 11;

  /// 令牌或协议版本不匹配（多半是新旧版本混跑）
  static const int rejected = 12;

  /// 连接断了或心跳超时 —— 父进程多半已经没了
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

  /// 把 socket 的字节流切成一条条 JSON 消息（容忍半包 / 粘包）
  static Stream<Map<String, dynamic>> frames(Stream<List<int>> raw) => raw
      // socket 实际是 Stream<Uint8List>，不 cast 的话 utf8.decoder 会类型错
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

  /// 子进程挂了 / 连接断了（只会触发一次）
  void Function()? onDisconnect;
  bool _disconnectFired = false;

  bool get connected => _client != null;

  /// 来自子进程的消息（已剔除握手与心跳）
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
          // 第一条必须是合法 hello，否则直接断开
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

  void send(Map<String, Object?> msg) {
    final socket = _client;
    if (socket == null) return;
    try {
      socket.write(LyricsWire.encode(msg));
    } catch (_) {
      _dropped();
    }
  }

  /// 推一帧歌词状态
  void sendState(Map<String, Object?> payload) =>
      send({'t': LyricsMsg.state, 'd': payload});

  /// 请求子进程自行退出
  void sendBye() => send({'t': LyricsMsg.bye});

  Future<void> dispose() async {
    final socket = _client;
    // 自己收摊也算「连接没了」，让看护方拿到一致的通知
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

  /// 父进程推过来的状态快照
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
    int attempts = 5,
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
        rethrow; // 握手被拒不重试：重试也没用
      } catch (e) {
        lastError = e;
        await Future<void>.delayed(const Duration(milliseconds: 220));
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
          const Duration(seconds: 3), () => const {'t': 'timeout'}),
    ]);
    if (reply['t'] == LyricsMsg.welcome) {
      _petWatchdog();
      onStage?.call('握手完成');
      return;
    }
    final reason = reply['t'] == 'timeout'
        ? '3 秒内没等到 welcome'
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

/// 解析 `--ipc=host:port` / `--token=…`
class LyricsIpcArgs {
  const LyricsIpcArgs({required this.host, required this.port, required this.token});

  final String host;
  final int port;
  final String token;

  static LyricsIpcArgs? parse(List<String> args) {
    String? endpoint;
    String? token;
    for (final a in args) {
      if (a.startsWith('--ipc=')) endpoint = a.substring(6);
      if (a.startsWith('--token=')) token = a.substring(8);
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
    );
  }
}
