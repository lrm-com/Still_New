import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:still/audio/audio_engine.dart';
import 'package:still/audio/player_service.dart';
import 'package:still/models/models.dart';
import 'package:still/services/lyrics_service.dart';
import 'package:still/services/settings_service.dart';

class _Engine implements AudioEngine {
  final positions = StreamController<Duration>.broadcast(sync: true);
  final durations = StreamController<Duration>.broadcast(sync: true);
  final statuses = StreamController<bool>.broadcast(sync: true);
  final completions = StreamController<void>.broadcast(sync: true);
  final calls = <String>[];
  final openedPaths = <String>[];
  Completer<void>? opening;
  @override
  Stream<Duration> get positionStream => positions.stream;
  @override
  Stream<Duration> get durationStream => durations.stream;
  @override
  Stream<bool> get playingStream => statuses.stream;
  @override
  Stream<void> get completedStream => completions.stream;
  @override
  Future<void> init() async {}
  @override
  Future<void> dispose() async {
    calls.add('dispose');
    await positions.close();
    await durations.close();
    await statuses.close();
    await completions.close();
  }

  @override
  Future<void> open(String path, {bool autoPlay = true}) async {
    openedPaths.add(path);
    calls.add('open');
    await opening?.future;
    calls.add('opened');
  }

  @override
  Future<void> setSpeed(double speed) async {
    calls.add('speed');
  }

  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> applyEq({
    required bool enabled,
    required List<double> gains,
    required double preamp,
  }) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Lyrics extends LyricsService {
  Completer<List<LyricSource>>? loading;
  @override
  Future<List<LyricSource>> load(Song song) async =>
      await loading?.future ?? [];
}

Song _song([String path = 'test.mp3']) => Song(
  path: path,
  title: 'Test',
  artistsRaw: '',
  album: '',
  albumArtist: '',
  trackNumber: 0,
  discNumber: 0,
  year: null,
  duration: const Duration(seconds: 30),
  coverPath: null,
  dateAdded: DateTime(2026),
  dateModified: DateTime(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SettingsService settings;
  late _Engine engine;
  late _Lyrics lyrics;
  late PlayerService player;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await SettingsService.create();
    engine = _Engine();
    lyrics = _Lyrics();
    player = PlayerService(settings, lyrics, engineFactory: () => engine);
    await player.init();
    engine.calls.clear();
  });
  tearDown(() async {
    await player.shutdown();
    player.dispose();
    settings.dispose();
  });

  test(
    'shutdown drains an in-flight open and rejects subsequent commands',
    () async {
      engine.opening = Completer<void>();
      final opening = player.playSong(_song());
      await Future<void>.delayed(Duration.zero);
      expect(engine.calls, ['open']);
      final closing = player.shutdown();
      expect(identical(closing, player.shutdown()), isTrue);
      await player.setRate(1.5);
      engine.opening!.complete();
      await opening;
      await closing;
      expect(engine.calls, ['open', 'opened', 'dispose']);
      expect(engine.positions.hasListener, isFalse);
    },
  );

  test('late lyric results cannot publish after shutdown', () async {
    lyrics.loading = Completer<List<LyricSource>>();
    final opening = player.playSong(_song());
    await Future<void>.delayed(Duration.zero);
    await player.shutdown();
    lyrics.loading!.complete([
      LyricSource(
        id: 'late',
        label: 'late',
        kind: 'local',
        lines: [LyricLine(time: Duration.zero, text: 'Late')],
      ),
    ]);
    await opening;
    expect(player.lyrics.isEmpty, isTrue);
  });

  test(
    'rapid track changes skip obsolete opens waiting in the command queue',
    () async {
      engine.opening = Completer<void>();
      final first = player.playSong(_song('first.mp3'));
      await Future<void>.delayed(Duration.zero);
      final skipped = player.playSong(_song('skipped.mp3'));
      final latest = player.playSong(_song('latest.mp3'));
      engine.opening!.complete();
      await Future.wait([first, skipped, latest]);
      expect(engine.openedPaths, ['first.mp3', 'latest.mp3']);
      expect(player.current?.path, 'latest.mp3');
    },
  );

  test(
    'position and lyric-line signals do not notify the whole player',
    () async {
      player.selectLyricSource(
        LyricSource(
          id: 'lines',
          label: 'lines',
          kind: 'local',
          lines: [
            LyricLine(time: Duration.zero, text: 'One'),
            LyricLine(time: const Duration(seconds: 2), text: 'Two'),
          ],
        ),
      );
      var broad = 0;
      var lines = 0;
      player.addListener(() => broad++);
      player.currentLine.addListener(() => lines++);
      engine.positions.add(const Duration(seconds: 1));
      engine.positions.add(const Duration(seconds: 2));
      expect(broad, 0);
      expect(lines, 1);
      expect(player.currentLine.value?.text, 'Two');
      expect(player.positionNotifier.value, const Duration(seconds: 2));
      engine.statuses.add(true);
      expect(broad, 1);
    },
  );
}
