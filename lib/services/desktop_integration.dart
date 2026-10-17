import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tray_manager/tray_manager.dart';

import '../desktop_lyrics/desktop_lyrics_controller.dart';
import 'package:window_manager/window_manager.dart';
import 'package:windows_taskbar/windows_taskbar.dart';

import '../audio/player_service.dart';
import '../main.dart' show kAppName, kAppVersion;

/// 桌面系统集成（对齐原项目 README 的「Windows 托盘 + 任务栏缩略图按钮 + 任务栏进度」）：
/// * 托盘图标 + 右键菜单（播放/暂停、上一首、下一首、显示主窗口、退出）
/// * 托盘 tooltip 显示当前曲目
/// * Windows 任务栏缩略图工具栏（上一首 / 播放暂停 / 下一首）
/// * Windows 任务栏进度条跟随播放进度
class DesktopIntegration with TrayListener {
  DesktopIntegration._();
  static final DesktopIntegration instance = DesktopIntegration._();

  PlayerService? _player;
  bool _ready = false;
  String _lastThumbKey = '';
  int _lastProgressPercent = -1;

  bool get _isWindows => !kIsWeb && Platform.isWindows;

  Future<void> init(PlayerService player) async {
    if (_ready) return;
    _player = player;
    _ready = true;

    trayManager.addListener(this);
    // 三步分别 try-catch：Linux 的 tray_manager 未实现 setToolTip，
    // 以前合并在一个 try 里，一抛异常会把后面的右键菜单初始化也带崩（托盘整个哑掉）。
    try {
      await trayManager.setIcon(
        Platform.isWindows ? 'assets/tray.ico' : 'assets/tray.png',
      );
    } catch (e) {
      debugPrint('[tray] 设置图标失败：$e');
    }
    try {
      await trayManager.setToolTip('$kAppName $kAppVersion');
    } catch (e) {
      // Linux: UnimplementedError —— 属预期，静默失败即可
      debugPrint('[tray] 该平台不支持 tooltip：$e');
    }
    try {
      await _rebuildMenu();
    } catch (e) {
      debugPrint('[tray] 右键菜单初始化失败：$e');
    }

    player.addListener(_sync);
    await _sync();
  }

  Future<void> _rebuildMenu() async {
    final playing = _player?.playing ?? false;
    final title = _player?.current?.title;
    await trayManager.setContextMenu(Menu(items: [
      MenuItem(
        key: 'now',
        disabled: true,
        label: title == null ? '未在播放' : '正在播放：$title',
      ),
      MenuItem.separator(),
      MenuItem(key: 'toggle', label: playing ? '暂停' : '播放'),
      MenuItem(key: 'previous', label: '上一首'),
      MenuItem(key: 'next', label: '下一首'),
      MenuItem(key: 'stop', label: '停止'),
      MenuItem.separator(),
      MenuItem(key: 'show', label: '显示主窗口'),
      MenuItem(key: 'exit', label: '退出 $kAppName'),
    ]));
  }

  Future<void> _sync() async {
    final player = _player;
    if (player == null) return;

    final song = player.current;
    final key = '${song?.path}|${player.playing}';
    if (key != _lastThumbKey) {
      _lastThumbKey = key;
      await _rebuildMenu();
      try {
        await trayManager.setToolTip(
          song == null ? '$kAppName $kAppVersion' : '${song.title} — ${song.artist}',
        );
      } catch (_) {}
      if (_isWindows) await _setThumbnailToolbar(player.playing);
    }

    if (_isWindows) {
      final percent = (player.progress * 100).round().clamp(0, 100);
      if (percent != _lastProgressPercent) {
        _lastProgressPercent = percent;
        if (song == null) {
          WindowsTaskbar.setProgressMode(TaskbarProgressMode.noProgress);
        } else {
          WindowsTaskbar.setProgressMode(player.playing
              ? TaskbarProgressMode.normal
              : TaskbarProgressMode.paused);
          WindowsTaskbar.setProgress(percent, 100);
        }
      }
    }
  }

  /// Windows 任务栏缩略图按钮（悬停任务栏图标时出现的三个按钮）
  Future<void> _setThumbnailToolbar(bool playing) async {
    try {
      WindowsTaskbar.setThumbnailToolbar([
        ThumbnailToolbarButton(
          ThumbnailToolbarAssetIcon('assets/taskbar/previous.ico'),
          '上一首',
          () => _player?.previous(),
        ),
        ThumbnailToolbarButton(
          ThumbnailToolbarAssetIcon(
              playing ? 'assets/taskbar/pause.ico' : 'assets/taskbar/play.ico'),
          playing ? '暂停' : '播放',
          () => _player?.toggle(),
        ),
        ThumbnailToolbarButton(
          ThumbnailToolbarAssetIcon('assets/taskbar/next.ico'),
          '下一首',
          () => _player?.next(),
        ),
      ]);
    } catch (e) {
      debugPrint('[taskbar] 缩略图按钮设置失败：$e');
    }
  }

  // ------------------------------------------------------------ 托盘事件
  @override
  void onTrayIconMouseDown() => _showWindow();

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'toggle':
        _player?.toggle();
      case 'previous':
        _player?.previous();
      case 'next':
        _player?.next();
      case 'stop':
        _player?.stop();
      case 'show':
        _showWindow();
      case 'exit':
        DesktopLyricsController.instance.close();
        dispose();
        windowManager.destroy();
    }
  }

  Future<void> _showWindow() async {
    await windowManager.show();
    await windowManager.focus();
  }

  void dispose() {
    _player?.removeListener(_sync);
    trayManager.removeListener(this);
    trayManager.destroy();
  }
}
