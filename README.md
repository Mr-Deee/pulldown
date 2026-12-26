# Pulldown

Video downloader for Android and iPhone. Share a link from any app and Pulldown downloads it.

## Build it

You need Flutter 3.27 or newer and an Android 10+ phone.

```
dart tool/setup.dart
flutter run --release
```

`setup.dart` generates the Gradle files to match your Flutter version. Run it once, and again if a
Flutter upgrade breaks the Android build (delete `android/*.gradle*`, `android/gradle*` and
`android/app/build.gradle*` first).

To get an APK you can send to people:

```
flutter build apk --release --split-per-abi
```

Use `app-arm64-v8a-release.apk` for almost every current phone. It is large because it carries
Python and ffmpeg. Release builds are signed with your debug key until you set up your own.

## iPhone

You need Xcode and an iPhone on iOS 15 or newer, with Developer Mode on
(Settings > Privacy & Security > Developer Mode).

```
sh tool/ios_python.sh      # once: fetches Python for iOS, yt-dlp, certifi and FFmpegKit
flutter run --release
```

The first time, open `ios/Runner.xcworkspace` in Xcode and choose your team under Signing & Capabilities
for both the Runner and ShareExtension targets. If the bundle ID `com.example.pulldown` is refused,
change it to one of your own (and `group.com.example.pulldown` in both `.entitlements` files and
`ios/Shared/PulldownShared.swift` to match).

How the iPhone version differs:

- **Share sheet:** tap Share in any app, then Pulldown (if it isn't listed, scroll the app row to the end, tap More
  and turn it on). Pick one of your shortcuts or a format; Pulldown opens and downloads it.
- **Shortcuts app (like R Downloader):** Shortcuts tab > **Add to Shortcuts app** installs a
  ready-made "Download with Pulldown" shortcut. Share from any app, pick it, and it downloads in the
  background with the "Download Video" action, without opening Pulldown, and saves to Photos. Run from
  Siri, the Action Button or the home screen it takes the copied link. Downloads longer than iOS
  allows in the background (about 25 seconds) offer to finish in Pulldown. The build signs this
  shortcut (`tool/make_ios_shortcut.sh`), which needs the Mac to be signed in to iCloud. Both actions,
  "Download Video" and "Download with Pulldown", are also there for building your own shortcuts.
- **Where files go:** videos are added to Photos and kept in Files > On My iPhone > Pulldown; audio
  goes to Files only.
- **Converting:** ffmpeg runs inside the app (FFmpegKit), so the same file types as on Android work:
  MP4, MOV, MKV, WEBM, AVI or the original file for video; MP3, M4A, OPUS, WAV, FLAC, OGG or the
  original for audio. Streams are copied when the type can hold them and only re-encoded when it can't.
  MP4 and MOV prefer H.264/HEVC so videos play in Photos; choose MKV or Original for 4K VP9/AV1.
- **Keep it open:** iOS pauses apps soon after you leave them, so long downloads continue when you come
  back to Pulldown.
- **Engine updates** download a new yt-dlp, which is used after Pulldown is restarted.
- It can't go on the App Store (Apple rejects video downloaders). Install it from Xcode; with a free
  Apple account the app has to be reinstalled every 7 days.

| iPhone part | Where |
|---|---|
| Download queue, files, logins, engine updates | `ios/Runner/PulldownCore.swift` |
| yt-dlp format choice and progress | `ios/Python/app/pulldown_engine.py` |
| Running Python in the app | `ios/Runner/PyEngine.m` |
| Running ffmpeg in the app | `ios/Runner/FFRunner.mm` |
| Saving to Photos | `ios/Runner/Media.swift` |
| The shortcut offered to the Shortcuts app | `tool/make_ios_shortcut.sh` |
| Share sheet entry | `ios/ShareExtension/ShareViewController.swift` |
| Shortcuts app action | `ios/Runner/DownloadIntent.swift` |

## Logo

`tool/make_logo.swift` draws it (`swift tool/make_logo.swift icon.png 1024 full 1.3` for the iPhone
icon); the Android icon is the same shapes in `android/app/src/main/res/drawable/ic_fg.xml`.

## Settings for files (both platforms)

- **Video file type / Audio file type:** the defaults. Each shortcut can pick its own ("720p MKV", "MP3").
- **Audio language:** for videos with dubbed soundtracks. Original language (default), the phone's
  language, or a specific one; if it isn't offered you get the original.

## How it works

| Part | Where |
|---|---|
| Flutter UI | `lib/` |
| Share menu entry | `ShareActivity.kt` |
| Queue, notifications, retries | `DownloadService.kt` |
| yt-dlp options, output parsing, error messages | `YtDlp.kt` |
| Saving to Movies/Pulldown and Music/Pulldown | `Library.kt` |
| Share sheet and icon shortcuts | `Shortcuts.kt` |
| Site logins | `LoginActivity.kt`, `Logins.kt` |

The engine is [yt-dlp](https://github.com/yt-dlp/yt-dlp) with ffmpeg, packaged by
[youtubedl-android](https://github.com/yausername/youtubedl-android). It updates itself every two
days, because sites change often. "Engine" in Settings updates it on demand.

## Limits

- Copy-protected (DRM) streams such as Netflix, and live streams still in progress, can't be downloaded.
- Some sites block downloaders some of the time, YouTube especially.

## Before you publish it

- The iPhone app includes FFmpegKit from
  [ffmpeg-kit-builders](https://github.com/akashskypatel/ffmpeg-kit-builders) (LGPL build of FFmpeg).
- youtubedl-android is GPL-3.0. If you give the app to others, you must offer them its source code
  under the same license.
- Google Play removes apps that download from YouTube. Distribute the APK directly instead.
- Only download videos you own or have permission to keep.
