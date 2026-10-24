import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:still/desktop_lyrics/lyrics_channel.dart';
import 'package:still/desktop_lyrics/lyrics_ipc.dart';
import 'package:still/models/models.dart';

/// 桌面歌词控制通道（回环 TCP）的协议测试。
///
/// 这些用例全部跑**真实的 socket**，不是 mock —— 旧的 stdio 通道之所以能在
/// Windows 上静默挂掉半年，正是因为通道层从来没有被测过。
void main() {
  group('LyricsIpc 握手', () {
    test('正常握手：welcome → ready → state → cmd 全链路', () async {
      final server = await LyricsIpcServer.bind();
      addTearDown(server.dispose);

      final fromChild = <Map<String, dynamic>>[];
      server.messages.listen(fromChild.add);

      final client = await LyricsIpcClient.connect(
        host: '127.0.0.1',
        port: server.port,
        token: server.token,
      );
      addTearDown(client.close);

      expect(await server.waitForClient(const Duration(seconds: 2)), isTrue);

      final states = <Map<String, dynamic>>[];
      client.states.listen(states.add);

      client.sendReady();
      client.sendCommand('lock', true);
      server.sendState({'lyric': '测试歌词', 'playing': true});

      await _settle();

      expect(fromChild.map((e) => e['t']),
          containsAllInOrder([LyricsMsg.hello, LyricsMsg.ready, LyricsMsg.cmd]));
      final cmd = fromChild.firstWhere((e) => e['t'] == LyricsMsg.cmd);
      expect(cmd['m'], 'lock');
      expect(cmd['a'], true);
      expect(states.single['lyric'], '测试歌词');
    });

    test('令牌不对：连接被拒，抛 rejected', () async {
      final server = await LyricsIpcServer.bind();
      addTearDown(server.dispose);

      await expectLater(
        LyricsIpcClient.connect(
          host: '127.0.0.1',
          port: server.port,
          token: 'wrong-token',
        ),
        throwsA(isA<LyricsIpcException>()
            .having((e) => e.exitCode, 'exitCode', LyricsExitCode.rejected)),
      );
      expect(await server.waitForClient(const Duration(milliseconds: 300)),
          isFalse);
    });

    test('只接受一条连接：后来者直接断开', () async {
      final server = await LyricsIpcServer.bind();
      addTearDown(server.dispose);

      final first = await LyricsIpcClient.connect(
        host: '127.0.0.1',
        port: server.port,
        token: server.token,
      );
      addTearDown(first.close);

      final second = await Socket.connect('127.0.0.1', server.port);
      var closed = false;
      second.listen((_) {}, onDone: () => closed = true);
      await _settle();
      expect(closed, isTrue, reason: '第二条连接应当被服务端拒绝');
    });
  });

  group('LyricsIpc 生命周期', () {
    test('收到 bye → 以 ok(0) 结束', () async {
      final server = await LyricsIpcServer.bind();
      addTearDown(server.dispose);
      final client = await LyricsIpcClient.connect(
        host: '127.0.0.1',
        port: server.port,
        token: server.token,
      );

      server.sendBye();
      expect(await client.closed.timeout(const Duration(seconds: 2)),
          LyricsExitCode.ok);
    });

    test('父进程消失 → 以 linkLost(13) 结束，并触发 onDisconnect', () async {
      final server = await LyricsIpcServer.bind();
      var disconnected = false;
      server.onDisconnect = () => disconnected = true;

      final client = await LyricsIpcClient.connect(
        host: '127.0.0.1',
        port: server.port,
        token: server.token,
      );

      await server.dispose();
      expect(await client.closed.timeout(const Duration(seconds: 2)),
          LyricsExitCode.linkLost);
      // 服务端自己 dispose 时也应当察觉连接没了
      await _settle();
      expect(disconnected, isTrue);
    });

    test('心跳：只要父进程在 ping，子进程就不会因为没数据而自杀', () async {
      final server =
          await LyricsIpcServer.bind(pingInterval: const Duration(milliseconds: 60));
      addTearDown(server.dispose);
      final client = await LyricsIpcClient.connect(
        host: '127.0.0.1',
        port: server.port,
        token: server.token,
        linkTimeout: const Duration(milliseconds: 300),
      );
      addTearDown(client.close);

      var done = false;
      unawaited(client.closed.then((_) => done = true));
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(done, isFalse, reason: '心跳期间不应判定链路丢失');
    });

    test('心跳停了 → linkTimeout 后判定 linkLost', () async {
      final server = await LyricsIpcServer.bind(
          pingInterval: const Duration(seconds: 30)); // 实际上不发 ping
      addTearDown(server.dispose);
      final client = await LyricsIpcClient.connect(
        host: '127.0.0.1',
        port: server.port,
        token: server.token,
        linkTimeout: const Duration(milliseconds: 250),
      );

      expect(await client.closed.timeout(const Duration(seconds: 2)),
          LyricsExitCode.linkLost);
    });
  });

  group('LyricsIpc 编解码与参数', () {
    test('每条消息都带协议版本，坏行被忽略', () {
      final line = LyricsWire.encode({'t': LyricsMsg.ping});
      expect(line.endsWith('\n'), isTrue);
      final back = LyricsWire.decode(line);
      expect(back!['v'], kLyricsProtocolVersion);
      expect(LyricsWire.decode('这不是 JSON'), isNull);
      expect(LyricsWire.decode(''), isNull);
      expect(LyricsWire.decode('{坏了'), isNull);
    });

    test('--ipc/--token 解析', () {
      final a = LyricsIpcArgs.parse(
          ['--desktop-lyrics', '--ipc=127.0.0.1:54321', '--token=abc']);
      expect(a, isNotNull);
      expect(a!.host, '127.0.0.1');
      expect(a.port, 54321);
      expect(a.token, 'abc');

      expect(LyricsIpcArgs.parse(['--desktop-lyrics']), isNull);
      expect(LyricsIpcArgs.parse(['--ipc=127.0.0.1:1']), isNull);
      expect(LyricsIpcArgs.parse(['--ipc=bad', '--token=t']), isNull);
    });

    test('退出码都有人话解释', () {
      for (final code in [0, 10, 11, 12, 13, 14, 255]) {
        expect(LyricsExitCode.describe(code), isNotEmpty);
      }
    });

    test('waitForReady 记忆先到达的 ready 信号，且支持 visibility 热显隐与 --init 快照', () async {
      final server = await LyricsIpcServer.bind();
      addTearDown(server.dispose);

      final client = await LyricsIpcClient.connect(
        host: '127.0.0.1',
        port: server.port,
        token: server.token,
      );
      addTearDown(client.close);

      // 模拟子进程在父进程调用 waitForReady 之前就发出了 ready
      client.sendReady();
      await _settle();
      expect(server.isReady, isTrue);
      expect(await server.waitForReady(const Duration(milliseconds: 50)), isTrue);

      // 热驻留显隐切换帧
      final incoming = <Map<String, dynamic>>[];
      client.states.listen(incoming.add);
      server.sendVisibility(false);
      server.sendVisibility(true);
      await _settle();
      expect(
        incoming.where((e) => e['_kind'] == 'visibility').map((e) => e['visible']),
        [false, true],
      );

      // `--init=` CLI 快照与逐字行编解码往返一致
      final line = LyricLine(
        time: const Duration(milliseconds: 1200),
        endTime: const Duration(milliseconds: 3600),
        text: 'Hello Still',
        translation: '你好',
        words: const [
          LyricWord(
            time: Duration(milliseconds: 1200),
            endTime: Duration(milliseconds: 2100),
            text: 'Hello ',
          ),
          LyricWord(
            time: Duration(milliseconds: 2100),
            endTime: Duration(milliseconds: 3600),
            text: 'Still',
          ),
        ],
      );
      final encodedLine = LyricsPayloadCodec.encodeLine(line);
      final initArg = LyricsWire.encodeInitArg({'line': encodedLine});
      final parsed = LyricsIpcArgs.parse([
        '--desktop-lyrics',
        '--ipc=127.0.0.1:54321',
        '--token=abc',
        '--init=$initArg',
      ]);
      expect(parsed?.initPayload, isNotNull);
      final decodedLine = LyricsPayloadCodec.decodeLine(
        (parsed!.initPayload!['line'] as Map).cast<String, dynamic>(),
      );
      expect(decodedLine.text, 'Hello Still');
      expect(decodedLine.translation, '你好');
      expect(decodedLine.words.length, 2);
      expect(decodedLine.words.last.endTime, const Duration(milliseconds: 3600));
    });
  });
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 250));
