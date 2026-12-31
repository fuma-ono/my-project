#!/usr/bin/env python3
"""check_release_compliance.py のテスト(標準ライブラリだけ。`python3 -m unittest ci/test_check_release_compliance.py`)。

小さな作り物の ios フォルダ・アプリで、問題を見落とさないこと・正しいものを止めないことを確かめる。
最後に、このリポジトリの本物のコードがコードの確かめを通ることも確かめる。
"""
from __future__ import annotations

import contextlib
import io
import plistlib
import struct
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import check_release_compliance as crc  # noqa: E402

GOOD_MANIFEST = {
    "NSPrivacyTracking": False,
    "NSPrivacyTrackingDomains": [],
    "NSPrivacyCollectedDataTypes": [],
    "NSPrivacyAccessedAPITypes": [
        {"NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryDiskSpace", "NSPrivacyAccessedAPITypeReasons": ["E174.1"]},
    ],
}
GOOD_INFO = {
    "CFBundleDisplayName": "Clipwrap",
    "CFBundleDevelopmentRegion": "ja",
    "CFBundleLocalizations": ["ja"],
    "CFBundleExecutable": "AIVideoEdit",
    "CFBundleIdentifier": "jp.fuma.vae.aivideoedit",
    "CFBundleShortVersionString": "1.0.0",
    "CFBundleVersion": "12",
    "MinimumOSVersion": "17.0",
    "UIDeviceFamily": [1, 2],
    "ITSAppUsesNonExemptEncryption": False,
    "UILaunchScreen": {"UIColorName": "LaunchBackground"},
    "UISupportedInterfaceOrientations~ipad": [
        "UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown",
        "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight",
    ],
    "CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconName": "AppIcon"}},
    "CFBundleIcons~ipad": {"CFBundlePrimaryIcon": {"CFBundleIconName": "AppIcon"}},
    "NSPhotoLibraryAddUsageDescription": "完成した動画を「写真」に保存するために使います。",
}
GOOD_SWIFT = """
import Photos
final class DiskSpace {
    // UserDefaults はコメントの中なので数えない
    var available: Int64? {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage.map { Int64($0) }
    }
    func save() async { _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
    func label() -> String { "UserDefaults は文字列の中なので数えない" }
}
#if DEBUG
enum Hooks { static func log() { print("debug only") } }
#endif
"""


def png(w: int, h: int, color_type: int) -> bytes:
    ihdr = struct.pack(">IIBBBBB", w, h, 8, color_type, 0, 0, 0)
    chunk = struct.pack(">I", len(ihdr)) + b"IHDR" + ihdr + struct.pack(">I", zlib.crc32(b"IHDR" + ihdr))
    return b"\x89PNG\r\n\x1a\n" + chunk


class Fixture:
    def __init__(self, root: Path, swift: str = GOOD_SWIFT, manifest: dict | None = None, icon_ct: int = 2) -> None:
        self.ios = root / "ios"
        (self.ios / "App" / "Views").mkdir(parents=True)
        (self.ios / "App" / "Main.swift").write_text(swift, encoding="utf-8")
        (self.ios / "App" / "Views" / "AboutView.swift").write_text(
            "enum AppInfo {\n    static let privacyPolicyURL: URL? = nil\n}\n", encoding="utf-8")
        icon = self.ios / "App" / "Assets.xcassets" / "AppIcon.appiconset"
        icon.mkdir(parents=True)
        (icon / "AppIcon-1024.png").write_bytes(png(1024, 1024, icon_ct))
        self.manifest = manifest if manifest is not None else GOOD_MANIFEST
        with open(self.ios / "App" / "PrivacyInfo.xcprivacy", "wb") as fh:
            plistlib.dump(self.manifest, fh)

    def app(self, info: dict | None = None, binary: bytes = b"\0NSURLVolumeAvailableCapacityForImportantUsageKey\0") -> Path:
        app = self.ios / "build" / "AIVideoEdit.app"
        app.mkdir(parents=True)
        with open(app / "Info.plist", "wb") as fh:
            plistlib.dump(info if info is not None else GOOD_INFO, fh)
        with open(app / "PrivacyInfo.xcprivacy", "wb") as fh:
            plistlib.dump(self.manifest, fh)
        (app / "Assets.car").write_bytes(b"car")
        (app / "AIVideoEdit").write_bytes(binary)  # nm には読めない(文字列だけで調べる)
        return app

    def info_plist(self, info: dict) -> Path:
        p = self.ios / "Info.plist"
        with open(p, "wb") as fh:
            plistlib.dump(info, fh)
        return p


def run(*args: str) -> tuple[int, str]:
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        code = crc.main(list(args))
    return code, buf.getvalue()


class ComplianceTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_good_sources_pass_and_comments_strings_debug_are_ignored(self) -> None:
        f = Fixture(self.root)
        code, out = run("--ios-dir", str(f.ios))
        self.assertEqual(code, 0, out)
        self.assertIn("UserDefaults: 使っていない", out)
        self.assertIn("DiskSpace: 使っている", out)

    def test_missing_declaration_is_an_error(self) -> None:
        f = Fixture(self.root, manifest={**GOOD_MANIFEST, "NSPrivacyAccessedAPITypes": []})
        code, out = run("--ios-dir", str(f.ios))
        self.assertEqual(code, 1)
        self.assertIn("DiskSpace を使っている", out)
        self.assertIn("ITMS-91053", out)

    def test_each_category_is_detected_in_sources(self) -> None:
        cases = {
            "UserDefaults": "let d = UserDefaults.standard",
            "UserDefaults ": "@AppStorage(\"k\") var k = 0",
            "FileTimestamp": "let a = try FileManager.default.attributesOfItem(atPath: p)",
            "FileTimestamp ": "let d = values.contentModificationDate",
            "SystemBootTime": "let t = ProcessInfo.processInfo.systemUptime",
            "SystemBootTime ": "let t = DispatchTime.now().uptimeNanoseconds",
            "ActiveKeyboards": "let m = UITextInputMode.activeInputModes",
        }
        for name, line in cases.items():
            with self.subTest(name=name):
                sub = self.root / name.strip() / str(len(name))
                f = Fixture(sub, swift=f"func f() {{\n    {line}\n}}\n",
                            manifest={**GOOD_MANIFEST, "NSPrivacyAccessedAPITypes": []})
                code, out = run("--ios-dir", str(f.ios))
                self.assertEqual(code, 1, out)
                self.assertIn(f"{name.strip()} を使っている", out)

    def test_avasset_creation_date_is_not_a_file_timestamp(self) -> None:
        f = Fixture(self.root, swift="func f() async { _ = try? await asset.load(.creationDate) }\n",
                    manifest={**GOOD_MANIFEST, "NSPrivacyAccessedAPITypes": []})
        code, out = run("--ios-dir", str(f.ios))
        self.assertEqual(code, 0, out)

    def test_wrong_reason_code_is_an_error(self) -> None:
        m = {**GOOD_MANIFEST, "NSPrivacyAccessedAPITypes": [
            {"NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryDiskSpace", "NSPrivacyAccessedAPITypeReasons": ["CA92.1"]}]}
        code, out = run("--ios-dir", str(Fixture(self.root, manifest=m).ios))
        self.assertEqual(code, 1)
        self.assertIn("この分類のものではない", out)

    def test_tracking_or_collected_data_is_an_error(self) -> None:
        for key, value in [("NSPrivacyTracking", True), ("NSPrivacyTrackingDomains", ["ads.example"]),
                           ("NSPrivacyCollectedDataTypes", [{"NSPrivacyCollectedDataType": "x"}])]:
            with self.subTest(key=key):
                f = Fixture(self.root / key, manifest={**GOOD_MANIFEST, key: value})
                code, _ = run("--ios-dir", str(f.ios))
                self.assertEqual(code, 1)

    def test_print_outside_debug_and_networking_are_errors(self) -> None:
        for name, swift in [("print", "func f() { print(secret) }\n"),
                            ("nslog", "func f() { NSLog(\"%@\", x) }\n"),
                            ("net", "func f() { _ = URLSession.shared }\n"),
                            ("web", "import WebKit\n"),
                            ("else", "#if DEBUG\n#else\nfunc f() { print(1) }\n#endif\n")]:
            with self.subTest(name=name):
                code, _ = run("--ios-dir", str(Fixture(self.root / name, swift=swift).ios))
                self.assertEqual(code, 1)

    def test_icon_with_alpha_is_an_error(self) -> None:
        code, out = run("--ios-dir", str(Fixture(self.root, icon_ct=6).ios))
        self.assertEqual(code, 1)
        self.assertIn("透明", out)

    def test_info_plist_permissions(self) -> None:
        f = Fixture(self.root)
        code, out = run("--ios-dir", str(f.ios), "--info-plist", str(f.info_plist(GOOD_INFO)))
        self.assertEqual(code, 0, out)
        # 使っていない許可の文言
        code, out = run("--ios-dir", str(f.ios), "--info-plist",
                        str(f.info_plist({**GOOD_INFO, "NSMicrophoneUsageDescription": "録音に使います。とても長い文。"})))
        self.assertEqual(code, 1)
        self.assertIn("使っていない許可の文言 NSMicrophoneUsageDescription", out)
        # 要るのに無い
        info = dict(GOOD_INFO)
        del info["NSPhotoLibraryAddUsageDescription"]
        code, out = run("--ios-dir", str(f.ios), "--info-plist", str(f.info_plist(info)))
        self.assertEqual(code, 1)
        self.assertIn("Info.plist に NSPhotoLibraryAddUsageDescription が無い", out)
        # 英語の文言・暗号の申告・言語・iPad の向き
        for key, value in [("NSPhotoLibraryAddUsageDescription", "Used to save videos to Photos."),
                           ("ITSAppUsesNonExemptEncryption", True), ("CFBundleLocalizations", ["en"]),
                           ("UISupportedInterfaceOrientations~ipad", ["UIInterfaceOrientationPortrait"])]:
            with self.subTest(key=key):
                code, _ = run("--ios-dir", str(f.ios), "--info-plist", str(f.info_plist({**GOOD_INFO, key: value})))
                self.assertEqual(code, 1)

    def test_query_schemes_allow_list(self) -> None:
        f = Fixture(self.root)
        code, out = run("--ios-dir", str(f.ios), "--info-plist",
                        str(f.info_plist({**GOOD_INFO, "LSApplicationQueriesSchemes": ["instagram"]})))
        self.assertEqual(code, 0, out)
        self.assertIn("LSApplicationQueriesSchemes = ['instagram']", out)
        code, out = run("--ios-dir", str(f.ios), "--info-plist",
                        str(f.info_plist({**GOOD_INFO, "LSApplicationQueriesSchemes": ["instagram", "fb"]})))
        self.assertEqual(code, 1)
        self.assertIn("決めていない口がある: ['fb']", out)
        code, out = run("--ios-dir", str(f.ios), "--info-plist",
                        str(f.info_plist({**GOOD_INFO, "LSApplicationQueriesSchemes": "instagram"})))
        self.assertEqual(code, 1)

    def test_built_app(self) -> None:
        f = Fixture(self.root)
        app = f.app()
        code, out = run("--ios-dir", str(f.ios), "--app", str(app))
        self.assertEqual(code, 0, out)
        self.assertIn("実行ファイル: DiskSpace", out)

    def test_built_app_binary_finds_undeclared_api_and_bad_build_number(self) -> None:
        f = Fixture(self.root)
        app = f.app(binary=b"\0NSUserDefaults\0systemUptime\0")
        code, out = run("--ios-dir", str(f.ios), "--app", str(app))
        self.assertEqual(code, 1)
        self.assertIn("UserDefaults を使っている", out)
        self.assertIn("SystemBootTime を使っている", out)
        f2 = Fixture(self.root / "b")
        code, out = run("--ios-dir", str(f2.ios), "--app", str(f2.app(info={**GOOD_INFO, "CFBundleVersion": "12-beta"})))
        self.assertEqual(code, 1)
        self.assertIn("ビルド番号", out)

    def test_bundled_manifest_must_match_and_no_media(self) -> None:
        f = Fixture(self.root)
        app = f.app()
        with open(app / "PrivacyInfo.xcprivacy", "wb") as fh:
            plistlib.dump({**GOOD_MANIFEST, "NSPrivacyAccessedAPITypes": []}, fh)
        (app / "sample.mov").write_bytes(b"x")
        code, out = run("--ios-dir", str(f.ios), "--app", str(app))
        self.assertEqual(code, 1)
        self.assertIn("コミットしたものと違う", out)
        self.assertIn("動画・音声のファイルがある", out)

    def test_store_submission_needs_privacy_policy_url(self) -> None:
        f = Fixture(self.root)
        code, out = run("--ios-dir", str(f.ios), "--store-submission")
        self.assertEqual(code, 1)
        self.assertIn("privacyPolicyURL が nil", out)
        (f.ios / "App" / "Views" / "AboutView.swift").write_text(
            'enum AppInfo {\n    static let privacyPolicyURL: URL? = URL(string: "https://example.invalid/privacy")\n}\n',
            encoding="utf-8")
        code, out = run("--ios-dir", str(f.ios), "--store-submission")
        self.assertEqual(code, 0, out)

    def test_this_repository_sources_pass(self) -> None:
        code, out = run("--ios-dir", str(HERE.parent))
        self.assertEqual(code, 0, out)


if __name__ == "__main__":
    unittest.main()
