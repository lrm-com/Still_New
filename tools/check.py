#!/usr/bin/env python3
"""Still 交付前静态自检（没有 Flutter SDK 时也能跑）。

覆盖上一轮真实踩到的几类错误：
  1. 调用了 Service 上不存在的属性/方法（settings.useSystemAccent / settings.lyricsBlur）
  2. 同一个类里重复声明同名成员（LibraryService.genres 声明了两次）
  3. 用到某符号却没 import 对应文件（MethodCall / TrackListPage ...）
  4. 括号/花括号配平
  5. 模板残留（MyApp、counter 测试）

用法：python3 tools/check.py   —— 有问题时退出码为 1
"""
from __future__ import annotations

import pathlib
import re
import sys
from collections import defaultdict

ROOT = pathlib.Path(__file__).resolve().parent.parent
LIB = ROOT / "lib"
TEST = ROOT / "test"

DART_FILES = sorted([*LIB.rglob("*.dart"), *TEST.rglob("*.dart")])

LINE_COMMENT = re.compile(r"//.*")
# 含 r'' 原始字符串、三引号字符串
STRING_LIT = re.compile(
    r"""r?(?:'''|\"\"\")(?:.|\n)*?(?:'''|\"\"\")|r?(['"])(?:\\.|(?!\1).)*?\1""",
    re.S,
)


def strip_noise(src: str) -> str:
    """去掉注释与字符串字面量，避免误报。"""
    src = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
    src = LINE_COMMENT.sub("", src)
    return STRING_LIT.sub("''", src)


problems: list[str] = []


def report(path: pathlib.Path, msg: str) -> None:
    problems.append(f"{path.relative_to(ROOT)}: {msg}")


# ---------------------------------------------------------------- 类成员索引
MEMBER_RE = re.compile(
    r"""^\s*(?:@\w+\s+)*                      # 注解
        (?:static\s+|final\s+|late\s+|const\s+)*
        (?:[\w<>,\s\?\[\]]+?\s+)?              # 返回类型
        (get\s+)?(?P<name>\w+)
        \s*(?:=>|\(|\{|=|;)                    # 成员结尾
    """,
    re.X,
)
SETTER_RE = re.compile(r"^\s*set\s+(?P<name>\w+)\s*\(")
# 函数类型字段：`static void Function(Foo f)? onX;` —— MEMBER_RE 的类型部分不含括号，单列一条
FUNC_FIELD_RE = re.compile(
    r"^\s*(?:static\s+|final\s+|late\s+)*[\w<>,\s\?\[\]]*\bFunction\s*\([^)]*\)\??\s+(?P<name>\w+)\s*[;=]"
)


def index_classes() -> dict[str, dict[str, set[str]]]:
    """class 名 -> {'members': {...}, 'file': path}"""
    out: dict[str, dict] = {}
    for f in DART_FILES:
        src = strip_noise(f.read_text(encoding="utf-8"))
        for m in re.finditer(
            r"\b(?:abstract\s+)?class\s+(\w+)[^{]*\{", src
        ):
            name = m.group(1)
            body, depth, i = [], 0, m.end() - 1
            while i < len(src):
                ch = src[i]
                if ch == "{":
                    depth += 1
                elif ch == "}":
                    depth -= 1
                    if depth == 0:
                        break
                body.append(ch)
                i += 1
            body_src = "".join(body)
            if body_src.startswith("{"):
                body_src = body_src[1:]  # 去掉类体起始的 {，否则深度永远 >0
            members: set[str] = set()
            dupes: dict[str, int] = defaultdict(int)
            # 只看「类体顶层」的行：括号深度 > 0 的是构造函数参数表 / 方法体
            depth_par = depth_brace = 0
            for line in body_src.splitlines():
                top_level = depth_par == 0 and depth_brace == 0
                depth_par += line.count("(") - line.count(")")
                depth_brace += line.count("{") - line.count("}")
                if not top_level:
                    continue
                fm = FUNC_FIELD_RE.match(line)
                if fm:
                    members.add(fm.group("name"))
                    continue
                sm = SETTER_RE.match(line)
                if sm:
                    members.add(sm.group("name"))
                    continue
                mm = MEMBER_RE.match(line)
                if mm:
                    n = mm.group("name")
                    if n in {"if", "for", "while", "switch", "return", "else",
                             "try", "catch", "await", "assert", "super", "this",
                             "new", "case", "do", "in", "yield", "throw"}:
                        continue
                    members.add(n)
                    if line.lstrip().startswith(("Map<", "List<", "Set<", "String ",
                                                 "int ", "double ", "bool ")):
                        dupes[n] += 1
            # 命名构造函数（Foo.fromJson / factory Foo.desktop / Foo._）也算成员
            for cm in re.finditer(
                    r"(?:factory\s+|const\s+)?" + re.escape(name) + r"\.(\w+)\s*\(",
                    body_src):
                members.add(cm.group(1))
            if re.search(re.escape(name) + r"\._\s*\(", body_src):
                members.add("_")
            for n, c in dupes.items():
                if c > 1:
                    report(f, f"类 {name} 里重复声明了同名成员 `{n}`（{c} 次）")
            out.setdefault(name, {"members": set(), "file": f})
            out[name]["members"] |= members
    return out


CLASSES = index_classes()

# ------------------------------------------------- 1. service.xxx 成员存在性
# 变量名 -> 类名（覆盖本项目里稳定的命名约定）
VAR_TO_CLASS = {
    "settings": "SettingsService",
    "library": "LibraryService",
    "playlists": "PlaylistService",
    "playlistService": "PlaylistService",
    "np": "NowPlayingController",
}
CALL_RE = re.compile(r"(?<![\w.])(" + "|".join(VAR_TO_CLASS) + r")\.(\w+)")

for f in DART_FILES:
    src = strip_noise(f.read_text(encoding="utf-8"))
    for var, member in CALL_RE.findall(src):
        cls = VAR_TO_CLASS[var]
        info = CLASSES.get(cls)
        if not info:
            continue
        if member not in info["members"] and member not in {
            "addListener", "removeListener", "notifyListeners", "dispose",
            "hashCode", "runtimeType", "toString", "noSuchMethod",
        }:
            report(f, f"`{var}.{member}` 在 {cls} 中不存在")

# ------------------------------------------------- 2. 符号用了但没 import
# 说明：dart:typed_data 的符号（Uint8List/Float64List…）也由
# package:flutter/foundation.dart 再导出，这里不再单独校验，交给 flutter analyze。
NEEDS_IMPORT = {
    "MethodCall": "package:flutter/services.dart",
    "SystemChrome": "package:flutter/services.dart",
    "LogicalKeyboardKey": "package:flutter/services.dart",
    "Clipboard": "package:flutter/services.dart",
    "TrackListPage": "track_list_page.dart",
    "GroupedSongList": "grouped_song_list.dart",
    "CoverArt": "cover_art.dart",
    "formatDuration": "song_tile.dart",
    "unawaited": "dart:async",
}
for f in DART_FILES:
    raw = f.read_text(encoding="utf-8")
    src = strip_noise(raw)
    imports = "\n".join(l for l in raw.splitlines() if l.startswith("import "))
    for sym, imp in NEEDS_IMPORT.items():
        if re.search(rf"\b{sym}\b", src) and imp not in imports:
            # 定义处本身不需要 import
            if re.search(rf"\b(class|void|String|double|int)\s+{sym}\b", src):
                continue
            report(f, f"用到 `{sym}` 但没有 import {imp}")

# ------------------------------------------------- 3. 括号配平
for f in DART_FILES:
    src = strip_noise(f.read_text(encoding="utf-8"))
    for op, cl, label in (("(", ")", "圆括号"), ("{", "}", "花括号"),
                          ("[", "]", "方括号")):
        if src.count(op) != src.count(cl):
            report(f, f"{label}不配平：{src.count(op)} vs {src.count(cl)}")

# ------------------------------------------------- 4. 模板残留
for f in DART_FILES:
    src = f.read_text(encoding="utf-8")
    if re.search(r"\bMyApp\b", src):
        report(f, "引用了 Flutter 模板残留的 `MyApp`")
    if "You have pushed the button this many times" in src:
        report(f, "counter 模板残留")

# ------------------------------------------------- 输出
print(f"扫描 {len(DART_FILES)} 个 dart 文件，索引 {len(CLASSES)} 个类")
if problems:
    print(f"\n发现 {len(problems)} 个问题：")
    for p in problems:
        print("  ✗", p)
    sys.exit(1)
print("✓ 未发现问题")


# --------------------------------------------- 6. 项目内符号的 import 一致性
# 上一轮 fullscreen_lyrics.dart 用了 showLyricCopyDialog/showPopover 却忘了 import，
# 编译必红但老脚本看不出来 —— 这里为所有 lib/ 顶层声明建索引再反查。
TOP_DECL_RE = re.compile(
    r"^(?:abstract\s+|sealed\s+|final\s+|base\s+|interface\s+)*"
    r"(?:class|mixin|enum|extension|typedef)\s+(?P<name>\w+)",
    re.M,
)
# 顶层函数/常量：类型与名字必须在同一行、且行首无缩进（否则会把类成员当成顶层声明）
TOP_FUNC_RE = re.compile(
    r"^(?:Future|Stream|[A-Za-z_])[\w<>,\?\[\] ]*?[ ]"
    r"(?P<name>[a-z_]\w*)[ ]*(?:<[^>\n]*>)?\(",
    re.M,
)
TOP_CONST_RE = re.compile(
    r"^(?:const|final)[ ][\w<>,\?\[\] ]*?(?P<name>k[A-Z]\w*)[ ]*=", re.M)


def check_project_imports() -> None:
    owner: dict[str, pathlib.Path] = {}
    dupes: set[str] = set()
    sources: dict[pathlib.Path, str] = {}
    for path in DART_FILES:
        src = strip_noise(path.read_text(encoding="utf-8"))
        sources[path] = src
        for rx in (TOP_DECL_RE, TOP_FUNC_RE, TOP_CONST_RE):
            for m in rx.finditer(src):
                name = m.group("name")
                if name.startswith("_") or len(name) < 4:
                    continue
                if name in owner and owner[name] != path:
                    dupes.add(name)
                owner.setdefault(name, path)
    for name in dupes:            # 同名声明出现在多个文件 → 无法判断归属，跳过
        owner.pop(name, None)

    for path, src in sources.items():
        imported: set[pathlib.Path] = {path}
        for m in re.finditer(r"""import\s+'([^']+)'""", path.read_text(encoding="utf-8")):
            spec = m.group(1)
            if spec.startswith("package:still/"):
                imported.add((LIB / spec[len("package:still/"):]).resolve())
            elif not spec.startswith(("dart:", "package:")):
                imported.add((path.parent / spec).resolve())
        used = set(re.findall(r"\b([A-Za-z_]\w*)\b", src))
        for name in sorted(used):
            home = owner.get(name)
            if home is None or home in imported:
                continue
            report(path, f"用到 `{name}` 但没 import {home.relative_to(ROOT)}")


check_project_imports()
if problems:
    print(f"\n发现 {len(problems)} 个问题：")
    for p in problems:
        print("  ✗", p)
    sys.exit(1)
print("✓ 未发现问题（含项目内符号 import 校验）")


# ------------------------------- 7. 项目类的「类名.成员」静态访问是否存在
# AppNav.openUnreadable / DesktopLyricsController.instance 这类调用，
# 上面的 settings./library. 映射覆盖不到，这里按类名直接查成员表。
def check_static_members() -> None:
    skip = {"values", "name", "index", "length", "of", "maybeOf", "fromSeed",
            "lerp", "new", "toString", "hashCode", "runtimeType"}
    for path in DART_FILES:
        src = strip_noise(path.read_text(encoding="utf-8"))
        for m in re.finditer(r"(?<![\w.])([A-Z]\w+)\.(\w+)", src):
            cls, member = m.group(1), m.group(2)
            info = CLASSES.get(cls)
            if info is None or member in skip:
                continue
            if info.get("is_enum"):
                continue
            if member in info["members"]:
                continue
            report(path, f"`{cls}.{member}` 在 {cls} 中不存在")


check_static_members()

# ------------------------------- 8. 命名空间前缀（`math.` / `p.` / `ui.`）是否声明
PREFIX_IMPORTS = {
    "math": ("dart:math",),
    "p": ("package:path/path.dart",),
    "ui": ("dart:ui",),
}
for path in DART_FILES:
    raw = path.read_text(encoding="utf-8")
    src = strip_noise(raw)
    for prefix, allowed_pkgs in PREFIX_IMPORTS.items():
        # 仅检查形如 `p.extension(` / `math.max(` 的调用，排除局部变量 `final p = ...; p.value`
        calls = re.findall(rf"(?<![\w.])\b{prefix}\.(\w+)\s*\(", src)
        if not calls:
            continue
        has_as = bool(re.search(rf"import\s+'[^']+'\s+as\s+{prefix}\s*;", raw))
        has_local = bool(re.search(rf"\b(?:final|var|const|Duration|Offset|PlayerService|AudioParams)\s+{prefix}\b|\(\s*[\w<>?,\s]*\b{prefix}\s*[,)]", src))
        if not has_as and not has_local:
            report(path, f"调用了 `{prefix}.{calls[0]}(...)` 但未声明 `import ... as {prefix};`")

if problems:
    print(f"\n发现 {len(problems)} 个问题：")
    for p in problems:
        print("  ✗", p)
    sys.exit(1)
print("✓ 未发现问题（含类名.成员 与 前缀 import 校验）")
