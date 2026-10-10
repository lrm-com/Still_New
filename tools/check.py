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
NEEDS_IMPORT = {
    "MethodCall": "package:flutter/services.dart",
    "SystemChrome": "package:flutter/services.dart",
    "LogicalKeyboardKey": "package:flutter/services.dart",
    "Clipboard": "package:flutter/services.dart",
    "TrackListPage": "track_list_page.dart",
    "GroupedSongList": "grouped_song_list.dart",
    "CoverArt": "cover_art.dart",
    "formatDuration": "song_tile.dart",
    "Float64List": "dart:typed_data",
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
