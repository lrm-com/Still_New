import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../audio/audio_engine.dart';
import '../../audio/media_kit_engine.dart';
import '../../audio/player_service.dart';
import '../../services/settings_service.dart';
import '../widgets/spectrum.dart';
import '../widgets/still_slider.dart';
import 'page_header.dart';

/// 均衡器：10 段 EQ + 前置增益 + 预设 + 实时频谱
class EqPage extends StatelessWidget {
  const EqPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final player = context.watch<PlayerService>();
    final scheme = Theme.of(context).colorScheme;
    final gains = settings.eqGains;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        children: [
          PageHeader(
            title: '均衡器',
            showBack: true,
            actions: [
              Switch(
                value: settings.eqEnabled,
                onChanged: (v) {
                  settings.eqEnabled = v;
                  player.applyEq();
                },
              ),
              const SizedBox(width: 12),
            ],
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(32, 0, 32, 28),
              children: [
                // 频谱
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text('实时频谱',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(width: 10),
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(
                              player.engine.supportsSpectrum &&
                                      player.engine is! MediaKitEngine
                                  ? '实时 FFT（mpv_audio_kit 64段）'
                                  : '合成频谱（回退引擎）',
                            ),
                            labelStyle: const TextStyle(fontSize: 11),
                            backgroundColor: scheme.surfaceContainerHighest,
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      SpectrumView(
                        engine: player.engine,
                        playing: player.playing,
                        bars: 56,
                        height: 90,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),

                // 预设
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final e in kEqPresets.entries)
                      ChoiceChip(
                        label: Text(e.key),
                        selected: settings.eqPreset == e.key,
                        onSelected: (_) {
                          settings.eqPreset = e.key;
                          settings.eqGains = [...e.value];
                          player.applyEq();
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 26),

                // 10 段滑杆
                Container(
                  height: 330,
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      for (var i = 0; i < kEqBands.length; i++)
                        Expanded(
                          child: Column(
                            children: [
                              Text('${gains[i] >= 0 ? '+' : ''}${gains[i].toStringAsFixed(1)}',
                                  style: const TextStyle(fontSize: 11)),
                              Expanded(
                                child: RotatedBox(
                                  quarterTurns: 3,
                                  child: StillSlider(
                                    min: -12,
                                    max: 12,
                                    divisions: 48,
                                    value: gains[i],
                                    label:
                                        '${gains[i] >= 0 ? '+' : ''}${gains[i].toStringAsFixed(1)} dB',
                                    onChanged: (v) {
                                      final next = [...gains];
                                      next[i] = v;
                                      settings.eqGains = next;
                                      settings.eqPreset = '自定义';
                                      player.applyEq();
                                    },
                                  ),
                                ),
                              ),
                              Text(_fmtHz(kEqBands[i]),
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: scheme.onSurfaceVariant)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),

                // 前置增益
                Row(
                  children: [
                    const SizedBox(width: 4),
                    const Text('前置增益'),
                    Expanded(
                      child: StillSlider(
                        min: -12,
                        max: 12,
                        value: settings.preamp,
                        label: '${settings.preamp >= 0 ? '+' : ''}${settings.preamp.toStringAsFixed(1)} dB',
                        divisions: 48,
                        onChanged: (v) {
                          settings.preamp = v;
                          player.applyEq();
                        },
                      ),
                    ),
                    Text('${settings.preamp.toStringAsFixed(1)} dB'),
                  ],
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    icon: const Icon(Icons.restart_alt_rounded),
                    label: const Text('重置'),
                    onPressed: () {
                      settings.eqGains = List.filled(10, 0.0);
                      settings.preamp = 0;
                      settings.eqPreset = '自定义';
                      player.applyEq();
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _fmtHz(double hz) =>
      hz >= 1000 ? '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)}k' : '${hz.toInt()}';
}
