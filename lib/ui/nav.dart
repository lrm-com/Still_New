import 'package:flutter/material.dart';

import '../models/models.dart';
import 'pages/album_page.dart';
import 'pages/artist_page.dart';
import 'pages/folder_page.dart';
import 'pages/playlist_page.dart';
import 'pages/track_info_page.dart';
import 'pages/unreadable_page.dart';
import 'shell.dart';

/// 内容区导航（底栏常驻，内容区使用独立 Navigator）
class AppNav {
  static final canGoBack = ValueNotifier<bool>(false);
  static final heroController = HeroController();
  static final observer = _NavigationObserver();

  static final GlobalKey<NavigatorState> key = GlobalKey<NavigatorState>();

  static NavigatorState get nav => key.currentState!;

  static Future<T?> _push<T>(Widget page) => nav.push<T>(
    PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 400),
      reverseTransitionDuration: const Duration(milliseconds: 400),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, a, __, child) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0.015, 0),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    ),
  );

  /// 跳转到艺术家页面（歌曲列表 / 专辑页 中点击艺术家名）
  static void openArtist(String name) => _push(ArtistPage(artistName: name));

  static Future<void> openArtistWithCoverHero(
    String name,
    Object heroTag,
  ) async {
    await _push<void>(ArtistPage(artistName: name, coverHeroTag: heroTag));
  }

  /// 跳转到专辑页面（歌曲列表中点击专辑名）
  static void openAlbum(String albumKey) =>
      _push(AlbumPage(albumKey: albumKey));

  static Future<void> openAlbumWithCoverHero(
    String albumKey,
    Object heroTag,
  ) async {
    await _push<void>(AlbumPage(albumKey: albumKey, coverHeroTag: heroTag));
  }

  static void openFolder(FolderNode node) => _push(FolderPage(node: node));

  static void openPlaylist(Playlist pl) => _push(PlaylistPage(playlist: pl));

  /// 标题栏「N 首无法读取」跳转
  static void openUnreadable() => _push(const UnreadablePage());

  /// 歌曲信息页（格式 / 编码 / 码率 / 采样率 / 位深 / 声道 / 标签 / 歌词源）
  static void openTrackInfo(Song song) => _push(TrackInfoPage(song: song));

  /// 由 [AppShell] 注册：切换左侧主分区（不可读页「无视并退出」等用到）
  static void Function(MainSection section)? onSelectSection;

  /// 切换主分区并回到内容区根页面
  static void openSection(MainSection section) {
    while (nav.canPop()) {
      nav.pop();
    }
    onSelectSection?.call(section);
  }

  static void pop() {
    if (nav.canPop()) nav.pop();
  }
}

class _NavigationObserver extends NavigatorObserver {
  void _update() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppNav.canGoBack.value = navigator?.canPop() ?? false;
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _update();
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _update();
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _update();
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _update();
}
