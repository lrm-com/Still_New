import 'dart:io';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException, MethodChannel;
import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart';

import '../desktop_lyrics/desktop_lyrics_controller.dart';
import 'app_log.dart';
import 'settings_service.dart';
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
  bool _installingTray = false;
  bool _disposed = false;
  Timer? _trayRetry;
  int _retryCount = 0;
  static const _trayChannel = MethodChannel('still/tray_recovery');

  Future<void> restoreTray() async {
    if (_disposed || _installingTray) return;
    _installingTray = true;
    try {
      final icon = Platform.isWindows
          ? p.join(p.dirname(Platform.resolvedExecutable), 'data', 'flutter_assets', 'assets', 'tray.ico')
          : 'assets/tray.png';
      AppLog.write('[tray] 注册图标: $icon');
      if (Platform.isWindows && !File(icon).existsSync()) {
        throw FileSystemException('托盘图标资源不存在', icon);
      }
      await trayManager.setIcon(icon);
      trayAvailable = true;
      _retryCount = 0;
      _trayRetry?.cancel();
      try { await trayManager.setToolTip('$kAppName $kAppVersion'); } catch (_) {}
      await _rebuildMenu();
      AppLog.write('[tray] 图标及菜单已注册');
    } catch (e, stack) {
      AppLog.write('[tray] 注册失败: $e\n$stack');
      // Menu failure does not mean an already registered icon disappeared.
      if (!trayAvailable && _retryCount < 5 && !_disposed) {
        _retryCount++;
        _trayRetry?.cancel();
        _trayRetry = Timer(Duration(seconds: _retryCount * 2), () => unawaited(restoreTray()));
      }
    } finally { _installingTray = false; }
  }


  /// 托盘图标是否真的注册成功。
  /// 没有托盘还把窗口藏起来 = 用户再也找不回来（GNOME 默认就没有托盘）。
  bool trayAvailable = false;
  String _lastThumbKey = '';
  int _lastProgressPercent = -1;
  bool _taskbarProgressAvailable = true;
  bool _taskbarThumbAvailable = true;

  bool get _isWindows => !kIsWeb && Platform.isWindows;

  SettingsService? _settings;

  Future<void> init(PlayerService player, [SettingsService? settings]) async {
    if (_ready) {
      if (!trayAvailable) await restoreTray();
      return;
    }
    _player = player;
    _settings = settings;
    _ready = true;

    trayManager.addListener(this);
    if (_isWindows) {
      _trayChannel.setMethodCallHandler((call) async {
        if (call.method == 'explorer-restarted') {
          trayAvailable = false;
          _retryCount = 0;
          await restoreTray();
        }
      });
    }
    await restoreTray();

    player.addListener(_sync);
    await _sync();
  }

  Future<void> _rebuildMenu() async {
    final playing = _player?.playing ?? false;
    final title = _player?.current?.title;
    final lyricsOpen = DesktopLyricsController.instance.isOpen;
    final lyricsLocked = _settings?.desktopLyricLocked ?? false;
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
      // 桌面歌词：Linux 锁定（鼠标穿透）后窗口收不到点击，
      // 托盘这一组是它唯一可靠的出口。
      MenuItem.submenu(
        key: 'lyrics',
        label: '桌面歌词',
        submenu: Menu(items: [
          MenuItem(
            key: 'lyrics_toggle',
            label: lyricsOpen ? '关闭桌面歌词' : '打开桌面歌词',
          ),
          MenuItem(
            key: 'lyrics_lock',
            label: lyricsLocked ? '解锁（取消鼠标穿透）' : '锁定（鼠标穿透）',
            disabled: !lyricsOpen,
          ),
        ]),
      ),
      MenuItem.separator(),
      MenuItem(key: 'show', label: '显示主窗口'),
      MenuItem(key: 'hide', label: '隐藏到托盘'),
      MenuItem(key: 'exit', label: '退出 $kAppName'),
    ]));
  }

  Future<void> _sync() async {
    final player = _player;
    if (player == null) return;

    final song = player.current;
    final trackTitle = song == null
        ? 'Still'
        : (song.artistsRaw.isEmpty
            ? song.title
            : '${song.artistsRaw} - ${song.title}');
    final windowTitle = song == null ? 'Still' : '$trackTitle｜Still';
    try {
      await windowManager.setTitle(windowTitle);
    } catch (_) {}
    final key = '${song?.path}|${player.playing}';
    if (key != _lastThumbKey) {
      _lastThumbKey = key;
      try { await _rebuildMenu(); } catch (e) {
        AppLog.write('[tray] 更新菜单失败: $e');
      }
      try {
        await trayManager.setToolTip(
          song == null ? 'Still' : trackTitle,
        );
      } catch (_) {}
      if (_isWindows && _taskbarThumbAvailable) {
        await _setThumbnailToolbar(player.playing);
      }
    }

    if (_isWindows && _taskbarProgressAvailable) {
      final percent = (player.progress * 100).round().clamp(0, 100);
      try {
        if (song == null) {
          WindowsTaskbar.setProgressMode(TaskbarProgressMode.noProgress);
        } else {
          WindowsTaskbar.setProgressMode(player.playing
              ? TaskbarProgressMode.normal
              : TaskbarProgressMode.paused);
        }
        if (percent != _lastProgressPercent) {
          _lastProgressPercent = percent;
          if (song != null) WindowsTaskbar.setProgress(percent, 100);
        }
      } on PlatformException catch (e) {
        _taskbarProgressAvailable = false;
        debugPrint('[taskbar] 进度条不可用，后续跳过：$e');
      }
    }
  }

  /// Windows 任务栏缩略图按钮（悬停任务栏图标时出现的三个按钮）
  Future<void> _setThumbnailToolbar(bool playing) async {
    try {
      await WindowsTaskbar.setThumbnailToolbar([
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
    } on PlatformException catch (e) {
      _taskbarThumbAvailable = false;
      debugPrint('[taskbar] 缩略图按钮不可用，后续跳过：$e');
    } catch (e) {
      _taskbarThumbAvailable = false;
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
      case 'lyrics_toggle':
        _toggleLyrics();
      case 'lyrics_lock':
        _toggleLyricsLock();
      case 'show':
        _showWindow();
      case 'hide':
        hideToTray();
      case 'exit':
        quit();
    }
  }

  /// 唯一的退出入口：关闭按钮「直接退出」、托盘「退出」都走这里。
  /// 必须先干掉桌面歌词子进程，否则主进程没了还会留一个歌词窗口。
  Future<void> quit() async {
    AppLog.write('[app] 退出：先关闭桌面歌词子进程');
    try {
      await DesktopLyricsController.instance.close(terminate: true);
    } catch (_) {}
    await AppLog.flush();
    dispose();
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  /// 隐藏到托盘（关闭按钮默认行为之一）。
  /// 托盘不可用时**不隐藏**，否则窗口就再也叫不出来了。
  Future<bool> hideToTray() async {
    if (!trayAvailable) {
      AppLog.write('[tray] 托盘不可用，拒绝隐藏主窗口');
      return false;
    }
    await windowManager.hide();
    if (!_hintedTray) {
      _hintedTray = true;
      try {
        await trayManager.setToolTip('$kAppName 仍在后台运行（双击托盘图标恢复）');
      } catch (_) {}
    }
    return true;
  }

  bool _hintedTray = false;

  Future<void> _toggleLyrics() async {
    final controller = DesktopLyricsController.instance;
    final settings = _settings;
    final player = _player;
    if (controller.isOpen) {
      await controller.close();
      settings?.desktopLyricOpen = false;
    } else if (player != null && settings != null) {
      await controller.open(player, settings);
      settings.desktopLyricOpen = true;
    }
    await _rebuildMenu();
  }

  Future<void> _toggleLyricsLock() async {
    final settings = _settings;
    if (settings == null) return;
    settings.desktopLyricLocked = !settings.desktopLyricLocked;
    await _rebuildMenu();
  }

  Future<void> _showWindow() async {
    await windowManager.setSkipTaskbar(false);
    await windowManager.show();
    await windowManager.focus();
  }

  void dispose() {
    _disposed = true;
    _trayRetry?.cancel();
    if (_isWindows) _trayChannel.setMethodCallHandler(null);
    _player?.removeListener(_sync);
    trayManager.removeListener(this);
    trayManager.destroy();
  }
}
