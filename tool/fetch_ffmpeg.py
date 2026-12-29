#!/usr/bin/env python3
"""Downloads and verifies prebuilt minimal LGPL FFmpeg binaries for Sakuga.

Usage:
  python3 tool/fetch_ffmpeg.py <windows-x64|macos-arm64|linux-x64|android-arm64-v8a>
                               [--tag v7.1.1-sakuga.1]
                               [--repo foliageSea/sakuga-ffmpeg-builds]
                               [--dest <output-dir>]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import stat
import sys
import tarfile
import tempfile
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

DEFAULT_REPO = "foliageSea/sakuga-ffmpeg-builds"
DEFAULT_TAG = "v7.1.1-sakuga.1"

REPO_ROOT = Path(__file__).resolve().parent.parent

TARGET_SPECS: dict[str, dict[str, object]] = {
    "windows-x64": {
        "default_dest": REPO_ROOT / "build" / "windows" / "x64" / "runner" / "Release" / "ffmpeg",
        "binaries": ("ffmpeg.exe", "ffprobe.exe"),
        "notices": ("THIRD_PARTY_NOTICES.txt",),
    },
    "macos-arm64": {
        "default_dest": REPO_ROOT
        / "build"
        / "macos"
        / "Build"
        / "Products"
        / "Release"
        / "Sakuga.app"
        / "Contents"
        / "MacOS"
        / "ffmpeg",
        "binaries": ("ffmpeg", "ffprobe"),
        "notices": ("THIRD_PARTY_NOTICES.txt",),
    },
    "linux-x64": {
        "default_dest": REPO_ROOT / "build" / "linux" / "x64" / "release" / "bundle" / "ffmpeg",
        "binaries": ("ffmpeg", "ffprobe"),
        "notices": ("THIRD_PARTY_NOTICES.txt",),
    },
    "android-arm64-v8a": {
        "default_dest": REPO_ROOT / "android" / "app" / "src" / "main" / "jniLibs" / "arm64-v8a",
        "binaries": ("libffmpeg.so", "libffprobe.so"),
        "notices": (),
    },
}


def _http_get_bytes(url: str) -> bytes:
    headers = {"User-Agent": "Sakuga-FFmpeg-Fetcher/1.0"}
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token and url.startswith("https://github.com/"):
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=60) as resp:
        return resp.read()


def _http_download(url: str, dest: Path) -> None:
    headers = {"User-Agent": "Sakuga-FFmpeg-Fetcher/1.0"}
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token and url.startswith("https://github.com/"):
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=180) as resp, dest.open("wb") as out:
        shutil.copyfileobj(resp, out, length=1024 * 256)


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def _resolve_notices_dir(dest_dir: Path) -> Path:
    """Routes notice files into Contents/Resources on macOS .app bundles.

    macOS codesign treats every file inside Contents/MacOS/ as a code object;
    placing plain text files there breaks Xcode CodeSign.
    """
    parts = dest_dir.parts
    for i in range(len(parts) - 2):
        if parts[i].endswith(".app") and parts[i + 1] == "Contents" and parts[i + 2] == "MacOS":
            rel = Path(*parts[i + 3 :]) if i + 3 < len(parts) else Path()
            return Path(*parts[: i + 2]) / "Resources" / rel
    return dest_dir


def _extract_allowed(
    archive_path: Path,
    dest_dir: Path,
    binary_names: set[str],
    notice_names: set[str],
    notices_dir: Path,
) -> list[Path]:
    allowed_names = binary_names | notice_names
    extracted: list[Path] = []

    def _target_for(name: str) -> Path:
        base = notices_dir if name in notice_names and name not in binary_names else dest_dir
        base.mkdir(parents=True, exist_ok=True)
        return base / name

    if archive_path.name.endswith(".zip"):
        with zipfile.ZipFile(archive_path, "r") as zf:
            for info in zf.infolist():
                if info.is_dir():
                    continue
                name = Path(info.filename).name
                if name not in allowed_names:
                    continue
                target = _target_for(name)
                with zf.open(info, "r") as src, target.open("wb") as dst:
                    shutil.copyfileobj(src, dst)
                extracted.append(target)
    elif archive_path.name.endswith(".tar.gz"):
        with tarfile.open(archive_path, "r:gz") as tf:
            for member in tf.getmembers():
                if not member.isfile():
                    continue
                name = Path(member.name).name
                if name not in allowed_names:
                    continue
                src = tf.extractfile(member)
                if src is None:
                    continue
                target = _target_for(name)
                with src, target.open("wb") as dst:
                    shutil.copyfileobj(src, dst)
                extracted.append(target)
    else:
        raise RuntimeError(f"Unsupported archive format: {archive_path.name}")
    return extracted


def main() -> int:
    parser = argparse.ArgumentParser(description="Fetch verified minimal FFmpeg binaries for Sakuga.")
    parser.add_argument("target", choices=sorted(TARGET_SPECS.keys()))
    parser.add_argument("--tag", default=os.environ.get("SAKUGA_FFMPEG_TAG", DEFAULT_TAG))
    parser.add_argument("--repo", default=os.environ.get("SAKUGA_FFMPEG_REPO", DEFAULT_REPO))
    parser.add_argument("--dest", default=None, help="Override destination directory.")
    args = parser.parse_args()

    spec = TARGET_SPECS[args.target]
    dest_dir = Path(args.dest).resolve() if args.dest else Path(spec["default_dest"])
    binaries: tuple[str, ...] = spec["binaries"]  # type: ignore[assignment]
    notices: tuple[str, ...] = spec["notices"]  # type: ignore[assignment]
    notices_dir = _resolve_notices_dir(dest_dir)

    # Remove any legacy misplaced notice files inside Contents/MacOS/ so codesign succeeds.
    if notices_dir != dest_dir:
        for notice_name in notices:
            legacy_notice = dest_dir / notice_name
            if legacy_notice.is_file():
                legacy_notice.unlink()

    manifest_url = f"https://github.com/{args.repo}/releases/download/{args.tag}/manifest.json"
    print(f"Fetching manifest: {manifest_url}")
    manifest = json.loads(_http_get_bytes(manifest_url).decode("utf-8"))
    target_info = manifest.get("targets", {}).get(args.target)
    if not isinstance(target_info, dict):
        print(f"Target '{args.target}' not found in manifest for {args.tag}", file=sys.stderr)
        return 1

    expected_sha = str(target_info["sha256"]).lower()
    archive_url = str(target_info["url"])
    archive_name = str(target_info["filename"])

    stamp_dir = REPO_ROOT / "build" / ".ffmpeg-stamps"
    stamp_file = stamp_dir / f"{args.target}.stamp"
    expected_stamp = f"{args.tag}:{expected_sha}:{dest_dir}:{notices_dir}"
    if (
        stamp_file.is_file()
        and stamp_file.read_text(encoding="utf-8").strip() == expected_stamp
        and all((dest_dir / name).is_file() for name in binaries)
        and all((notices_dir / name).is_file() for name in notices)
    ):
        print(f"FFmpeg ({args.target} @ {args.tag}) already up to date in {dest_dir}")
        return 0

    dest_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="sakuga_ffmpeg_fetch_") as tmp:
        archive_path = Path(tmp) / archive_name
        print(f"Downloading {archive_url} ...")
        _http_download(archive_url, archive_path)
        actual_sha = _sha256_file(archive_path)
        if actual_sha.lower() != expected_sha:
            print(
                f"SHA-256 mismatch for {archive_name}: expected {expected_sha}, got {actual_sha}",
                file=sys.stderr,
            )
            return 1
        print(f"Verified SHA-256: {actual_sha}")

        extracted = _extract_allowed(
            archive_path,
            dest_dir,
            binary_names=set(binaries),
            notice_names=set(notices),
            notices_dir=notices_dir,
        )
        extracted_names = {p.name for p in extracted}
        missing = [name for name in binaries if name not in extracted_names]
        if missing:
            print(f"Archive {archive_name} missing required files: {missing}", file=sys.stderr)
            return 1

        if os.name != "nt":
            for bin_name in binaries:
                p = dest_dir / bin_name
                p.chmod(p.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)

    stamp_dir.mkdir(parents=True, exist_ok=True)
    stamp_file.write_text(expected_stamp + "\n", encoding="utf-8")
    print(f"Installed {len(binaries)} binaries to {dest_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
