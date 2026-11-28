import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/audio/audio_engine.dart';
import 'package:still/ui/widgets/spectrum.dart';

class _SpectrumEngine implements AudioEngine, SpectrumDemand {
  int samples = 0;
  int consumers = 0;
  @override
  void Function() acquireSpectrum() {
    consumers++;
    return () => consumers--;
  }
  @override
  bool get supportsSpectrum => true;
  @override
  Spectrum? readSpectrum(int bars) {
    samples++;
    return Float64List(bars);
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('spectrum samples at 30Hz and stops when muted or paused', (tester) async {
    final engine = _SpectrumEngine();
    Widget view({required bool enabled, required bool playing}) => MaterialApp(
      home: TickerMode(enabled: enabled, child: Center(
        child: SpectrumView(engine: engine, playing: playing))),
    );
    await tester.pumpWidget(view(enabled: true, playing: true));
    expect(engine.consumers, 1);
    await tester.pump(const Duration(milliseconds: 200));
    expect(engine.samples, inInclusiveRange(5, 7));
    await tester.pumpWidget(view(enabled: false, playing: true));
    expect(engine.consumers, 0);
    final muted = engine.samples;
    await tester.pump(const Duration(milliseconds: 200));
    expect(engine.samples, muted);
    await tester.pumpWidget(view(enabled: true, playing: false));
    await tester.pump(const Duration(milliseconds: 200));
    expect(engine.samples, muted);
    await tester.pumpWidget(const SizedBox());
    expect(engine.consumers, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('engine replacement and hidden lifecycle release FFT demand', (tester) async {
    final first = _SpectrumEngine(); final second = _SpectrumEngine();
    Widget view(AudioEngine engine) => MaterialApp(home: SpectrumView(
      engine: engine, playing: true));
    await tester.pumpWidget(view(first)); expect(first.consumers, 1);
    await tester.pumpWidget(view(second));
    expect(first.consumers, 0); expect(second.consumers, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(); expect(second.consumers, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(); expect(second.consumers, 1);
    await tester.pumpWidget(const SizedBox()); expect(second.consumers, 0);
  });
}
