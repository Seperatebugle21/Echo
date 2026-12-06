#!/bin/bash
#
# Builds Mornye (https://github.com/mornyeapp/Mornye, LGPL-3.0), which Echo
# embeds as a Flutter module, for iOS:
#
#   1. its Rust backend (Mornye/rust_backend) as a static XCFramework plus
#      UniFFI Swift bindings, staged into the mornye_backend pod;
#   2. the Flutter module, its plugins and the engine as XCFrameworks
#      (flutter build ios-framework) in Mornye/build/ios-framework/Release;
#   3. Mornye/build/xcodegen.yml, which project.yml includes when
#      ECHO_WITH_MORNYE=YES: it links and embeds those frameworks in Echo and
#      adds Mornye's Now Playing extension when the SDK has iOS 27.
#
# Run it before `ECHO_WITH_MORNYE=YES xcodegen generate`. Needs a Mac with
# Xcode, CocoaPods, Rust (rustup) and the Flutter version in Mornye/.fvmrc on
# PATH. Without ECHO_WITH_MORNYE, Echo builds without Mornye and its button
# explains that this build has no Mornye.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MORNYE="$ROOT/Mornye"
OUTPUT="$MORNYE/build/ios-framework"
RELEASE="$OUTPUT/Release"
SPEC="$MORNYE/build/xcodegen.yml"

if [ "$(uname -s)" != "Darwin" ]; then
    echo "Mornye's iOS frameworks need macOS and Xcode." >&2
    exit 1
fi

command -v flutter >/dev/null 2>&1 || {
    echo "flutter is not on PATH. Install Flutter $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["flutter"])' "$MORNYE/.fvmrc")." >&2
    exit 1
}
if ! command -v cargo >/dev/null 2>&1; then
    if [ -x "$HOME/.cargo/bin/cargo" ]; then
        export PATH="$HOME/.cargo/bin:$PATH"
    else
        curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
            | sh -s -- -y --profile minimal
        export PATH="$HOME/.cargo/bin:$PATH"
    fi
fi

cd "$MORNYE"

# ---------------------------------------------------------------------------
# 1. Rust backend
# ---------------------------------------------------------------------------
echo "==> Building Mornye's Rust backend for iOS"
bash scripts/build_rust_backend.sh ios
BACKEND="$MORNYE/third_party/mornye_backend/ios/Backend"
rm -rf "$BACKEND"
mkdir -p "$BACKEND"
# CocoaPods does not follow nested symlinks; copy real files.
cp -R "$MORNYE/rust_backend/target/ios/MornyeBackendFFI.xcframework" "$BACKEND/"
cp "$MORNYE/rust_backend/target/ios/MornyeBackend.swift" "$BACKEND/"

# ---------------------------------------------------------------------------
# 2. Flutter module
# ---------------------------------------------------------------------------
# FFmpegKit's prebuilt XCFrameworks. Mornye's own app gets them through the
# plugin's Swift package; the pod `flutter build ios-framework` uses expects
# them in its Frameworks folder. Package.swift names the URLs and checksums.
FFMPEG="$MORNYE/third_party/ffmpeg_kit_flutter_new_audio/ios"
if [ ! -d "$FFMPEG/Frameworks/ffmpegkit.xcframework" ]; then
    echo "==> Downloading FFmpegKit's frameworks"
    python3 - "$FFMPEG" <<'PYTHON'
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request

ios = sys.argv[1]
manifest = open(os.path.join(ios, "ffmpeg_kit_flutter_new_audio", "Package.swift")).read()
tag = re.search(r'let ffmpegTag = "([^"]+)"', manifest).group(1)
base = re.search(r'let ffmpegBase = "([^"]+)"', manifest).group(1).replace("\\(ffmpegTag)", tag)
libraries = re.findall(r'\("([A-Za-z0-9_]+)", "([0-9a-f]{64})"\)', manifest)
assert libraries, "no FFmpeg libraries in Package.swift"
target = os.path.join(ios, "Frameworks")
os.makedirs(target, exist_ok=True)
with tempfile.TemporaryDirectory() as scratch:
    for name, checksum in libraries:
        url = f"{base}/{name}.xcframework.zip"
        archive = os.path.join(scratch, f"{name}.zip")
        with urllib.request.urlopen(url) as response, open(archive, "wb") as handle:
            shutil.copyfileobj(response, handle)
        digest = hashlib.sha256(open(archive, "rb").read()).hexdigest()
        if digest != checksum:
            raise SystemExit(f"{url}: checksum {digest}, expected {checksum}")
        unpacked = os.path.join(scratch, name)
        subprocess.run(["ditto", "-x", "-k", archive, unpacked], check=True)
        found = [os.path.join(root, entry) for root, entries, _ in os.walk(unpacked)
                 for entry in entries if entry == f"{name}.xcframework"]
        if not found:
            raise SystemExit(f"{url} has no {name}.xcframework")
        shutil.rmtree(os.path.join(target, f"{name}.xcframework"), ignore_errors=True)
        shutil.move(found[0], target)
        print(f"    {name}.xcframework ({tag})")
PYTHON
fi

echo "==> Preparing the Flutter module"
FLUTTER_ROOT="$(cd "$(dirname "$(command -v flutter)")/.." && pwd)"
flutter --version
dart scripts/prepare_flutter_sdk.dart --sdk "$FLUTTER_ROOT"
flutter pub get
dart scripts/gen_l10n.dart

echo "==> Building Mornye's frameworks"
rm -rf "$OUTPUT"
GIT_COMMIT="$(git -C "$ROOT" rev-parse --short=8 HEAD 2>/dev/null || echo unknown)"
flutter build ios-framework \
    --release --no-debug --no-profile --no-codesign \
    --output="$OUTPUT" \
    --dart-define=MORNYE_MOBILE=true \
    --dart-define="GIT_COMMIT=$GIT_COMMIT" \
    ${LASTFM_API_KEY:+--dart-define="LASTFM_API_KEY=$LASTFM_API_KEY"} \
    ${LASTFM_API_SECRET:+--dart-define="LASTFM_API_SECRET=$LASTFM_API_SECRET"}

# Assets Mornye's own release prunes from the iOS bundle.
ASSETS="$RELEASE/App.xcframework/ios-arm64/App.framework/flutter_assets"
if [ -d "$ASSETS" ]; then
    rm -rf "$ASSETS/packages/media_kit/assets/web" \
        "$ASSETS/packages/record_web" \
        "$ASSETS/packages/flutter_local_notifications_web"
    rm -f "$ASSETS/assets/licenses/usb.txt" "$ASSETS/assets/licenses/oboe.txt" \
        "$ASSETS/assets/licenses/wavpack.txt" "$ASSETS/assets/licenses/flac.txt"
fi

# ---------------------------------------------------------------------------
# 3. XcodeGen spec for Echo
# ---------------------------------------------------------------------------
echo "==> Writing $SPEC"
SDK_VERSION="$(xcrun --sdk iphoneos --show-sdk-version)"
PODS_XCCONFIG="$MORNYE/.ios/Pods/Target Support Files/Pods-Runner/Pods-Runner.release.xcconfig"
python3 - "$RELEASE" "$SPEC" "$SDK_VERSION" "$PODS_XCCONFIG" <<'PYTHON'
import os
import plistlib
import re
import shlex
import shutil
import subprocess
import sys

release, spec, sdk_version, pods_xcconfig = sys.argv[1:5]
# project.yml includes this spec with relativePaths: false.
root = os.path.dirname(os.path.dirname(os.path.dirname(spec)))

def kind(xcframework):
    """'dynamic', 'static' or 'library' (a static .a) for the device slice."""
    with open(os.path.join(xcframework, "Info.plist"), "rb") as handle:
        info = plistlib.load(handle)
    for library in info["AvailableLibraries"]:
        if library.get("SupportedPlatform") != "ios" or library.get("SupportedPlatformVariant"):
            continue
        path = os.path.join(xcframework, library["LibraryIdentifier"], library["LibraryPath"])
        if path.endswith(".a"):
            return "library", path
        binary = os.path.join(path, os.path.splitext(os.path.basename(path))[0])
        description = subprocess.run(["file", "-b", binary], capture_output=True, text=True).stdout
        return ("dynamic" if "dynamically linked" in description else "static"), path
    raise SystemExit(f"{xcframework} has no iOS device slice")

def tidy(xcframework):
    """Makes a framework sit next to Echo's own XCFrameworks: no debug
    symbols (Xcode copies them all to one place, where some collide) and, for
    a static library, its headers in a folder of its own (Xcode copies every
    library's headers to one include folder, where Echo's IDevice already has
    a module.modulemap). A signed XCFramework (Flutter's own) stays as it
    is: changing it would break its signature, which Xcode checks."""
    if os.path.isdir(os.path.join(xcframework, "_CodeSignature")):
        return
    info_path = os.path.join(xcframework, "Info.plist")
    with open(info_path, "rb") as handle:
        info = plistlib.load(handle)
    name = os.path.basename(xcframework)[: -len(".xcframework")]
    for library in info["AvailableLibraries"]:
        slice_dir = os.path.join(xcframework, library["LibraryIdentifier"])
        symbols = library.pop("DebugSymbolsPath", None)
        if symbols:
            shutil.rmtree(os.path.join(slice_dir, symbols), ignore_errors=True)
        headers = library.get("HeadersPath")
        if headers:
            headers_dir = os.path.join(slice_dir, headers)
            if os.path.exists(os.path.join(headers_dir, "module.modulemap")):
                nested = os.path.join(headers_dir, name)
                os.makedirs(nested, exist_ok=True)
                for entry in os.listdir(headers_dir):
                    if entry != name:
                        shutil.move(os.path.join(headers_dir, entry), nested)
    with open(info_path, "wb") as handle:
        plistlib.dump(info, handle)

dependencies = []
linked_names = set()
library_names = set()
for name in sorted(os.listdir(release)):
    if not name.endswith(".xcframework"):
        continue
    path = os.path.join(release, name)
    tidy(path)
    framework_kind, slice_path = kind(path)
    linked_names.add(name[: -len(".xcframework")])
    if framework_kind == "library":
        library_names.add(re.sub(r"^lib|\.a$", "", os.path.basename(slice_path)))
    dependencies.append((os.path.relpath(path, root), framework_kind))

# System frameworks and libraries the static pods need: CocoaPods would have
# put them on the Runner app's link line.
flags = []
if os.path.exists(pods_xcconfig):
    with open(pods_xcconfig) as handle:
        for line in handle:
            if line.startswith("OTHER_LDFLAGS"):
                tokens = shlex.split(line.split("=", 1)[1])
                index = 0
                while index < len(tokens):
                    token = tokens[index]
                    if token in ("-framework", "-weak_framework") and index + 1 < len(tokens):
                        framework = tokens[index + 1]
                        if framework not in linked_names:
                            flags += [token, framework]
                        index += 2
                        continue
                    if token.startswith("-l"):
                        if token[2:] not in library_names:
                            flags.append(token)
                    elif token == "-ObjC":
                        flags.append(token)
                    index += 1
pairs = []
index = 0
while index < len(flags):
    item = tuple(flags[index:index + 2]) if flags[index] in ("-framework", "-weak_framework") else (flags[index],)
    index += len(item)
    if item not in pairs:
        pairs.append(item)
if ("-ObjC",) not in pairs:
    pairs.insert(0, ("-ObjC",))
link_flags = [token for item in pairs for token in item]

lines = [
    "# Generated by Scripts/build-mornye.sh. Do not edit.",
    "targets:",
    "  Echo:",
    "    dependencies:",
]
for path, framework_kind in dependencies:
    lines.append(f"      - framework: {path}")
    lines.append(f"        embed: {'true' if framework_kind == 'dynamic' else 'false'}")
lines.append("      - target: MornyePlayerWidget")
lines.append("        embed: true")
has_link_extension = tuple(int(part) for part in sdk_version.split(".")[:1]) >= (27,)
if has_link_extension:
    lines.append("      - target: MornyeLinkNowPlaying")
    lines.append("        embed: true")
lines += [
    "    sources:",
    "      # The widget's buttons run this intent in Echo's process.",
    "      - path: Mornye/Extensions/PlayerWidget/PlayerControlIntent.swift",
    "    settings:",
    "      base:",
    "        SWIFT_ACTIVE_COMPILATION_CONDITIONS: \"$(inherited) ECHO_WITH_MORNYE\"",
    "        OTHER_LDFLAGS:",
    "          - \"$(inherited)\"",
]
for token in link_flags:
    lines.append(f'          - "{token}"')
lines += [
    "  MornyePlayerWidget:",
    "    type: app-extension",
    "    platform: iOS",
    "    sources:",
    "      - path: Mornye/Extensions/PlayerWidget",
    "      - path: Mornye/third_party/mornye_ios_host/ios/Classes/Shared/PlayerWidgetState.swift",
    "    settings:",
    "      base:",
    "        PRODUCT_BUNDLE_IDENTIFIER: com.echomusic.app.mornye.PlayerWidget",
    "        PRODUCT_NAME: MornyePlayerWidget",
    "        INFOPLIST_FILE: Configuration/MornyePlayerWidget-Info.plist",
    "        CODE_SIGN_ENTITLEMENTS: Configuration/MornyeExtensions.entitlements",
    "        APPLICATION_EXTENSION_API_ONLY: YES",
    "        SWIFT_ACTIVE_COMPILATION_CONDITIONS: \"$(inherited) PLAYER_WIDGET_EXTENSION\"",
    "        SKIP_INSTALL: YES",
    "        MARKETING_VERSION: \"1.0\"",
    "        CURRENT_PROJECT_VERSION: \"1\"",
]
if has_link_extension:
    lines += [
        "  MornyeLinkNowPlaying:",
        "    type: extensionkit-extension",
        "    platform: iOS",
        "    deploymentTarget: \"27.0\"",
        "    sources:",
        "      - path: Mornye/Extensions/LinkNowPlaying",
        "      - path: Mornye/third_party/mornye_ios_host/ios/Classes/Shared/LinkNowPlayingState.swift",
        "    settings:",
        "      base:",
        "        PRODUCT_BUNDLE_IDENTIFIER: com.echomusic.app.mornye.LinkNowPlaying",
        "        PRODUCT_NAME: MornyeLinkNowPlaying",
        "        INFOPLIST_FILE: Configuration/MornyeLinkNowPlaying-Info.plist",
        "        CODE_SIGN_ENTITLEMENTS: Configuration/MornyeExtensions.entitlements",
        "        APPLICATION_EXTENSION_API_ONLY: YES",
        "        SKIP_INSTALL: YES",
        "        MARKETING_VERSION: \"1.0\"",
        "        CURRENT_PROJECT_VERSION: \"1\"",
    ]

os.makedirs(os.path.dirname(spec), exist_ok=True)
with open(spec, "w") as handle:
    handle.write("\n".join(lines) + "\n")
print("\n".join(lines))
PYTHON

echo "Mornye is ready. Generate the project with: ECHO_WITH_MORNYE=YES xcodegen generate"
