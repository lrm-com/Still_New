import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import '../../core/cover_decode.dart';

String trackCoverHeroTag(String path) => 'cover:track:$path';
String albumCoverHeroTag(String key) => 'cover:album:$key';
String artistCoverHeroTag(String name) => 'cover:artist:${name.toLowerCase()}';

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

  static final Animatable<double> _flightFadeIn =
      Animatable<double>.fromCallback(
        (value) => (value * 5).clamp(0.0, 1.0).toDouble(),
      );
  static final Animatable<double> _flightFadeOut =
      Animatable<double>.fromCallback(
        (value) => 1 - (value * 12 - 11).clamp(0.0, 1.0).toDouble(),
      );

  static Widget _flightShuttleBuilder(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext fromHeroContext,
    BuildContext toHeroContext,
  ) {
    final fromHero = fromHeroContext.widget as Hero;
    final toHero = toHeroContext.widget as Hero;
    final (first, second) = switch (direction) {
      HeroFlightDirection.push => (fromHero, toHero),
      HeroFlightDirection.pop => (toHero, fromHero),
    };
    final fromMedia = MediaQuery.maybeOf(fromHeroContext);
    final toMedia = MediaQuery.maybeOf(toHeroContext);
    if (fromMedia == null || toMedia == null) return toHero.child;

    final stack = Stack(
      alignment: Alignment.center,
      fit: StackFit.passthrough,
      children: [
        FadeTransition(
          opacity: animation.drive(_flightFadeIn),
          child: second.child,
        ),
        FadeTransition(
          opacity: animation.drive(_flightFadeOut),
          child: first.child,
        ),
      ],
    );

    return AnimatedBuilder(
      animation: animation,
      builder: (_, __) => MediaQuery(
        data: toMedia.copyWith(
          padding: EdgeInsetsTween(
            begin: direction == HeroFlightDirection.push
                ? fromMedia.padding
                : toMedia.padding,
            end: direction == HeroFlightDirection.push
                ? toMedia.padding
                : fromMedia.padding,
          ).evaluate(animation),
        ),
        child: stack,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget image;
    final p = path;
    if (p != null && p.isNotEmpty) {
      image = Image(
        image: coverImageProvider(
          p,
          coverDecodePixels(size, MediaQuery.devicePixelRatioOf(context)),
        ),
        width: size,
        height: size,
        fit: fit,
        filterQuality: FilterQuality.medium,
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
        flightShuttleBuilder: _flightShuttleBuilder,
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
        if (p != null && p.isNotEmpty)
          Opacity(
            opacity: opacity,
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              child: Image(
                image: coverImageProvider(p, 256),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.expand(),
              ),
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
