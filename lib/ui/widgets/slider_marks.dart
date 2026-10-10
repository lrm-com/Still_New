import 'package:flutter/material.dart';

/// 滑杆下方的「刻度标签」——标签**按数值比例定位**（不是平均分布），
/// 点击可直接跳到该值，当前值高亮为强调色粗体。
///
/// 对齐原项目的 `SliderPresetMarks`（倍速 0.1/0.5/1/1.25/1.5/2/3、歌词偏移 -5s…+5s）。
class SliderPresetMarks extends StatelessWidget {
  const SliderPresetMarks({
    super.key,
    required this.min,
    required this.max,
    required this.values,
    required this.active,
    required this.format,
    required this.onSelect,
    this.epsilon = 0.001,
  });

  final double min;
  final double max;
  final List<double> values;
  final double active;
  final String Function(double) format;
  final ValueChanged<double> onSelect;
  final double epsilon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, c) {
        final width = c.maxWidth;
        return SizedBox(
          height: 22,
          child: Stack(
            children: [
              for (final v in values)
                Builder(builder: (context) {
                  final on = (v - active).abs() < epsilon;
                  final t = ((v - min) / (max - min)).clamp(0.0, 1.0);
                  final label = format(v);
                  // 估算标签宽度做居中（避免首尾溢出）
                  final w = label.length * 8.0 + 8;
                  final left = (t * width - w / 2).clamp(0.0, width - w);
                  return Positioned(
                    left: left,
                    top: 0,
                    width: w,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => onSelect(v),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                            color: on ? scheme.primary : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
            ],
          ),
        );
      },
    );
  }
}
