"""
Build a release installer for the machine this runs on.

    python ci/package.py 1.2.3            # -> dist/TraceOverlay-<os>-<arch>.<ext>

Steps: freeze src/bridge.py with PyInstaller (plus a static ffmpeg and the
assets it reads), build the Flutter app, drop the frozen bridge into the
bundle where app/lib/bridge.dart looks for it, and wrap the lot in the
platform's installer: DMG on macOS, Inno Setup on Windows, AppImage on Linux.

The asset names must match `updateAsset` in app/lib/update.dart.

ponytail: one script for all three runners instead of three shell dialects.
Needs flutter, and on Windows Inno Setup's iscc, on PATH; everything else is
pip-installed or downloaded here.
"""
from __future__ import annotations

import hashlib
import os
import platform
import shutil
import subprocess
import sys
import urllib.request
from importlib import metadata
from pathlib import Path

from ffmpeg_source import write_source

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "app"
BUILD = ROOT / "build" / "release"
DIST = ROOT / "dist"
NAME = "TraceOverlay"
# Update both together: the digests are the release's own asset digests.
LINUXDEPLOY = "1-alpha-20251107-1"
LINUXDEPLOY_SHA256 = {
    "x86_64": "c20cd71e3a4e3b80c3483cef793cda3f4e990aca14014d23c544ca3ce1270b4d",
    "aarch64": "620095110d693282b8ebeb244a95b5e911cf8f65f76c88b4b47d16ae6346fcff",
}


def arch() -> str:
    m = platform.machine().lower()
    return "arm64" if m in ("arm64", "aarch64") else "x64"


def asset_name() -> str:
    if sys.platform == "darwin":
        return f"TraceOverlay-macos-{arch()}.dmg"
    if sys.platform == "win32":
        return f"TraceOverlay-windows-{arch()}-setup.exe"
    return f"TraceOverlay-linux-{'aarch64' if arch() == 'arm64' else 'x86_64'}.AppImage"


def replace_tree(src: Path, dst: Path):
    shutil.rmtree(dst, ignore_errors=True)
    shutil.copytree(src, dst, symlinks=True)


def run(*cmd, **kw):
    print("+", " ".join(map(str, cmd)), flush=True)
    subprocess.run([str(c) for c in cmd], check=True, **kw)


def freeze_bridge() -> Path:
    """dist folder `bridge/` with the bridge exe, ffmpeg and `assets/`."""
    run(sys.executable, "-m", "PyInstaller", "--noconfirm", "--onedir",
        "--name", "bridge", "--paths", ROOT / "src",
        "--distpath", BUILD / "pyi", "--workpath", BUILD / "pyi-work",
        "--specpath", BUILD, ROOT / "src" / "bridge.py")
    out = BUILD / "pyi" / "bridge"
    import imageio_ffmpeg
    exe = "ffmpeg.exe" if sys.platform == "win32" else "ffmpeg"
    shutil.copy2(imageio_ffmpeg.get_ffmpeg_exe(), out / exe)
    # bridge.py finds presets two levels above its __file__, which PyInstaller
    # puts in _internal/; Bridge.root (Dart) resolves icons from this folder.
    shutil.copytree(ROOT / "assets" / "icons", out / "assets" / "icons",
                    dirs_exist_ok=True)
    shutil.copy2(ROOT / "assets" / "widget_presets.json", out / "assets")
    copy_licenses(out / "licenses")
    write_source(out / exe, sys.platform, out / "licenses" / "FFMPEG-SOURCE.txt")
    return out


def copy_licenses(out: Path):
    """Our license, the notices and every installed package's license files."""
    shutil.copytree(ROOT / "licenses", out, dirs_exist_ok=True)
    for name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
        shutil.copy2(ROOT / name, out)
    for dist in metadata.distributions():
        for f in dist.files or []:
            if f.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE")):
                src = Path(dist.locate_file(f))
                if src.is_file():
                    shutil.copy2(src, out / f"{dist.metadata['Name']}-{f.name}")


def flutter(target: str, version: str):
    # GitHub sets both in Actions; a local build gets no update feed.
    repo = os.environ.get("GITHUB_REPOSITORY")
    feed = f"https://github.com/{repo}/releases" if repo else ""
    run("flutter", "build", target, "--release",
        f"--build-name={version}",
        f"--build-number={os.environ.get('GITHUB_RUN_NUMBER', '1')}",
        f"--dart-define=APP_VERSION={version}",
        f"--dart-define=UPDATE_URL={feed}",
        cwd=APP, shell=sys.platform == "win32")  # flutter is a .bat there


def macho_files(root: Path) -> list[Path]:
    out = []
    for p in root.rglob("*"):
        if p.is_file() and not p.is_symlink():
            kind = subprocess.run(["file", "-b", str(p)], capture_output=True,
                                  text=True).stdout
            if "Mach-O" in kind:
                out.append(p)
    return out


def sign_macos(app: Path, identity: str):
    """Developer ID signing, inside-out: every binary, then bundles, then the app."""
    ent = ROOT / "ci" / "macos.entitlements"
    def sign(p: Path):
        run("codesign", "--force", "--timestamp", "--options", "runtime",
            "--entitlements", ent, "--sign", identity, p)
    for p in sorted(macho_files(app), key=lambda p: -len(p.parts)):
        sign(p)
    bundles = [p for p in app.rglob("*") if p.is_dir() and not p.is_symlink()
               and p.suffix in (".framework", ".xpc", ".app")]
    for p in sorted(bundles, key=lambda p: -len(p.parts)):
        sign(p)
    sign(app)
    run("codesign", "--verify", "--deep", "--strict", "--verbose=2", app)


def notarize(dmg: Path):
    """App Store Connect API key auth; APPLE_API_KEY holds the .p8 text."""
    key = BUILD / "AuthKey.p8"
    key.write_text(os.environ["APPLE_API_KEY"])
    try:
        run("xcrun", "notarytool", "submit", dmg, "--wait",
            "--key", key, "--key-id", os.environ["APPLE_API_KEY_ID"],
            "--issuer", os.environ["APPLE_API_ISSUER"])
    finally:
        key.unlink()  # the self-hosted Mac keeps its work folder
    run("xcrun", "stapler", "staple", dmg)


def package_macos(bridge: Path, out: Path):
    app = APP / "build/macos/Build/Products/Release" / f"{NAME}.app"
    replace_tree(bridge, app / "Contents/Resources/bridge")
    # CI sets MACOS_SIGN_IDENTITY (e.g. "Developer ID Application") plus the
    # APPLE_* notarization secrets. Without them: ad-hoc signature, enough for
    # Apple Silicon to run it, but Gatekeeper warns on a downloaded DMG.
    identity = os.environ.get("MACOS_SIGN_IDENTITY")
    if identity:
        sign_macos(app, identity)
    else:
        run("codesign", "--force", "--deep", "--sign", "-", app)
    stage = BUILD / "dmg"
    shutil.rmtree(stage, ignore_errors=True)
    stage.mkdir(parents=True)
    run("ditto", app, stage / app.name)
    (stage / "Applications").symlink_to("/Applications")
    run("hdiutil", "create", "-volname", NAME, "-srcfolder", stage,
        "-format", "UDZO", "-ov", out)
    if identity:
        run("codesign", "--force", "--timestamp", "--sign", identity, out)
        try:
            notarize(out)
        finally:
            (BUILD / "AuthKey.p8").unlink(missing_ok=True)


def package_windows(bridge: Path, out: Path, version: str):
    bundle = APP / "build/windows" / arch() / "runner/Release"
    replace_tree(bridge, bundle / "bridge")
    run("iscc", f"/DVersion={version}", f"/DSource={bundle}",
        f"/O{out.parent}", f"/F{out.stem}",
        ROOT / "ci" / "windows.iss")


def package_linux(bridge: Path, out: Path):
    bundle = APP / "build/linux" / arch() / "release/bundle"
    appdir = BUILD / "AppDir"
    shutil.rmtree(appdir, ignore_errors=True)  # linuxdeploy fills usr/lib too
    # Flutter wants lib/ and data/ beside its exe, so the bundle stays whole.
    replace_tree(bundle, appdir / "usr/bin")
    replace_tree(bridge, appdir / "usr/bin/bridge")
    desktop = BUILD / "trace_overlay.desktop"
    desktop.write_text(
        f"[Desktop Entry]\nType=Application\nName={NAME}\n"
        "Exec=trace_overlay\nIcon=trace_overlay\nCategories=Science;\n")
    icon = BUILD / "trace_overlay.png"
    shutil.copy2(APP / "macos/Runner/Assets.xcassets/AppIcon.appiconset/"
                       "app_icon_256.png", icon)
    # linuxdeploy copies in what the system provides (libmpv, GTK), so the
    # AppImage runs on machines without them.
    tool = BUILD / f"linuxdeploy-{platform.machine()}.AppImage"
    if not tool.exists():
        urllib.request.urlretrieve(
            "https://github.com/linuxdeploy/linuxdeploy/releases/download/"
            f"{LINUXDEPLOY}/{tool.name}", tool)
        tool.chmod(0o755)
    # Pinned and hashed: it ends up inside every AppImage we ship.
    digest = hashlib.sha256(tool.read_bytes()).hexdigest()
    if digest != LINUXDEPLOY_SHA256[platform.machine()]:
        tool.unlink()
        sys.exit(f"{tool.name}: sha256 {digest} does not match the pinned one")
    run(tool, "--appdir", appdir,
        "--executable", appdir / "usr/bin/trace_overlay",
        *[a for so in (appdir / "usr/bin/lib").glob("*.so")
          for a in ("--library", so)],
        "--desktop-file", desktop, "--icon-file", icon,
        "--output", "appimage",
        cwd=BUILD, env={**os.environ, "APPIMAGE_EXTRACT_AND_RUN": "1",
                        "LDAI_OUTPUT": str(out),
                        "ARCH": "aarch64" if arch() == "arm64" else "x86_64"})


def main():
    version = sys.argv[1].lstrip("v")
    BUILD.mkdir(parents=True, exist_ok=True)
    DIST.mkdir(exist_ok=True)
    out = DIST / asset_name()
    bridge = freeze_bridge()
    if sys.platform == "darwin":
        flutter("macos", version)
        package_macos(bridge, out)
    elif sys.platform == "win32":
        flutter("windows", version)
        package_windows(bridge, out, version)
    else:
        flutter("linux", version)
        package_linux(bridge, out)
    print("built", out)


if __name__ == "__main__":
    main()
