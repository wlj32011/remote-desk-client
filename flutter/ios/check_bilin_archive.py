"""Reject a stale or incomplete device build before exporting a BiLin archive."""

import argparse
import plistlib
import re
from pathlib import Path

# https://developer.apple.com/support/third-party-SDK-requirements/
PRIVACY_SDKS = {
    "Flutter", "FMDB", "SDWebImage", "device_info_plus", "file_picker",
    "image_picker_ios", "package_info_plus", "path_provider_foundation",
    "sqflite", "sqflite_darwin", "url_launcher_ios",
    "video_player_avfoundation", "wakelock_plus",
}
UNUSED_PICKERS = {"DKImagePickerController", "DKPhotoGallery", "SwiftyGif"}


def inspect(app, version, build):
    errors = []
    info = plistlib.loads((app / "Info.plist").read_bytes())
    expected = {
        "CFBundleIdentifier": "cn.bilinyuancheng.remote",
        "CFBundleDisplayName": "比邻远程",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": build,
        "UIDeviceFamily": [1, 2],
    }
    for key, value in expected.items():
        if info.get(key) != value:
            errors.append(f"{key} requires {value!r}, found {info.get(key)!r}")
    sdk = re.fullmatch(r"iphoneos([0-9]+)(?:\.[0-9]+)*", info.get("DTSDKName", ""))
    if not sdk or int(sdk[1]) < 26 or int(info.get("DTXcode", 0)) < 2600:
        errors.append("Xcode 26+ and the iOS 26+ device SDK are required")
    for key in ("NSLocalNetworkUsageDescription", "NSCameraUsageDescription",
                "NSPhotoLibraryUsageDescription"):
        if not info.get(key, "").strip():
            errors.append(f"missing {key}")
    if not (app / "PrivacyInfo.xcprivacy").is_file():
        errors.append("missing app privacy manifest")
    frameworks = app / "Frameworks"
    for framework in sorted(frameworks.glob("*.framework")):
        if framework.stem in UNUSED_PICKERS:
            errors.append(f"unexpected gallery dependency: {framework.name}")
        if framework.stem in PRIVACY_SDKS and not any(framework.rglob("PrivacyInfo.xcprivacy")):
            errors.append(f"missing SDK privacy manifest: {framework.name}")
    for name in ("Flutter", "App"):
        if not (frameworks / f"{name}.framework" / name).is_file():
            errors.append(f"missing {name} executable")
    for path in sorted(app.rglob("PrivacyInfo.xcprivacy")):
        try:
            data = plistlib.loads(path.read_bytes())
            if not isinstance(data, dict) or not data:
                errors.append(f"empty privacy manifest: {path.relative_to(app)}")
        except (ValueError, plistlib.InvalidFileException):
            errors.append(f"invalid privacy manifest: {path.relative_to(app)}")
    return errors


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("version")
    parser.add_argument("build")
    args = parser.parse_args()
    problems = inspect(args.app, args.version, args.build)
    if problems:
        raise SystemExit("\n".join(problems))
    print(f"BiLin {args.version} ({args.build}) passed local archive checks")
