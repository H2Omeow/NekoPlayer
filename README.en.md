[English](README.en.md) | [简体中文](README.md)

# NekoPlayer

A music and video player for Android, Windows, and Linux. Music comes from NetEase Cloud Music and KuGou; video connects directly to Bilibili. The app also provides account sync, community features, file storage, and an admin panel.

NekoPlayer is free and its source code is public. Redistribution is not allowed. See [License](#license).

The current release is **v2.0.0** (Android `versionCode 50`). The desktop app has used Flutter since v1.2.0. The source for the legacy Compose desktop app is in `desktop/`. [v2.0.0 release notes (Chinese)](docs/RELEASE_v2.0.0.md)

## Download and install

| Platform | Package | Notes |
| --- | --- | --- |
| Android 7.0+ (API 24) | `NekoPlayer-vX.Y.Z.apk` | Supports background playback and system media controls. Install over an older official APK to upgrade. |
| Windows x64 / ARM64 | `*-windows-*-setup.exe` | Choose the installer for your architecture. |
| Linux x64 / ARM64 | `.deb` / `.rpm` / `.tar.gz` | Requires GTK 3 and libmpv. |

The release page includes installers for all platforms and a `SHA256SUMS` file to verify downloads. [Download Android APK](https://github.com/H2Omeow/NekoPlayer/releases/download/v2.0.0/NekoPlayer-v2.0.0.apk) · [v2.0.0 downloads](https://github.com/H2Omeow/NekoPlayer/releases/tag/v2.0.0) · [Release history](https://github.com/H2Omeow/NekoPlayer/releases)

## What's new in v2.0.0

- New Year edition (December 24 to January 3): a countdown, a song timed to hit midnight, a New Year avatar frame, a red envelope, and a daily song draw. You can turn it off.
- Community: following and follower lists, public playlists, and separate privacy settings for each kind of activity.
- Video: Bilibili subtitles and chapters, and switching from video to music without a gap. Android adds portrait fullscreen and picture-in-picture.
- Music: music video search, trending searches, and suggestions now use official interfaces. Songs that cannot be played are explained and skipped. The third-party service behind the "Built-in" sources has shut down, so they are off by default; songs saved from built-in NetEase and KuGou still play.
- Windows: the app no longer crashes when you close it, and it runs more smoothly in large windows and at high resolutions.
- Cloud storage: free accounts no longer have limits on the number of files or the size of a single file.

See the [v2.0.0 release notes](docs/RELEASE_v2.0.0.md) (Chinese). For the previous release, see the [v1.8.3 release notes](docs/RELEASE_v1.8.3.md) (Chinese).

## Features

### Video (Bilibili)

- The dedicated video tab offers search, recommendations, popular videos, category filters, and direct BV input. Resume videos from the home page. After signing in, browse your Bilibili history, favorites, watch later list, and followed creators.
- The player supports quality switching, playback speed, fullscreen, resume, multi-part videos and collections, interactive videos, and related videos. Comments can be liked and replied to. Videos keep playing in the bottom bar after you leave the page.
- Bilibili subtitles (with language selection) and chapters. Android also supports portrait fullscreen and picture-in-picture.
- Videos can be played as music without interrupting the sound, and added to the queue, playlists, and favorites.
- Danmaku supports scrolling, top, and bottom modes, with controls for font size, speed, opacity, display area, density, outline, shadow, and color. Android also supports keyword blocking and duplicate merging.
- Bilibili sign-in supports QR codes and cookie import. Android also supports in-app web sign-in. Signing in lets you send danmaku and comments, like videos, give coins, add favorites, and follow creators.
- On Android, the player can refresh the video URL and switch to a lower quality after a network playback error.

### Music

- Streaming from NetEase Cloud Music and KuGou, with downloads, caching, queue, playback modes, and speed control.
- Separate search for NetEase, KuGou, and Bilibili, with the source shown on each card. Music video search, trending searches, and suggestions use their official interfaces too.
- You can import your own source subscriptions.
- Lyrics: scrolling, word-by-word highlight, translation, floating and desktop lyrics.
- Audio effects: system effects follow the device audio session; the professional chain is a local C++ DSP with a 10-band EQ, reverb, and 20 signature mastering presets.
- Accounts: NetEase login, KuGou SMS and QR login, with separate sessions for the standard and concept editions.

### Cloud storage

- Uploads and downloads go directly to object storage without passing through the server. Large files are transferred in parts and can be paused and resumed.
- Search, filter, sort, rename, and manage files in bulk.

| Tier | Storage | Download per 5 hours | Download per week |
| --- | --- | --- | --- |
| Free | 5 GB | 500 MB | 5 GB |
| Pro (¥7.99/mo) | 32.5 GB | 1.625 GB | 16.25 GB |
| Max (¥32.5/mo) | 106 GB | 5.3 GB | 53 GB |
| Ultra (¥64.8/mo) | 212 GB | 10.6 GB | 106 GB |

- No tier limits the number of files or the size of a single file; only the total storage counts.
- Downloads pause when the quota runs out. Borrow from the weekly quota or use a reset card to continue. Reset cards come from weekly tasks and supporter plans.
- Sharing: web page links (the recipient signs in and uses their own quota) or direct file links (no sign-in, uses the sharer's quota), valid for 1, 7, 30, or 365 days with an optional download limit.
- Cloud storage requires a Skland binding; QR code, SMS, phone password, and a web-login fallback are supported.
- Free accounts inactive for 180 days have uploaded files removed (playlists, favorites, and history are unaffected); a notice is sent 7 days in advance.

### Community

- One-to-one messaging with text and song cards, follows, follower feeds, user search, and public profiles.
- Online presence in conversations and profiles (15-second heartbeat, 70-second window).
- Public share pages with web playback and deep links; files can be sent to friends in one tap.
- Following and follower lists and public playlists. Choose separately who sees what you are listening to, your listening history, favorites, comments, and public playlists.
- Message scope, blocking, push notifications, and unread counts.

### Sync

- Cloud sync for playback history, favorites, playlists, NetEase cookies, and both KuGou editions' cookies.
- Local sessions take priority; a blank device restores after sign-in.
- Cookies and sync payloads are encrypted on the server; sync uses per-section optimistic locking and returns 409 on conflict.

## Building

### Android

Requirements: JDK 17, Android SDK, NDK, CMake 3.22.1, and the bundled Gradle wrapper.

```bash
./gradlew assembleDebug
./gradlew assembleRelease   # requires signing environment variables
```

Signing uses `KEYSTORE_FILE`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, and `KEY_PASSWORD`; without them the release build is signed with the debug key. Pushing a `v*` tag triggers the GitHub Actions build for all platforms.

### Desktop (Flutter)

Requires Flutter SDK, CMake, Ninja, GTK 3, and libmpv for the target architecture:

```bash
export FLUTTER_BIN=/path/to/flutter
./deploy/flutter-low-resource.sh analyze
./deploy/flutter-low-resource.sh test
./deploy/flutter-low-resource.sh build linux --release
```

Packaging DEB/RPM/tar.gz is documented in [desktop_flutter/README.en.md](desktop_flutter/README.en.md).

### Tests

```bash
./gradlew :app:testDebugUnitTest :app:lintDebug
node --test deploy/*.test.*
```

Set `NATIVE_API_SMOKE=1` to run public endpoint smoke tests that do not send SMS or comments.

## Server

Accounts, cloud sync, community, cloud storage, and the Bilibili proxy run on self-hosted servers; no upstream credentials are embedded in the client. Deployment details are in [docs/SERVER_DEPLOY.md](docs/SERVER_DEPLOY.md).

## Tech stack

Kotlin with Jetpack Compose, Media3 / ExoPlayer, Retrofit with OkHttp, Coil, Coroutines/Flow, DataStore, and manual dependency injection; audio effects use a C++ DSP over JNI. The desktop app is Flutter with media_kit; the server is Node.js 24 with `node:sqlite`.

## Privacy

- After signing in to the account center, playback history, favorites, playlists, and cookies are encrypted and stored on this site's server for cross-device sync.
- Cloud storage keeps file payloads in object storage and metadata in the server database; admin writes are recorded in an audit log.
- Community messages, follows, and share records are stored on the server; public profiles show only nickname, avatar, and bio.
- Share links expose only the fields selected when sharing and never include audio files; deleting a share or recalling a message invalidates the link.
- NetEase and KuGou cookies are encrypted for sync; the Bilibili session stays on the device.
- No absolute security is guaranteed. If you do not want data uploaded, do not sign in or use sync, community, and cloud storage features.

## Known limitations

- Without a Bilibili account the quality cap is 720P; 1080P and above require signing in.
- Windows installers are not code-signed.
- KuGou comment likes and deletion have no verified protocol and remain disabled.
- Server endpoints depend on upstream sites and may change; the app surfaces real error messages.

## Acknowledgements

- [Binaryify/NeteaseCloudMusicApi](https://github.com/Binaryify/NeteaseCloudMusicApi)
- [MakcRe/KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi)
- [bilibili-API-collect](https://github.com/SocialSisterYi/bilibili-API-collect)
- [Material Design 3](https://m3.material.io/), [Jetpack Compose](https://developer.android.com/jetpack/compose), [Media3](https://developer.android.com/guide/topics/media/media3)

## License

NekoPlayer is licensed under [PolyForm Strict 1.0.0](LICENSE). You may use it for free and read the source code. **Redistribution is not allowed.**

Work by others, such as the dynamic lyrics engine, media_kit, FFmpeg, and libmpv, keeps its own license. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Official installers are published only on this repository's [Releases](https://github.com/H2Omeow/NekoPlayer/releases) page.

## Disclaimer

The project is for learning and research. Music and video rights belong to the respective platforms and authors.

## Contributing

Issues and pull requests are welcome. Changes touching server endpoints should include verification steps. By submitting a change you allow this project to use, modify, and publish it.
