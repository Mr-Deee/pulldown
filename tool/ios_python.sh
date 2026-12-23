#!/bin/sh
# Fetches what the iOS app needs to run yt-dlp: Python built for iOS (BeeWare), the yt-dlp
# zipapp, certifi (iOS Python has no access to the system's certificate store), and FFmpegKit
# (ffmpeg as a library, for joining and converting: MP3, MKV, WEBM, AVI...).
# Run once from the project root:  sh tool/ios_python.sh
# Run again to move to newer versions. The app also updates yt-dlp by itself.
set -e
PYTHON_RELEASE="3.14-b16"
PYTHON_TARBALL="Python-3.14-iOS-support.b16.tar.gz"
# FFmpeg-Kit Extended, LGPL "video" bundle: LAME (MP3), Opus, Vorbis, VPX, AOM, OpenH264, VideoToolbox.
FFMPEG_RELEASE="v0.11.3-ios"
FFMPEG_ZIP="bundle-video-ios-universal-small-lgpl.xcframework.zip"

cd "$(dirname "$0")/../ios"
mkdir -p Python/site
work=$(mktemp -d)

echo "Downloading Python for iOS ($PYTHON_RELEASE)..."
curl -fsSL -o "$work/python.tgz" \
  "https://github.com/beeware/Python-Apple-support/releases/download/$PYTHON_RELEASE/$PYTHON_TARBALL"
mkdir "$work/python"
tar xzf "$work/python.tgz" -C "$work/python"
rm -rf Python/Python.xcframework
mv "$work/python/Python.xcframework" Python/

echo "Downloading yt-dlp..."
curl -fsSL -o Python/yt-dlp.zip \
  "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp"

echo "Downloading certifi..."
python3 -m pip download --quiet --no-deps --only-binary=:all: -d "$work/wheels" certifi
rm -rf Python/site/certifi
(cd Python/site && unzip -q -o "$work"/wheels/certifi-*.whl 'certifi/*')

echo "Downloading FFmpegKit ($FFMPEG_RELEASE)..."
curl -fsSL -o "$work/ffmpeg.zip" \
  "https://github.com/akashskypatel/ffmpeg-kit-builders/releases/download/$FFMPEG_RELEASE/$FFMPEG_ZIP"
mkdir "$work/ffmpeg"
unzip -q "$work/ffmpeg.zip" -d "$work/ffmpeg"
mkdir -p FFmpeg
rm -rf FFmpeg/ffmpegkit.xcframework
mv "$work"/ffmpeg/*.xcframework FFmpeg/ffmpegkit.xcframework
# Debug symbols aren't needed in the app; Xcode signs the framework again when it embeds it.
find FFmpeg/ffmpegkit.xcframework -name dSYMs -type d -prune -exec rm -rf {} +
python3 -c "
import plistlib, sys
p = 'FFmpeg/ffmpegkit.xcframework/Info.plist'
d = plistlib.load(open(p, 'rb'))
for lib in d['AvailableLibraries']: lib.pop('DebugSymbolsPath', None)
plistlib.dump(d, open(p, 'wb'))
"
for binary in FFmpeg/ffmpegkit.xcframework/*/ffmpegkit.framework/ffmpegkit; do
  strip -S -x "$binary" 2>/dev/null
  rm -rf "$(dirname "$binary")/_CodeSignature"
done

rm -rf "$work"
echo "Done."
