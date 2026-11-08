import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/audio/audio_engine.dart';
import 'package:still/ui/widgets/spectrum.dart';

class _SpectrumEngine implements AudioEngine {
  int samples = 0;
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
    await tester.pump(const Duration(milliseconds: 200));
    expect(engine.samples, inInclusiveRange(5, 7));
    await tester.pumpWidget(view(enabled: false, playing: true));
    final muted = engine.samples;
    await tester.pump(const Duration(milliseconds: 200));
    expect(engine.samples, muted);
    await tester.pumpWidget(view(enabled: true, playing: false));
    await tester.pump(const Duration(milliseconds: 200));
    expect(engine.samples, muted);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}
