import 'package:flutter/material.dart';

import '../models/models.dart';
import 'pages/album_page.dart';
import 'pages/artist_page.dart';
import 'pages/folder_page.dart';
import 'pages/playlist_page.dart';
import 'pages/track_info_page.dart';
import 'pages/unreadable_page.dart';

/// 内容区导航（底栏常驻，内容区使用独立 Navigator）
class AppNav {
  static final GlobalKey<NavigatorState> key = GlobalKey<NavigatorState>();

  static NavigatorState get nav => key.currentState!;

  static Future<T?> _push<T>(Widget page) => nav.push<T>(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 260),
          reverseTransitionDuration: const Duration(milliseconds: 220),
          pageBuilder: (_, __, ___) => page,
          transitionsBuilder: (_, a, __, child) => FadeTransition(
            opacity: a,
            child: SlideTransition(
              position: Tween(begin: const Offset(0.015, 0), end: Offset.zero)
                  .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
              child: child,
            ),
          ),
        ),
      );

  /// 跳转到艺术家页面（歌曲列表 / 专辑页 中点击艺术家名）
  static void openArtist(String name) => _push(ArtistPage(artistName: name));

  /// 跳转到专辑页面（歌曲列表中点击专辑名）
  static void openAlbum(String albumKey) => _push(AlbumPage(albumKey: albumKey));

  static void openFolder(FolderNode node) => _push(FolderPage(node: node));

  static void openPlaylist(Playlist pl) => _push(PlaylistPage(playlist: pl));

  /// 标题栏「N 首无法读取」跳转
  static void openUnreadable() => _push(const UnreadablePage());

  /// 歌曲信息页（格式 / 编码 / 码率 / 采样率 / 位深 / 声道 / 标签 / 歌词源）
  static void openTrackInfo(Song song) => _push(TrackInfoPage(song: song));

  static void pop() {
    if (nav.canPop()) nav.pop();
  }
}
