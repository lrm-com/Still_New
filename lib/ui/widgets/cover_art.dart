import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// 封面图。统一圆角 / 占位图 / 文件缓存读取。
class CoverArt extends StatelessWidget {
  const CoverArt({
    super.key,
    required this.path,
    this.size = 48,
    this.radius = 8,
    this.heroTag,
    this.fit = BoxFit.cover,
    this.elevation = 0,
  });

  final String? path;
  final double size;
  final double radius;
  final Object? heroTag;
  final BoxFit fit;
  final double elevation;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget image;
    final p = path;
    if (p != null && File(p).existsSync()) {
      image = Image.file(
        File(p),
        width: size,
        height: size,
        fit: fit,
        filterQuality: FilterQuality.medium,
        cacheWidth: (size * MediaQuery.of(context).devicePixelRatio).round().clamp(32, 1600),
        errorBuilder: (_, __, ___) => _placeholder(scheme),
      );
    } else {
      image = _placeholder(scheme);
    }

    Widget box = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(width: size, height: size, child: image),
    );

    if (elevation > 0) {
      box = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.35),
              blurRadius: elevation * 3,
              offset: Offset(0, elevation),
            ),
          ],
        ),
        child: box,
      );
    }

    if (heroTag != null) {
      box = Hero(
        tag: heroTag!,
        flightShuttleBuilder: (_, __, ___, ____, toCtx) => toCtx.widget,
        child: box,
      );
    }
    return box;
  }

  Widget _placeholder(ColorScheme scheme) => Container(
        width: size,
        height: size,
        color: scheme.surfaceContainerHighest,
        alignment: Alignment.center,
        child: Icon(
          Icons.music_note_rounded,
          size: size * 0.45,
          color: scheme.onSurfaceVariant.withOpacity(0.6),
        ),
      );
}

/// 模糊封面背景（歌词页 / 专辑页顶部用）
class BlurredCoverBackground extends StatelessWidget {
  const BlurredCoverBackground({
    super.key,
    required this.path,
    this.opacity = 0.5,
    this.sigma = 60,
  });

  final String? path;
  final double opacity;
  final double sigma;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = path;
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(color: scheme.surface),
        if (p != null && File(p).existsSync())
          Opacity(
            opacity: opacity,
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              child: Image.file(File(p), fit: BoxFit.cover),
            ),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                scheme.surface.withOpacity(0.15),
                scheme.surface.withOpacity(0.65),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
