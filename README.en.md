[English](README.en.md) | [简体中文](README.md)

# NekoPlayer

A music and video player for Android, Windows, and Linux. Music comes from NetEase Cloud Music and KuGou; video connects directly to Bilibili. The app also provides account sync, community features, file storage, and an admin panel.

NekoPlayer is free and its source code is public. Redistribution is not allowed. See [License](#license).

The current release is **v3.0.0-fix** (Android `versionCode 52`). The desktop app has used Flutter since v1.2.0. The source for the legacy Compose desktop app is in `desktop/`. [v3.0.0-fix release notes (Chinese)](docs/RELEASE_v3.0.0-fix.md)

## Download and install

| Platform | Package | Notes |
| --- | --- | --- |
| Android 5.0+ (API 21) | `NekoPlayer-vX.Y.Z.apk` | Supports background playback and system media controls. Install over an older official APK to upgrade. |
| Android 4.4 | `NekoPlayer-vX.Y.Z-android4.4.apk` | Published separately, in the prerelease named `android4.4-vX.Y.Z`. |
| Windows x64 / ARM64 / x86 | `*-windows-*-setup.exe` | Installer. Choose the one for your architecture. |
| Windows x64 / ARM64 / x86 / ARM32 | `*-windows-*-portable.zip` | Portable: unzip and run. Settings and caches stay in the `UserData` folder next to the program. |
| Linux x64 / ARM64 / x86 / ARMv7 | `.deb` / `.rpm` / `.pkg.tar.zst` / `.AppImage` / `.tar.gz` | Requires GTK 3 and libmpv. The 32-bit packages need mpv 0.29 or later. On Arch Linux, install the `.pkg.tar.zst` with `sudo pacman -U`. |

The release page includes installers for all platforms and a `SHA256SUMS` file to verify downloads. [Download Android APK](https://github.com/H2Omeow/NekoPlayer/releases/download/v3.0.0-fix/NekoPlayer-v3.0.0-fix.apk) · [v3.0.0-fix downloads](https://github.com/H2Omeow/NekoPlayer/releases/tag/v3.0.0-fix) · [Release history](https://github.com/H2Omeow/NekoPlayer/releases)

## What's new in v3.0.0

- More devices: the minimum is now Android 5.0, with a separate package for Android 4.4. There are new packages for 32-bit Windows, 32-bit Linux, and Windows 10 on ARM32, plus a portable Windows version, an AppImage, and a pacman package.
- Bilibili: watch live streams, send private messages, and search for users, live rooms, and articles. Danmaku can have colors and positions, and there is an editor for advanced danmaku. Comments show animated pictures and can include pictures.
- Music: song identification, a ring spectrum around the cover, finer control over the look of floating lyrics, and statistics for listening and watching. Changing the speed no longer causes obvious distortion.
- Generated subtitles and lyrics: videos without subtitles and songs without lyrics can be transcribed on your device, with a choice of three speech models. Video downloads include the subtitles.
- Settings can be searched, and the desktop app sorts them into categories.
- Android home screen widgets (player, lyrics, shortcuts, and today's listening) and quick settings tiles.
- Local media: scan the music and videos on your device and add them to playlists and favorites. Songs that are missing on another device can be found again.
- Storage: see how much space each kind of data and each file uses, and set limits and automatic cleanup.
- Wallpaper library: choose from the gallery or use your own pictures and videos. Wallpapers can change at random, be kept in the cloud, and be shared by link.
- Public file library: publish files from cloud storage for everyone to search and download, and save files that others published.
- Cloud storage: thumbnails in the file list, new public categories, and shares without an expiry date.
- Quick fixes: small fixes are downloaded in the background (a few MB) and take effect the next time you open the app, with nothing to reinstall (Android 10 or later, 64-bit computers, and 32-bit ARM devices).

See the [v3.0.0 release notes](docs/RELEASE_v3.0.0.md) (Chinese). For the previous release, see the [v2.0.0 release notes](docs/RELEASE_v2.0.0.md) (Chinese).

## Features

### Video (Bilibili)

- The dedicated video tab offers search, recommendations, popular videos, category filters, and direct BV input. Search covers videos, live rooms, users, articles, anime, and films. Resume videos from the home page. After signing in, browse your Bilibili history, favorites, watch later list, and followed creators.
- The player supports quality switching, playback speed, fullscreen, resume, multi-part videos and collections, interactive videos, and related videos. Comments can be liked, replied to, reported, and posted with pictures, and animated pictures play in place. Videos keep playing in the bottom bar after you leave the page.
- Live streams: browse by area, see which streamers you follow are live, read and send danmaku, like and follow, and switch quality and line. Tipping is not offered.
- Private messages: read and answer Bilibili messages, with pictures.
- Hide videos and creators you are not interested in, and share links to videos and live rooms.
- Bilibili subtitles (with language selection) and chapters. Subtitles can be saved as SRT files and are included in video downloads; videos without any can be transcribed on your device. Android also supports portrait fullscreen and picture-in-picture.
- Videos can be played as music without interrupting the sound, and added to the queue, playlists, and favorites.
- Danmaku supports scrolling, top, and bottom modes, with controls for font size, speed, opacity, display area, density, outline, shadow, and color. Android also supports keyword blocking and duplicate merging. Choose the color, position, and size when sending, or edit, preview, and send advanced danmaku.
- Bilibili sign-in supports QR codes and cookie import. Android also supports in-app web sign-in. Signing in lets you send danmaku and comments, like videos, give coins, add favorites, and follow creators.
- On Android, the player can refresh the video URL and switch to a lower quality after a network playback error.

### Music

- Streaming from NetEase Cloud Music and KuGou, with downloads, caching, queue, playback modes, and speed control.
- Separate search for NetEase, KuGou, and Bilibili, with the source shown on each card. Music video search, trending searches, and suggestions use their official interfaces too.
- You can import your own source subscriptions.
- Local media: scan the whole device or the folders you choose. Local songs can go into playlists and favorites; local videos can be watched or played as music. Files stay where they are and are never uploaded automatically.
- Lyrics: scrolling, word-by-word highlight, translation, and floating and desktop lyrics with adjustable colors, outline, background, font, and position.
- Song identification: find out what's playing around you or on this device, then play it. Shazam does the matching. Only an audio fingerprint is sent, never the recording.
- Ring spectrum: bars around the cover follow the music, with a choice of styles and colors.
- Statistics: how long you listened each week, month, and year, and what you played most, with a separate page for videos. The records stay on your device.
- Android home screen widgets for the player, lyrics, shortcuts, and today's listening, plus quick settings tiles for playback, floating lyrics, the sleep timer, and song identification.
- Audio effects: system effects follow the device audio session; the professional chain is a local C++ DSP with a 10-band EQ, reverb, and 20 signature mastering presets.
- Accounts: NetEase login, KuGou SMS and QR login, with separate sessions for the standard and concept editions.

### Cloud storage

- Uploads and downloads go directly to object storage without passing through the server. Large files are transferred in parts and can be paused and resumed.
- Search, filter, sort, rename, and manage files in bulk. The list shows thumbnails for pictures, videos, audio, installers, and documents.

| Tier | Storage | Download per 5 hours | Download per week |
| --- | --- | --- | --- |
| Free | 5 GB | 500 MB | 5 GB |
| Pro (¥7.99/mo) | 32.5 GB | 1.625 GB | 16.25 GB |
| Max (¥32.5/mo) | 106 GB | 5.3 GB | 53 GB |
| Ultra (¥64.8/mo) | 212 GB | 10.6 GB | 106 GB |

- No tier limits the number of files or the size of a single file; only the total storage counts.
- Downloads pause when the quota runs out. Borrow from the weekly quota or use a reset card to continue. Reset cards come from weekly tasks and supporter plans.
- Sharing: web page links (the recipient signs in and uses their own quota) or direct file links (no sign-in, uses the sharer's quota), valid for 1, 7, or 30 days or with no expiry, and with an optional download limit.
- Public file library: publish your own files for anyone to search and download. Browsing needs no account. Saving a file that someone else published does not use your storage. You can withdraw a file at any time.
- Cloud storage requires a Skland binding; QR code, SMS, phone password, and a web-login fallback are supported.
- Free accounts inactive for 180 days have uploaded files removed (playlists, favorites, and history are unaffected); a notice is sent 7 days in advance.

### Wallpapers and storage

- Wallpaper library: use the pictures provided by the site, or your own pictures and videos, with one for landscape and one for portrait. Wallpapers can change at random, be kept in the cloud, or be shared by link.
- Storage: see how much space caches, downloads, and wallpapers use. Set a limit and automatic cleanup for each kind, and mark single files to keep.

### Community

- Posts with text, pictures, and a song, visible to the people you choose. Posts can be liked and replied to, and likes, replies, and follows appear in a notification list.
- Discover page with songs people are playing, popular playlists, and recently active people. You can choose not to appear there.
- One-to-one messaging with text, pictures, songs, playlists, and quoted replies, plus follows, user search, and public profiles.
- Posts, replies, messages, comments, and users can be reported to the admins.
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
./deploy/flutter-low-resource.sh build linux --release --no-tree-shake-icons
```

Packaging DEB, RPM, pacman packages, AppImage, and tar.gz is documented in [desktop_flutter/README.en.md](desktop_flutter/README.en.md).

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
- Community posts, replies, messages, follows, and share records are stored on the server, and community pictures are kept in object storage. Posts, listening history, and other items on your profile are shown to the people you choose.
- Everyone can see and download files in the public file library. When you withdraw a file, the copies others saved stop working too.
- Share links expose only the fields selected when sharing and never include audio files; deleting a share or recalling a message invalidates the link.
- NetEase and KuGou cookies are encrypted for sync; the Bilibili session stays on the device.
- No absolute security is guaranteed. If you do not want data uploaded, do not sign in or use sync, community, and cloud storage features.

## Known limitations

- Without a Bilibili account the quality cap is 720P; 1080P and above require signing in.
- Windows installers are not code-signed.
- Android 4.4 has no shadows and no dynamic lyrics, and cannot generate subtitles or lyrics. The 32-bit Windows app opens dynamic lyrics in the browser.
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
