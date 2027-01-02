#!/usr/bin/env python3
"""App Store に出す前の決まりを、コードとできあがったアプリで確かめる(標準ライブラリだけ。Linux でも動く)。

確かめること:
1. プライバシーマニフェスト(App/PrivacyInfo.xcprivacy)
   - トラッキングなし・トラッキングのドメインなし・収集するデータなし
   - 「理由が必要な API」(UserDefaults・ファイルの日時・起動からの時間・空き容量・有効なキーボード)を、
     コード(App/・VAECore/Sources/)と、--app を渡したときは実行ファイルの記号・文字列から見つけ、
     見つかった分類がマニフェストに書いてあること。理由のコードがその分類で正しいこと
   - --app のとき: アプリの中にマニフェストが入っていて、コミットしたものと同じであること
2. 通信・トラッキングをしないこと(App Store の「データの収集なし」の前提): URLSession・WebKit・広告 ID などを使っていない
3. 許可の文言(Info.plist の NS...UsageDescription): コードが求める許可の文言がある・使わない許可の文言が無い・日本語で空でない
4. Info.plist(--app か --info-plist を渡したとき): 表示名・地域・言語・暗号の申告・起動画面・iPad の向き・最低の OS・版とビルド番号の形
5. Release に入るコードで print / NSLog などを使っていない(`#if DEBUG` の中だけ)
6. アプリのアイコン(1024)に透明が無い。アプリの中に動画・音声のファイルが無い
7. --store-submission のとき(審査に出すビルドだけ): アプリ内のプライバシーポリシーの URL が入っている(5.1.1(i))

使い方:
  check_release_compliance.py --ios-dir <ios のフォルダ>                       # コードだけ(Mac が無くても動く)
  check_release_compliance.py --ios-dir <ios> --app <AIVideoEdit.app>        # できあがったアプリも(CI の Release のビルド)
  check_release_compliance.py --ios-dir <ios> --info-plist App/Info.plist    # xcodegen が作った Info.plist で
結果: 問題があれば ::error:: を出して 1 で終わる。
"""
from __future__ import annotations

import argparse
import os
import plistlib
import re
import shutil
import struct
import subprocess
import sys
from pathlib import Path

# ---------------------------------------------------------------------------
# 理由が必要な API(Apple「Describing use of required reason API」)。分類ごとの正しい理由のコード
VALID_REASONS = {
    "NSPrivacyAccessedAPICategoryFileTimestamp": {"DDA9.1", "C617.1", "3B52.1", "0A2A.1"},
    "NSPrivacyAccessedAPICategorySystemBootTime": {"35F9.1", "8FFB.1", "3D61.1"},
    "NSPrivacyAccessedAPICategoryDiskSpace": {"85F4.1", "E174.1", "7D9E.1", "B728.1"},
    "NSPrivacyAccessedAPICategoryActiveKeyboards": {"3EC4.1", "54BD.1"},
    "NSPrivacyAccessedAPICategoryUserDefaults": {"CA92.1", "1C8F.1", "C56D.1", "AC6B.1"},
}
SHORT = {
    "NSPrivacyAccessedAPICategoryFileTimestamp": "FileTimestamp",
    "NSPrivacyAccessedAPICategorySystemBootTime": "SystemBootTime",
    "NSPrivacyAccessedAPICategoryDiskSpace": "DiskSpace",
    "NSPrivacyAccessedAPICategoryActiveKeyboards": "ActiveKeyboards",
    "NSPrivacyAccessedAPICategoryUserDefaults": "UserDefaults",
}

# コードの中の書き方(コメントを除いた Swift の文)
SOURCE_PATTERNS = {
    "NSPrivacyAccessedAPICategoryUserDefaults": [r"\bUserDefaults\b", r"@AppStorage\b", r"\bNSUserDefaults\b"],
    "NSPrivacyAccessedAPICategoryFileTimestamp": [
        r"\battributesOfItem\b", r"\bfileModificationDate\b", r"\bcontentModificationDate(Key)?\b",
        r"\bcreationDateKey\b", r"\bFileAttributeKey\.(creationDate|modificationDate)\b",
        r"\[\s*\.(creationDate|modificationDate)\s*\]", r"(?<![\w.])(f|l)?stat(at)?\s*\(", r"\bgetattrlist(bulk|at)?\b",
        r"\bfgetattrlist\b",
    ],
    "NSPrivacyAccessedAPICategorySystemBootTime": [r"\bsystemUptime\b", r"\bmach_absolute_time\b", r"\buptimeNanoseconds\b"],
    "NSPrivacyAccessedAPICategoryDiskSpace": [
        r"\bvolumeAvailableCapacity\w*", r"\bvolumeTotalCapacity\w*", r"\bsystemFreeSize\b", r"\.systemSize\b",
        r"(?<![\w.])f?statv?fs\s*\(", r"\battributesOfFileSystem\b",
    ],
    "NSPrivacyAccessedAPICategoryActiveKeyboards": [r"\bactiveInputModes\b"],
}

# 実行ファイルの記号(nm -u の未定義の記号。先頭の _ と $INODE64 などを除いた名前)
BINARY_SYMBOLS = {
    "NSPrivacyAccessedAPICategoryUserDefaults": {"OBJC_CLASS_$_NSUserDefaults"},
    "NSPrivacyAccessedAPICategoryFileTimestamp": {
        "stat", "fstat", "lstat", "fstatat", "getattrlist", "getattrlistbulk", "fgetattrlist", "getattrlistat",
        "NSFileCreationDate", "NSFileModificationDate", "NSURLContentModificationDateKey", "NSURLCreationDateKey",
    },
    "NSPrivacyAccessedAPICategorySystemBootTime": {"mach_absolute_time"},
    "NSPrivacyAccessedAPICategoryDiskSpace": {
        "statfs", "statvfs", "fstatfs", "fstatvfs", "NSURLVolumeAvailableCapacityKey",
        "NSURLVolumeAvailableCapacityForImportantUsageKey", "NSURLVolumeAvailableCapacityForOpportunisticUsageKey",
        "NSURLVolumeTotalCapacityKey", "NSFileSystemFreeSize", "NSFileSystemSize",
    },
    "NSPrivacyAccessedAPICategoryActiveKeyboards": set(),
}
# 実行ファイルの中の文字列(Objective-C のメソッド名など)
BINARY_STRINGS = {
    "NSPrivacyAccessedAPICategoryUserDefaults": [b"NSUserDefaults"],
    "NSPrivacyAccessedAPICategoryFileTimestamp": [b"attributesOfItemAtPath:error:", b"fileModificationDate"],
    "NSPrivacyAccessedAPICategorySystemBootTime": [b"systemUptime"],
    "NSPrivacyAccessedAPICategoryDiskSpace": [b"attributesOfFileSystemForPath:error:"],
    "NSPrivacyAccessedAPICategoryActiveKeyboards": [b"activeInputModes"],
}

# 通信・トラッキング(App のプライバシーの「データの収集なし」の前提。使うなら答えとポリシーを見直す)
FORBIDDEN_SOURCE = {
    "通信(URLSession など)": [r"\bURLSession\b", r"\bNSURLConnection\b", r"\bURLRequest\b", r"\bNWConnection\b",
                         r"\bNWListener\b", r"^\s*import\s+Network\b", r"\bCFSocket\w*", r"\bCFStream\w*"],
    "Web の表示(WebKit)": [r"^\s*import\s+WebKit\b", r"\bWKWebView\b", r"\bSFSafariViewController\b"],
    "広告 ID・トラッキング": [r"^\s*import\s+(AdSupport|AppTrackingTransparency|AdServices)\b", r"\bASIdentifierManager\b",
                       r"\bATTrackingManager\b", r"\bidentifierForVendor\b"],
    "クリップボードの読み取り": [r"\bUIPasteboard\b"],
}
FORBIDDEN_SYMBOLS = {
    "通信(URLSession など)": {"OBJC_CLASS_$_NSURLSession", "OBJC_CLASS_$_NSURLConnection", "nw_connection_create"},
    "広告 ID・トラッキング": {"OBJC_CLASS_$_ASIdentifierManager", "OBJC_CLASS_$_ATTrackingManager"},
}
FORBIDDEN_FRAMEWORKS = ["AdSupport", "AppTrackingTransparency", "AdServices", "WebKit", "SafariServices"]

# 許可(Info.plist の文言)。コードの書き方 → 要る文言
PERMISSION_PATTERNS = {
    "NSSpeechRecognitionUsageDescription": [r"\bSFSpeechRecognizer\b"],
    "NSPhotoLibraryAddUsageDescription": [r"requestAuthorization\(\s*for:\s*\.addOnly", r"\bPHAssetCreationRequest\b",
                                          r"\bUISaveVideoAtPathToSavedPhotosAlbum\b", r"\bUIImageWriteToSavedPhotosAlbum\b"],
    "NSPhotoLibraryUsageDescription": [r"requestAuthorization\(\s*for:\s*\.readWrite", r"PHPhotoLibrary\.requestAuthorization\s*[({](?!\s*for)",
                                       r"\bPHAsset\.fetch\w*", r"\bPHImageManager\b", r"photoLibrary:\s*\.shared\(\)"],
    "NSMicrophoneUsageDescription": [r"\bAVAudioRecorder\b", r"\brequestRecordPermission\b", r"\.inputNode\b",
                                     r"\bAVCaptureDevice\b.*\.audio\b"],
    "NSCameraUsageDescription": [r"\bAVCaptureDevice\b", r"\bUIImagePickerController\b"],
    "NSLocationWhenInUseUsageDescription": [r"\bCLLocationManager\b"],
    "NSContactsUsageDescription": [r"\bCNContactStore\b"],
    "NSUserTrackingUsageDescription": [r"\bATTrackingManager\b"],
}

LOG_PATTERNS = [r"(?<![\w.])print\s*\(", r"(?<![\w.])debugPrint\s*\(", r"(?<![\w.])dump\s*\(", r"\bNSLog\s*\(",
                r"\bos_log\s*\(", r"(?<![\w.])Logger\s*\("]

JAPANESE = re.compile(r"[\u3040-\u30ff\u4e00-\u9fff]")
MEDIA_EXT = {".mov", ".mp4", ".m4v", ".m4a", ".caf", ".wav", ".mp3", ".aac", ".aiff"}

# ほかのアプリが入っているかを確かめる口(LSApplicationQueriesSchemes)。決めたものだけ(2026-12-31「シェアする」の
# 「Instagramにシェア」: instagram://library?LocalIdentifier= で開く前に canOpenURL で確かめる)。足すときはここと理由を書き足す
QUERY_SCHEMES_ALLOWED = {"instagram"}

APP_ID = "jp.fuma.vae.aivideoedit"
DISPLAY_NAME = "Clipwrap"
MIN_OS = "17.0"


class Report:
    def __init__(self) -> None:
        self.errors = 0
        self.warnings = 0

    def ok(self, msg: str) -> None:
        print(f"ok: {msg}")

    def error(self, msg: str) -> None:
        self.errors += 1
        print(f"::error title=App Store の決まり::{msg}")

    def warn(self, msg: str) -> None:
        self.warnings += 1
        print(f"::warning title=App Store の決まり::{msg}")


# ---------------------------------------------------------------------------
# Swift のコードを読む(コメントと文字列の中身を除く。#if DEBUG の中かどうかを行ごとに持つ)

def strip_swift(text: str) -> list[tuple[str, bool]]:
    """(コメントと文字列の中身を除いた行, その行が #if DEBUG の中か) の一覧"""
    out: list[tuple[str, bool]] = []
    in_block = 0
    stack: list[bool] = []  # 条件ごとに「DEBUG の中か」
    for raw in text.splitlines():
        line = raw
        # ブロックのコメント
        res = []
        i = 0
        while i < len(line):
            if in_block:
                j = line.find("*/", i)
                k = line.find("/*", i)
                if k != -1 and (j == -1 or k < j):
                    in_block += 1
                    i = k + 2
                    continue
                if j == -1:
                    i = len(line)
                    break
                in_block -= 1
                i = j + 2
                continue
            if line.startswith("/*", i):
                in_block += 1
                i += 2
                continue
            if line.startswith("//", i):
                break
            if line[i] == '"':
                # 文字列の中身は捨てる(\( ... ) の中の式も一緒に捨てる。API 名を文字列に書くことはまず無い)
                if line.startswith('"""', i):
                    res.append('""')
                    i = len(line)
                    break
                j = i + 1
                while j < len(line) and line[j] != '"':
                    j += 2 if line[j] == "\\" else 1
                res.append('""')
                i = j + 1
                continue
            res.append(line[i])
            i += 1
        code = "".join(res)
        s = code.strip()
        if s.startswith("#if"):
            stack.append(bool(re.match(r"#if\s+DEBUG\b", s)))
            out.append(("", any(stack)))
            continue
        if s.startswith("#elseif") or s.startswith("#else"):
            if stack:
                stack[-1] = False
            out.append(("", any(stack)))
            continue
        if s.startswith("#endif"):
            if stack:
                stack.pop()
            out.append(("", any(stack)))
            continue
        out.append((code, any(stack)))
    return out


def swift_files(ios: Path) -> list[Path]:
    files = []
    for root in [ios / "App", ios / "VAECore" / "Sources"]:
        if root.is_dir():
            files += sorted(p for p in root.rglob("*.swift") if p.is_file())
    return files


def scan_sources(ios: Path, rep: Report) -> tuple[dict[str, list[str]], set[str]]:
    """見つかった理由が必要な API の分類(分類 → 場所の一覧)と、要る許可の文言"""
    found: dict[str, list[str]] = {}
    perms: set[str] = set()
    files = swift_files(ios)
    if not files:
        rep.error(f"Swift のコードが見つからない: {ios}/App・{ios}/VAECore/Sources")
        return found, perms
    forbidden_hits: dict[str, list[str]] = {}
    log_hits: list[str] = []
    for f in files:
        rel = f.relative_to(ios)
        lines = strip_swift(f.read_text(encoding="utf-8"))
        for n, (code, debug_only) in enumerate(lines, 1):
            if not code.strip():
                continue
            where = f"{rel}:{n}"
            if not debug_only:
                for cat, pats in SOURCE_PATTERNS.items():
                    if any(re.search(p, code) for p in pats):
                        found.setdefault(cat, []).append(where)
                for what, pats in FORBIDDEN_SOURCE.items():
                    if any(re.search(p, code) for p in pats):
                        forbidden_hits.setdefault(what, []).append(where)
                for key, pats in PERMISSION_PATTERNS.items():
                    if any(re.search(p, code) for p in pats):
                        perms.add(key)
                if any(re.search(p, code) for p in LOG_PATTERNS):
                    log_hits.append(where)
    rep.ok(f"Swift のファイル {len(files)} 本を調べた(App/・VAECore/Sources/。#if DEBUG の中は Release に入らないので除く)")
    for cat in VALID_REASONS:
        if cat in found:
            print(f"   コード: {SHORT[cat]} を使っている: {', '.join(found[cat][:6])}{' ほか' if len(found[cat]) > 6 else ''}")
    for what, hits in forbidden_hits.items():
        rep.error(f"{what} を使っている({', '.join(hits[:5])})。App のプライバシーの「データの収集なし」・PRIVACY.md の前提が変わる")
    if not forbidden_hits:
        rep.ok("通信・Web の表示・広告 ID・トラッキング・クリップボードの読み取りのコードは無い")
    if log_hits:
        rep.error(f"Release に入るコードで print / NSLog / Logger などを使っている({', '.join(log_hits[:8])})。#if DEBUG の中に入れる")
    else:
        rep.ok("Release に入るコードに print / NSLog / os_log / Logger は無い")
    return found, perms


# ---------------------------------------------------------------------------
# マニフェスト

def load_plist(path: Path) -> dict:
    with open(path, "rb") as fh:
        return plistlib.load(fh)


def check_manifest(manifest: dict, rep: Report, label: str) -> dict[str, set[str]]:
    declared: dict[str, set[str]] = {}
    if manifest.get("NSPrivacyTracking") is not False:
        rep.error(f"{label}: NSPrivacyTracking が false ではない")
    else:
        rep.ok(f"{label}: NSPrivacyTracking = false")
    if manifest.get("NSPrivacyTrackingDomains", None) != []:
        rep.error(f"{label}: NSPrivacyTrackingDomains が空ではない(または無い)")
    else:
        rep.ok(f"{label}: NSPrivacyTrackingDomains は空")
    if manifest.get("NSPrivacyCollectedDataTypes", None) != []:
        rep.error(f"{label}: NSPrivacyCollectedDataTypes が空ではない(App のプライバシーは「データの収集なし」の方針)")
    else:
        rep.ok(f"{label}: NSPrivacyCollectedDataTypes は空(収集するデータなし)")
    entries = manifest.get("NSPrivacyAccessedAPITypes")
    if not isinstance(entries, list):
        rep.error(f"{label}: NSPrivacyAccessedAPITypes が配列ではない")
        return declared
    for e in entries:
        cat = e.get("NSPrivacyAccessedAPIType") if isinstance(e, dict) else None
        reasons = e.get("NSPrivacyAccessedAPITypeReasons") if isinstance(e, dict) else None
        if cat not in VALID_REASONS:
            rep.error(f"{label}: 知らない分類 {cat!r}")
            continue
        if cat in declared:
            rep.error(f"{label}: {SHORT[cat]} が 2 回書いてある")
        if not isinstance(reasons, list) or not reasons:
            rep.error(f"{label}: {SHORT[cat]} に理由のコードが無い")
            continue
        bad = [r for r in reasons if r not in VALID_REASONS[cat]]
        if bad:
            rep.error(f"{label}: {SHORT[cat]} の理由のコード {bad} はこの分類のものではない(正しいもの: {sorted(VALID_REASONS[cat])})")
        declared[cat] = set(reasons)
    rep.ok(f"{label}: 書いてある理由: " + (", ".join(f"{SHORT[c]}={sorted(r)}" for c, r in sorted(declared.items())) or "なし"))
    return declared


# ---------------------------------------------------------------------------
# できあがったアプリ

def undefined_symbols(exe: Path, rep: Report) -> set[str] | None:
    for cmd in (["xcrun", "nm", "-u", str(exe)], ["nm", "-u", str(exe)]):
        if shutil.which(cmd[0]) is None:
            continue
        try:
            out = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
        except (OSError, subprocess.TimeoutExpired):
            continue
        if out.returncode != 0:
            continue
        syms = set()
        for line in out.stdout.splitlines():
            s = line.strip().split()[-1] if line.strip() else ""
            if not s:
                continue
            if s.startswith("_"):
                s = s[1:]
            s = s.split("$INODE64")[0] if "$INODE64" in s else s
            syms.add(s)
        return syms
    rep.warn("nm が無いので、実行ファイルの記号は調べていない(文字列だけ調べた)")
    return None


def linked_frameworks(exe: Path) -> list[str] | None:
    for cmd in (["xcrun", "otool", "-L", str(exe)], ["otool", "-L", str(exe)]):
        if shutil.which(cmd[0]) is None:
            continue
        try:
            out = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
        except (OSError, subprocess.TimeoutExpired):
            continue
        if out.returncode == 0:
            return [ln.strip().split(" ")[0] for ln in out.stdout.splitlines()[1:] if ln.strip()]
    return None


def scan_binary(app: Path, info: dict, rep: Report) -> dict[str, list[str]]:
    found: dict[str, list[str]] = {}
    exe = app / str(info.get("CFBundleExecutable", ""))
    if not exe.is_file():
        rep.error(f"実行ファイルが無い: {exe}")
        return found
    data = exe.read_bytes()
    syms = undefined_symbols(exe, rep)
    for cat in VALID_REASONS:
        hits = []
        if syms is not None:
            hits += sorted(f"記号 {s}" for s in BINARY_SYMBOLS[cat] if s in syms)
        hits += [f"文字列 {t.decode()}" for t in BINARY_STRINGS[cat] if t in data]
        # 名前の長い記号(Foundation の定数・クラス)は、nm が無くても記号の表の文字列から見つかる
        hits += sorted(f"文字列 {s}" for s in BINARY_SYMBOLS[cat]
                       if s.startswith(("NS", "OBJC_CLASS_")) and s.encode() in data and f"記号 {s}" not in hits)
        if hits:
            found[cat] = hits
            print(f"   実行ファイル: {SHORT[cat]}: {', '.join(hits)}")
    for what, names in FORBIDDEN_SYMBOLS.items():
        if syms is not None and (hit := sorted(names & syms)):
            rep.error(f"実行ファイルが {what} の記号を使っている: {hit}")
    fw = linked_frameworks(exe)
    if fw is None:
        rep.warn("otool が無いので、つないでいるフレームワークは調べていない")
    else:
        bad = [p for p in fw if any(f"/{name}.framework/" in p for name in FORBIDDEN_FRAMEWORKS)]
        if bad:
            rep.error(f"実行ファイルが広告・トラッキング・Web 表示のフレームワークをつないでいる: {bad}")
        else:
            rep.ok(f"つないでいるフレームワーク {len(fw)} 個に、広告・トラッキング・Web の表示のものは無い")
    rep.ok(f"実行ファイル {exe.name}({len(data) // 1024} KB)を調べた" + ("" if syms is None else f"(未定義の記号 {len(syms)} 個)"))
    return found


def check_info(info: dict, perms: set[str], rep: Report, built: bool) -> None:
    def eq(key: str, want) -> None:
        got = info.get(key)
        if got == want:
            rep.ok(f"Info.plist {key} = {got!r}")
        else:
            rep.error(f"Info.plist {key} が {got!r}({want!r} のはず)")

    eq("CFBundleDisplayName", DISPLAY_NAME)
    eq("CFBundleDevelopmentRegion", "ja")
    locs = info.get("CFBundleLocalizations")
    if isinstance(locs, list) and "ja" in locs:
        rep.ok(f"Info.plist CFBundleLocalizations = {locs}")
    else:
        rep.error(f"Info.plist CFBundleLocalizations に ja が無い({locs!r})")
    if info.get("ITSAppUsesNonExemptEncryption") is False:
        rep.ok("Info.plist ITSAppUsesNonExemptEncryption = NO(輸出の書類の質問が出ない)")
    else:
        rep.error(f"Info.plist ITSAppUsesNonExemptEncryption が NO ではない({info.get('ITSAppUsesNonExemptEncryption')!r})")
    if isinstance(info.get("UILaunchScreen"), dict):
        rep.ok("Info.plist UILaunchScreen がある(起動画面)")
    elif info.get("UILaunchStoryboardName"):
        rep.ok("Info.plist UILaunchStoryboardName がある(起動画面)")
    else:
        rep.error("起動画面(UILaunchScreen か UILaunchStoryboardName)が無い")
    if info.get("UIRequiresFullScreen") is True:
        rep.warn("UIRequiresFullScreen = YES(iPad の画面分割に対応しない。iOS 26 以降は無視される)")
    else:
        ipad = set(info.get("UISupportedInterfaceOrientations~ipad") or info.get("UISupportedInterfaceOrientations") or [])
        want = {"UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown",
                "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"}
        if ipad >= want:
            rep.ok("iPad の向きが 4 つともある(画面分割に対応するときの決まり)")
        else:
            rep.error(f"iPad の画面分割に対応するには向きが 4 つとも要る(足りない: {sorted(want - ipad)})")
    schemes = info.get("LSApplicationQueriesSchemes")
    if schemes is not None:
        if not isinstance(schemes, list) or not all(isinstance(x, str) for x in schemes):
            rep.error(f"Info.plist LSApplicationQueriesSchemes の形が違う: {schemes!r}")
        elif set(schemes) - QUERY_SCHEMES_ALLOWED:
            rep.error(f"Info.plist LSApplicationQueriesSchemes に決めていない口がある: {sorted(set(schemes) - QUERY_SCHEMES_ALLOWED)}"
                      f"(使ってよいのは {sorted(QUERY_SCHEMES_ALLOWED)}。ほかのアプリを調べるのは審査で理由を聞かれる)")
        else:
            rep.ok(f"Info.plist LSApplicationQueriesSchemes = {schemes}(決めた口だけ)")
    for key in ("NSAppTransportSecurity", "UIBackgroundModes", "UIFileSharingEnabled", "LSSupportsOpeningDocumentsInPlace",
                "NSUserTrackingUsageDescription"):
        if key in info:
            rep.error(f"Info.plist に {key} がある(このアプリでは使わない。審査で理由を聞かれる)")
    # 許可の文言
    have = {k for k in info if k.endswith("UsageDescription")}
    for k in sorted(perms - have):
        rep.error(f"コードが許可を求めるのに Info.plist に {k} が無い(アプリが落ちる・審査で止まる)")
    for k in sorted(have - perms):
        rep.error(f"Info.plist に使っていない許可の文言 {k} がある(外す)")
    for k in sorted(have & perms):
        v = info.get(k)
        if not isinstance(v, str) or len(v.strip()) < 10 or not JAPANESE.search(v):
            rep.error(f"{k} の文言が空・短い・日本語ではない: {v!r}")
        else:
            rep.ok(f"{k}: {v}")
    if built:
        eq("CFBundleIdentifier", APP_ID)
        eq("MinimumOSVersion", MIN_OS)
        fam = info.get("UIDeviceFamily")
        if sorted(fam or []) == [1, 2]:
            rep.ok("UIDeviceFamily = iPhone・iPad")
        else:
            rep.error(f"UIDeviceFamily が {fam!r}([1, 2] のはず)")
        ver = str(info.get("CFBundleShortVersionString", ""))
        if re.fullmatch(r"\d+\.\d+(\.\d+)?", ver):
            rep.ok(f"版 CFBundleShortVersionString = {ver}")
        else:
            rep.error(f"版 CFBundleShortVersionString の形が違う: {ver!r}(1.0.0 のような数字)")
        build = str(info.get("CFBundleVersion", ""))
        if re.fullmatch(r"\d+(\.\d+){0,2}", build):
            rep.ok(f"ビルド番号 CFBundleVersion = {build}")
        else:
            rep.error(f"ビルド番号 CFBundleVersion の形が違う: {build!r}(数字か、点で区切った 3 つまでの数字)")
        icons = (info.get("CFBundleIcons") or {}).get("CFBundlePrimaryIcon") or {}
        icons_ipad = (info.get("CFBundleIcons~ipad") or {}).get("CFBundlePrimaryIcon") or {}
        if icons.get("CFBundleIconName") == "AppIcon" and icons_ipad.get("CFBundleIconName") == "AppIcon":
            rep.ok("アイコン: CFBundleIcons・CFBundleIcons~ipad の CFBundleIconName = AppIcon")
        else:
            rep.error("アイコンの情報(CFBundleIcons / CFBundleIcons~ipad の CFBundleIconName = AppIcon)が無い")


def check_icon(ios: Path, rep: Report) -> None:
    p = ios / "App" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon-1024.png"
    if not p.is_file():
        rep.error(f"App Store のアイコン(1024)が無い: {p.relative_to(ios)}")
        return
    d = p.read_bytes()
    if d[:8] != b"\x89PNG\r\n\x1a\n":
        rep.error("AppIcon-1024.png が PNG ではない")
        return
    w, h, _bd, ct = struct.unpack(">IIBB", d[16:26])
    if (w, h) != (1024, 1024):
        rep.error(f"AppIcon-1024.png の大きさが {w}x{h}")
    elif ct in (4, 6) or b"tRNS" in d:
        rep.error("AppIcon-1024.png に透明(アルファ)がある(App Store は受け付けない)")
    else:
        rep.ok("AppIcon-1024.png は 1024x1024・透明なし")


def check_app_bundle(app: Path, ios: Path, rep: Report) -> None:
    src = ios / "App" / "PrivacyInfo.xcprivacy"
    bundled = app / "PrivacyInfo.xcprivacy"
    if not bundled.is_file():
        rep.error("アプリの中に PrivacyInfo.xcprivacy が無い(リソースとして入っていない)")
    elif load_plist(bundled) != load_plist(src):
        rep.error("アプリの中の PrivacyInfo.xcprivacy が、コミットしたものと違う")
    else:
        rep.ok("アプリの中に PrivacyInfo.xcprivacy が入っている(コミットしたものと同じ)")
    if not (app / "Assets.car").is_file():
        rep.error("アプリの中に Assets.car(アイコン・色)が無い")
    media = [str(p.relative_to(app)) for p in app.rglob("*") if p.suffix.lower() in MEDIA_EXT]
    if media:
        rep.error(f"アプリの中に動画・音声のファイルがある: {media[:5]}")
    else:
        rep.ok("アプリの中に動画・音声のファイルは無い(サンプルはその場でコードで作る)")
    for p in app.rglob("*.xcprivacy"):
        if p != bundled:
            print(f"   ほかのマニフェスト: {p.relative_to(app)}")


def check_store_submission(ios: Path, rep: Report) -> None:
    about = ios / "App" / "Views" / "AboutView.swift"
    text = about.read_text(encoding="utf-8") if about.is_file() else ""
    m = re.search(r"static\s+let\s+privacyPolicyURL\s*:\s*URL\?\s*=\s*(.+)", text)
    if not m or m.group(1).strip().startswith("nil"):
        rep.error("審査に出すビルドなのに AppInfo.privacyPolicyURL が nil(5.1.1(i): アプリの中にもプライバシーポリシーのリンクが要る)")
    elif "https://" not in m.group(1):
        rep.error(f"AppInfo.privacyPolicyURL が https の URL ではない: {m.group(1).strip()}")
    else:
        rep.ok(f"AppInfo.privacyPolicyURL = {m.group(1).strip()}")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--ios-dir", type=Path, default=Path(__file__).resolve().parent.parent)
    ap.add_argument("--app", type=Path, help="できあがった AIVideoEdit.app(Release)")
    ap.add_argument("--info-plist", type=Path, help="xcodegen が作った App/Info.plist(--app が無いとき)")
    ap.add_argument("--store-submission", action="store_true", help="審査に出すビルドの確かめ(プライバシーポリシーの URL も)")
    a = ap.parse_args(argv)
    ios: Path = a.ios_dir.resolve()
    rep = Report()

    print("== コード ==")
    src_found, perms = scan_sources(ios, rep)
    check_icon(ios, rep)

    print("== プライバシーマニフェスト ==")
    mpath = ios / "App" / "PrivacyInfo.xcprivacy"
    declared: dict[str, set[str]] = {}
    if not mpath.is_file():
        rep.error(f"{mpath.relative_to(ios)} が無い")
    else:
        try:
            declared = check_manifest(load_plist(mpath), rep, "App/PrivacyInfo.xcprivacy")
        except Exception as e:  # noqa: BLE001
            rep.error(f"PrivacyInfo.xcprivacy を読めない: {e}")

    bin_found: dict[str, list[str]] = {}
    info: dict | None = None
    if a.app:
        app = a.app.resolve()
        print(f"== できあがったアプリ ({app.name}) ==")
        if not (app / "Info.plist").is_file():
            rep.error(f"アプリが無い・Info.plist が無い: {app}")
        else:
            info = load_plist(app / "Info.plist")
            check_app_bundle(app, ios, rep)
            bin_found = scan_binary(app, info, rep)
    elif a.info_plist:
        info = load_plist(a.info_plist)

    print("== 理由が必要な API とマニフェストの突き合わせ ==")
    for cat in VALID_REASONS:
        where = (src_found.get(cat) or []) + (bin_found.get(cat) or [])
        if where and cat not in declared:
            rep.error(f"{SHORT[cat]} を使っている({', '.join(where[:4])})のに、PrivacyInfo.xcprivacy に理由が無い"
                      "(App Store Connect が受け付けない: ITMS-91053)")
        elif where:
            rep.ok(f"{SHORT[cat]}: 使っている・理由 {sorted(declared[cat])} を書いてある")
        elif cat in declared:
            print(f"   注意: {SHORT[cat]} は書いてあるが、コード{'・実行ファイル' if a.app else ''}では見つからなかった(念のための申告なら問題ない)")
        else:
            rep.ok(f"{SHORT[cat]}: 使っていない・書いていない")

    if info is not None:
        print("== Info.plist ==")
        check_info(info, perms, rep, built=a.app is not None)
    else:
        print("   (Info.plist は --app か --info-plist を渡したときだけ確かめる)")
        print(f"   コードが求める許可の文言: {sorted(perms)}")

    if a.store_submission:
        print("== 審査に出すビルド ==")
        check_store_submission(ios, rep)

    print(f"== 結果: 問題 {rep.errors} 件・注意 {rep.warnings} 件 ==")
    return 1 if rep.errors else 0


if __name__ == "__main__":
    sys.exit(main())
