# Still 1.0.2

一个用 Flutter 写的 **本地音乐播放器**，Material Design 3，支持 Windows / Linux / macOS，可切换深浅色模式。
设计参考 Salt Player、SPlayer、coriander_player。

---

## 功能对照

| 需求 | 实现位置 |
|---|---|
| 歌曲管理（添加文件夹、增量扫描） | `services/library_service.dart`、`services/scanner.dart` |
| 歌曲列表（标题 / 艺术家 / 专辑 / 封面）图① | `ui/pages/songs_page.dart` + `ui/widgets/song_tile.dart` |
| 艺术家列表 & 页面（名称 / 歌曲 / 专辑）图②③ | `ui/pages/artists_page.dart`、`artist_page.dart` |
| 专辑列表 & 页面（专辑名 / 年份 / 带音轨号曲目 / 涉及艺术家）图④ | `ui/pages/albums_page.dart`、`album_page.dart` |
| 文件夹列表 + 目录树 图⑤ | `ui/pages/folders_page.dart`、`folder_page.dart` |
| 歌单管理（新建 / 重命名 / 拖拽排序 / 收藏） | `services/playlist_service.dart`、`ui/pages/playlist_page.dart` |
| 歌词全屏界面（4 种模式） | `ui/now_playing/now_playing_page.dart` |
| 桌面歌词 图⑥ | `desktop_lyrics/*`（独立置顶窗口，desktop_multi_window） |
| 歌词翻译 + 底栏翻译按钮（无翻译变灰）+ 收缩动画 | `widgets/bottom_bar.dart: TranslationButton`、`now_playing/lyrics_view.dart` |
| 点击歌词跳转进度 | `lyrics_view.dart` → `PlayerService.seekToLine()` |
| 本地 .lrc + 内嵌歌词 | `services/lyrics_service.dart` |
| 封面在 4 个位置之间「直接移动」的过渡动画 | `now_playing_page.dart: _CoverGeometry` + `AnimatedPositioned` + `Hero` |
| 列表内信息跳转入口 | `ui/nav.dart`（`LinkText` 点击艺术家/专辑名跳转） |
| 排序：艺术家 → 专辑年份(旧→新) 二级排序 | `core/sorting.dart: sortSongs()` |
| EQ / 均衡器 / 频谱 | `audio/*`、`ui/pages/eq_page.dart` |

---

## 架构

```
lib/
├─ main.dart                 入口（含桌面歌词子窗口分流）
├─ app.dart                  MD3 主题 / 深浅色
├─ core/sorting.dart         排序规则（含艺术家→专辑年份二级排序）
├─ models/models.dart        Song / Album / Artist / FolderNode / Playlist / Lyrics
├─ services/
│   ├─ scanner.dart          Isolate 中读标签 + 抽封面（按专辑去重写入缓存）
│   ├─ library_service.dart  文件夹管理、索引、JSON 持久化
│   ├─ lyrics_service.dart   LRC 解析（双语 / 外挂翻译 / 内嵌）
│   ├─ playlist_service.dart 歌单与收藏
│   └─ settings_service.dart 全部偏好设置
├─ audio/
│   ├─ audio_engine.dart     引擎抽象 + EQ 频段/预设
│   ├─ media_kit_engine.dart libmpv：宽格式 + anequalizer EQ
│   ├─ soloud_engine.dart    SoLoud：真实 FFT 频谱 + 内建 EQ
│   └─ player_service.dart   队列 / 循环 / 随机 / 歌词推进
├─ ui/…                      页面与组件
└─ desktop_lyrics/…          桌面歌词：主窗口控制器 + 子窗口 UI
```

### 封面的「位置迁移」动画

四个落点由 `_CoverGeometry.of(layout, size)` 计算：

* `coverOnly` → 居中大封面
* `mixedHorizontal` → 左侧中部（图⑦）
* `mixedVertical` → 顶部小封面（图⑧）
* `lyricsOnly` → 左上角缩略图
* 收起时 → 底栏 56px 封面

模式之间切换用 `AnimatedPositioned`（460ms `easeOutCubic`）**直接移动同一个封面**；
全屏页与底栏之间则由 `Hero(tag: kNowPlayingCoverHero)` 接管，所以展开/收起时封面也是飞过去的，而不是淡入淡出。

### 歌词翻译动画

每一行是 `主歌词 + ClipRect(AnimatedAlign heightFactor)` 的组合。
关闭翻译时 `heightFactor: 1 → 0` 且译文带 `-0.4` 的位移，视觉上译文"收缩回主歌词"；打开则反向展开。
底栏按钮在 `player.hasTranslation == false` 时透明度 0.38 且 `onPressed: null`（变灰不可点）。

### 均衡器 / 频谱

* **media_kit（默认）**：通过 `NativePlayer.setProperty('af', 'lavfi=[anequalizer=...]')` 实时套 10 段 EQ，
  前置增益用 `lavfi=[volume=xxdB]`。libmpv 不外发 PCM，所以频谱退化为包络动画（UI 会标注）。
* **SoLoud**：`SoLoud.instance.getFft()` 取 256 bin 做对数分桶 → 真实频谱；EQ 用内建 `equalizerFilter`（8 段，映射自 10 段）。
* 设置页可随时切换引擎，切换时会保留当前曲目与播放进度。

---

## 构建

```bash
flutter --version          # 需要 Flutter 3.19+ / Dart 3.3+
flutter pub get

flutter run -d windows
flutter run -d linux
flutter run -d macos
```

发布：

```bash
flutter build windows --release
flutter build linux   --release
flutter build macos   --release
```

### 平台准备

**Linux**
```bash
sudo apt install libmpv-dev mpv libsecret-1-dev
```

**Windows / macOS**
`media_kit_libs_audio` 会自动带上 libmpv，无需额外安装。

**桌面歌词（desktop_multi_window）**
需要在各平台 runner 里允许多窗口：

* Windows：`windows/runner/main.cpp` 中保留默认的 `FlutterWindow`，插件会自行注册子窗口；
  并在 `flutter_window.cpp` 的 `RegisterPlugins` 之后添加
  `DesktopMultiWindowSetWindowProcDelegate(...)`（见插件 README）。
* macOS：`macos/Runner/MainFlutterWindow.swift` 中加入
  `FlutterMultiWindowPlugin.setOnWindowCreatedCallback { RegisterGeneratedPlugins(registry: $0) }`。
* Linux：`linux/my_application.cc` 中同样在子窗口创建回调里注册插件。

透明置顶窗口在 Linux 下依赖合成器（KWin / Mutter / picom）；若背景不透明，把
`desktop_lyrics_window.dart` 的背景色改成实色即可。

---

## 歌词文件约定

```
周杰伦 - 晴天.mp3
周杰伦 - 晴天.lrc            # 主歌词（也可在同一文件里用相同时间戳写第二行作为翻译）
周杰伦 - 晴天.zh.lrc         # 可选：独立翻译文件（.trans/.translation/.cn 同样识别）
```
若都没有，则回退到歌曲内嵌歌词（ID3 USLT / MP4 ©lyr / Vorbis LYRICS）。

---

## 已知取舍

* 排序目前用 `String.compareTo` 折叠大小写；需要中文拼音排序可接入 `lpinyin` 并替换 `core/sorting.dart` 里的 `_cmpText`。
* `audio_metadata_reader` 对少数 APE/DSD 标签支持有限，解析失败的文件会以文件名入库而不会丢失。
* 桌面歌词的"鼠标穿透"在锁定状态下仅做了背景隐藏；完全穿透需调用各平台的 `setIgnoreMouseEvents`（window_manager 已支持，可在 `_send('lock')` 分支里补上）。
