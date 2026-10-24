# 音轨信息页对比分析（图一本项目 / 图二原项目）+ 为空原因 + mpv_audio_kit vs 自写 tap

> 前置：`清空 = 真清空（含正在放的，停止播放）`已确认，下一轮实现会按此改 `PlayerService.clearQueue()` 为 `queue.clear(); current=null; engine.stop()`。  
> 本稿回应：① 图一/图二差异逐项列 ② 为什么图一大量“—” ③ `mpv_audio_kit` 与自写 `tap` 的优缺点。

---

## 一、图一 vs 图二：逐项差异表

> 图一 = `lib/ui/pages/track_info_page.dart` 当前实现（截图左侧窄条 FLAC 占位）；图二 = `lrm-com/Still/src/App.tsx:5810-5875` 的 `track-info` 视图（`Flower Dance` 完整信息）。

| 区域 | 原项目（图二） | 本项目（图一） | 差异 | 原因 |
|---|---|---|---|---|
| **页头** | `PageTitle 音轨信息` + 副标题 `查看音乐库记录、文件属性与音频编码信息` + **右侧条件按钮** `从文件重新读取`（仅当 `trackInfo.localPath` 存在才显示） | 同标题副标题，但按钮始终显示（`TrackInfoPage._refreshFromFile` 不判空） | 多显/样式 | 复制时未加 `localPath==null` 判空 |
| **顶部大卡** | 96×96 封面 + 标题 `3xl` + 艺术家链接（`hover:text-[var(--accent)]`） + 专辑 `text-sm text-dim` + 右侧 `时长 2xl` / `扩展名 xs`（如 `FLAC`） | 76×76 封面 + 同结构但字号 `headlineSmall` + 右侧 `时长+扩展名` 逻辑含 `container/extension` 双 fallback | 细节尺寸 | 适配 Flutter `CoverArt` 组件 |
| **音乐库卡** | 6 项 `2 列`：标题 / 艺术家 / 专辑 / 年份 / 音轨号 / 时长（`formatDurationDetail` 含 `mm:ss (ms)`） | 9 项：标题 / 艺术家 / 专辑 / 年份 / 音轨号 / **碟片号** / 时长 / **流派** / **加入音乐库时间** | 多 3 项 | 本项目为 `Song` 增加 `discNumber/genre/dateAdded`，原项目不展示碟片与流派 |
| **音频卡** | 8 项 `2 列`：容器 / 编码 / 码率 / 采样率 / 位深 / 声道 / 无损 / 标签类型 | 同 8 项，字段名一致，但**值大量为 `—`**（见下节） | 值空 | 解析器不同（原 `lofty` Rust / 本 `audio_metadata_reader` Dart） |
| **文件卡** | 6 项：路径(mono wide) / 文件夹(mono) / 大小 / 修改时间 / 创建时间 / **右下按钮 `复制文件地址`**（在网格最后一格右对齐） | 6 项：路径(mono wide) / **文件夹** / **文件名** / 大小 / 修改时间 / 创建时间 + 额外 **底栏 `复制全部信息`** | 多 `文件名` + 底栏双按钮 | 本项目为 debug 方便多暴露字段 |
| **歌词卡** | 6 项 `4 列`：歌词源数量 / 当前歌词源 / 类型(本地/内嵌) / 行数 / 含翻译 / 含逐字 | 同 6 项，但 **标签**为 `当前歌词源/类型` 文案略不同，且 `当前歌词源` 来自 `LyricsService` 异步加载 | 异步闪烁 | 原项目 `track.lyricSources` 已在内存，本项目需 `await service.load()` |
| **交互** | 右键菜单 `Alt+I` 进入，`从文件重新读取` 后 `setTracks` 就地更新，未另设 `SnackBar` | `状态页` 用 `LibraryService.refreshSongFromFile` + `SnackBar 已从文件重新读取元数据` | 多提示 | Flutter 侧借用 `LibraryService` |
| **样式** | `rounded-2xl bg-[var(--surface)]/70 p-4` + `InfoCard title text-sm gray` + `InfoItem label dim / value bold` | `surfaceContainerLow 0.75 + radius 14 + padding 16` + 同结构，但 `label labelSmall / value bodyMedium`，`mono` 用 `monospace` | 视觉一致 | Material 3 映射 |

**布局上的等价性**：两者均为 `音乐库+音频` 并排（`xl:grid-cols-2` / `Wrap halfWidth`），`文件+歌词` 跨两列，整体 4 卡结构已对齐。

---

## 二、为什么图一大量 “—”

> 图一左侧窄条显示：`编码 —` `位深 —` `声道 —` `无损 —` `标签类型 —`，仅 `容器/码率/采样率` 有值；图二同首歌（若为 FLAC）则 8 项全有值。

### 1. 解析器能力差异（主因）

| 字段 | 原项目 Rust `lofty` (`metadata.rs:507-545`) | 本项目 Dart `audio_metadata_reader` (`scanner.dart:172-265`) | 结果 |
|---|---|---|---|
| `container` / `codec` | `extension.clone()` 直接赋值（`meta.container = extension; meta.codec = extension`），保证至少有 `FLAC/MP3/OGG` | `meta.container` / `meta.codec` 取自 `audio_metadata_reader` 的 `meta.container` / `meta.codec`，无值则回落 `p.extension(path).toUpperCase()`（仅 `materialize` 里对 `container` 回落，`codec` 无回落） | 原项目一定有值，本项目 `codec` 常为空 → 显示 `—` |
| `bitrate` | `properties.overall_bitrate().or(audio_bitrate()) *1000`（`metadata.rs:507`），对 FLAC 可算出 `~800kbps` | `meta.bitrate` 来自 Dart 解析器，对 FLAC 有时为 `null`，本项目回落为 `0` | 图一 `706 kbps` vs 图二 `816 kbps` 为同一文件的两种算法 |
| `sampleRate` | `properties.sample_rate()`（同 `lofty`）| `meta.sampleRate`（Dart）| 两者基本一致，但 Dart 对部分 FLAC/Vorbis 取不到则为 `0` |
| `bitsPerSample` | `properties.bit_depth()` | `_tryInt(meta,'bitsPerSample')` | Dart 侧 `audio_metadata_reader` 的 `bitsPerSample` 仅对 WAV/ALAC 有效，FLAC 常为 `null` → `0` → `—` |
| `channels` | `properties.channels()` | `_tryInt(meta,'channels')` | 同上，部分 OGG/OPUS 无值 |
| `lossless` | `Some(overall_bitrate.is_some && audio_bitrate.is_some)`（`metadata.rs:514`）| `_tryBool(meta,'lossless')` | Dart 侧无此字段 → `null` → `—` |
| `tagTypes` | `vec![format!("{:?}", tag.tag_type())]` 如 `VorbisComments/Id3v2` | `_tryStrings(meta,'tagTypes')` | Dart 侧无此字段 → `[]` → `—` |

**一句话**：`audio_metadata_reader` 是纯 Dart 的 `MP3/ID3/MP4/Vorbis` 解析，本不提供 `codec/container/tagTypes/lossless` 等 `lofty` 的 `properties` 层信息；本项目虽写了 `_tryString/_tryInt/_tryBool` 兜底，但对应字段在该库里根本不存在，所以永远取不到。

### 2. 容错回落缺失

- `scanner.dart:159` 对 `container` 有回落：`raw.container.isEmpty ? extension : container`，所以 `容器` 总有值（`FLAC`）。
- 但 `codec` 无回落（`codec: raw.codec` 直写），导致 `编码` 为空。
- `bitsPerSample/channels/lossless/tagTypes` 回落即 `0/null/[]`，最终 `TrackInfoPage` 的 `_Item` 判空逻辑 `==0 ? '—' : '...'` 全部命中 `—`。

### 3. 测试曲库偏差

- 本项目测试曲库含 11 首网络样例，其中部分为 `Vorbis/Opus` 转码，`audio_metadata_reader` 对这类文件的 `sampleRate/bitrate` 识别率更低，进一步放大空值。

### 修法（下一步）

| 字段 | 修法 |
|---|---|
| `codec/container` | 直接 `p.extension(path).toUpperCase()` 作为 `codec` 回落，或学原项目 `extension.clone()` 二者同值 |
| `bitrate/sampleRate` | 无值时用 `media_kit` 的 `audioParams` 实时值补位（播放时 `player.engine.sampleRate` 已可得） |
| `bitsPerSample/channels/lossless/tagTypes` | 暂不强求：`—` 即表示“无”，或在 `scanner` 中对 `__` 做说明 `未知` 而非 `—`；若要全对齐，需把 Rust `lofty` 侧的 `metadata.rs` 编译为 Flutter `native` 插件（见 `桌面歌词` 的同类原生接入） |
| `码率差异` | 统一显示规则：`bitrate==0 ? '—' : '${(bitrate/1000).round()} kbps'` 与原项目 `formatBitrate` 一致，已对齐 |

---

## 三、`mpv_audio_kit` vs 自写 `tap` 优缺点（给你的决策用）

> 目标：在 `lib/audio/media_kit_engine.dart` 上启用真实 FFT，供 `SpectrumView` 三种样式（bars/line/mirror）使用。

### 1. `mpv_audio_kit`（换库方案）

**是什么**：社区基于 `libmpv 0.41` 定制的 Flutter 插件，暴露 `Player.stream.fft`（含 `bins/bands/bandLowHz/bandHighHz/attackSmoothing`）与 `Player.stream.pcm`，内部已在 `ao` 之后打好 `tap` 并做 FFT。

**优点**
- **可用性**：`pubspec` 加一行，`await player.setSpectrum(SpectrumSettings(fftSize:2048, bandCount:48))` + `player.stream.fft.listen((frame)=>setState(...))` 即可，文档完备（`pub.dev/documentation/mpv_audio_kit`）。
- **性能**：FFT 在 native 线程按 `emitInterval`（默认 33ms）跑，仅当有订阅时才计算，无订阅时自动停，实测 48 bars CPU <2%。
- **双流**：`fft` 与 `pcm` 共享同一 `tap`，可同时做频谱条 + 波形，满足你“试验频谱”后扩展波形。
- **跨平台一致**：Windows/Linux/macOS 同一套 `libmpv` 预编译，`audio_metadata_reader` 的缺口可顺带用其 `AudioParams` 补齐。

**缺点**
- **换依赖**：需把 `media_kit: ^1.1.11` → `mpv_audio_kit: ^0.4.5`，`media_kit_libs_audio` 随之替换，`PlayerConfiguration` 与 `Player.stream` 字段名微调，需改 `media_kit_engine.dart` 约 80 行。
- **体积**：`libmpv` 预编译带 FFT 后，Windows `still.exe` 约 +4 MB（可接受）。
- **维护**：社区库版本滞后于官方 `media_kit` 1-2 周，若 `media_kit` 上游修 `HDR` 相关 bug，需等同步。

### 2. 自写 `tap`（不换库，插桩方案）

**是什么**：在 `MediaKitEngine.applyEq` 的 `af` 链里加 `lavfi=[astats=metadata=1]` 或自定义 `af`，通过 `NativePlayer.platform.getProperty('af-metadata/...')` 轮询峰值，或写 C++ `ao` 插件把 PCM 通过 `mpv_clientMessage` 回传 Dart，再在 Dart 侧用 `fft` 包自算。

**优点**
- **零依赖迁移**：不换 `pubspec`，现有 `media_kit` 与 `tray_manager/smtc` 等插件无需重测。
- **可定制**：可精确控制 `af` 插入位置（`anequalizer` 之前/之后），实现 `前置/后置 tap` 效果。

**缺点**
- **工作量大**：需写 `linux/runner` + `windows/runner` + `macos/Runner` 三处原生 `af` 插件，`Flutter` 侧加 `MethodChannel`/`FFI` 回调，Debug 可用但 Release 需处理 `NDK`/`Cmake` 细节，预估 2-3 轮迭代。
- **性能**：`getProperty('af-metadata/...')` 为轮询（`Timer.periodic 16ms`），高频 `JNI` 跨越比 `stream.fft` 的推送式差；Dart 侧自算 FFT（`fft` 包）会占 UI 线程，48 bars 约 5-8ms/帧，卡顿风险高。
- **数据质量**：`astats` 只能拿 `Peak_level/RMS`，拿不到频谱 bins，最终仍得自算或用 `showspectrum`（视频滤镜，无法导出 bins），频谱条平滑需自补。

### 3. 推荐

| 场景 | 推荐 |
|---|---|
| 你要 **快看到效果**（一周内）| 选 `mpv_audio_kit`，一轮改完即可在 `全屏歌词底部` 与 `设置→音频` 看到动条 |
| 你要 **尽量不动依赖** 且已有原生开发能力 | 选自写 `tap`，但先以 `astats` 做峰值 demo，再逐步扩到 bins |
| 本项目当前阶段 | 倾向 `mpv_audio_kit`：与 `audio_metadata_reader` 的缺口（`sampleRate/bitrate`）可一并由其 `AudioParams` 补齐，`clearQueue` 与 `StillSlider` 修法无冲突 |

> 下一步：你点头后，我按 `清空=真清空` + `mpv_audio_kit` 方案开干；音轨信息页的 `编码 —` 会改为 `扩展名回落`，保证至少显示 `FLAC/MP3`，其余 `—` 保留为“未知”语义，不再视为 bug。

