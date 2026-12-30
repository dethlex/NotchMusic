# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

NotchMusic is a macOS app with no Dock icon and no status item that controls Apple's Music app and the Spotify desktop app from the MacBook notch: a collapsed "ears" view around the notch and a panel that expands on hover.

## Project rules

- **Everything is in English**: interface strings, code comments, commit messages, pull requests, README and any other documentation. There is no localization. `EnglishInterfaceTests` fails if Cyrillic appears in the app sources or in the automation prompt.
- **Every finished feature branch ends in a release.** The flow is: feature branch → pull request → squash merge into `main` → `scripts/release.sh`. Nothing is committed to `main` directly.
- The app never launches a player on its own. Every AppleScript in `MusicScripts` and `SpotifyScripts` is guarded by `if application "…" is running`, and `SpotifyBridge` also refuses to send anything while Spotify is not running; the only way a player gets started is the "Open Music" / "Open Spotify" button.
- No Apple event goes to a player that merely sits open, because the first one makes macOS ask for permission to control it. Events go to the shown player, to a player that has just reported that it started playing, and at launch to a running player that has answered before (`knownPlayers` in the defaults).
- The app listens to the shown player's audio only when the owner has turned on Live Equalizer, and only while music plays on a screen with a notch. The samples become four bar heights in memory; never store, log or send them. Without the setting there is no audio access, no permission prompt and no recording indicator.
- The only network traffic is the lyrics lookup at lrclib.net (title, artist, album, duration) and the artwork lookup at itunes.apple.com (artist and album; if the album is not found, artist and title; then the picture from `*.mzstatic.com`; artist and title again when the song is clicked, for its album page; what the American catalogue does not have is asked once more with `country=GB`; what no search returns is looked up by artist name and then in the artist's album list, `/lookup`), both with `User-Agent: NotchMusic/1.0`; and, only while Spotify is the shown player and there is a screen with a notch, the picture of its track from the address Spotify names, accepted only as https on `*.scdn.co` or `*.spotifycdn.com` (`SpotifyAddress`), with the same `User-Agent`. Do not add other requests or identifying data.
- `docs/superpowers/` holds local design notes and plans and is gitignored.

## Commands

There is no linter and no package manager; the project has no third-party dependencies.

```bash
# All tests
xcodebuild test -project NotchMusic.xcodeproj -scheme NotchMusic -destination 'platform=macOS' -derivedDataPath build/DerivedData > build/logs/test.log 2>&1; grep -E "error:|Executed [0-9]+ tests" build/logs/test.log | tail -5

# One class or one test
xcodebuild test -project NotchMusic.xcodeproj -scheme NotchMusic -destination 'platform=macOS' -derivedDataPath build/DerivedData -only-testing:NotchMusicTests/MusicControllerTests/testName

# Debug build (the only configuration with the debug hooks below)
xcodebuild build -project NotchMusic.xcodeproj -scheme NotchMusic -configuration Debug -destination 'platform=macOS' -derivedDataPath build/DerivedData
```

xcodebuild output is long; always send it to a file under `build/logs/` and grep it.

Products land in `build/DerivedData/Build/Products/<Configuration>/NotchMusic.app`. The copy the owner runs is a `Release` build signed with their certificate and copied to `/Applications/NotchMusic.app` with `ditto`.

### Releasing

```bash
scripts/release.sh --dry-run   # tests, build, checks and the zip, nothing published; works off main
scripts/release.sh             # next minor version after the latest v* tag
scripts/release.sh 2.0         # explicit version
```

The script refuses to run unless `main` is clean, pushed and not yet released. It runs the tests, builds a universal ad-hoc signed app, verifies it, zips it, creates the tag and the GitHub release with generated notes, then downloads the archive back and compares checksums.

Two choices in it are deliberate, do not undo them:

- **Ad-hoc signing** instead of the owner's Apple Development certificate, whose name contains their Apple ID.
- **`DEPLOYMENT_POSTPROCESSING=YES`**, which strips debug symbols. Without it the binary carries absolute paths of the build machine, including the user name. The script fails if the bundle contains `/Users/`, the home path, the user name or a debug hook.

The version lives in the git tag: `MARKETING_VERSION` in the project stays as is and the script overrides it (the build number is the commit count).

### Checking the live app

Do not move the user's pointer or capture the screen. Use these instead:

- Render tests (`NotchViewRenderTests`) write every panel state to `build/render/*.png`. `showcase.png` is the README picture; copy it to `docs/screenshot.png` when the panel's look changes.
- A Debug build listens for Darwin notifications: `notifyutil -p local.notchmusic.debug.pin` (hold the panel open; again to release), `.debug.snapshot` (writes the real panel to `~/Library/Caches/local.notchmusic.app/snapshot.png`), `.debug.announce` (names the current track under the notch, as a track change does), `.debug.toggle` (play/pause) and `.debug.favorite`. The last two act on the real player in the panel, so leave playback and favorites as you found them.
- Logs: `/usr/bin/log show --last 30s --info --predicate 'process == "NotchMusic" AND subsystem == "local.notchmusic.app"'` (categories `notch`, `music`, `lyrics`, `audio`).

The live equalizer has no debug hook: turn it on with `defaults write local.notchmusic.app liveEqualizer -bool true` before launching, watch the `audio` log category and take a `.debug.snapshot` (tall bars in it mean live heights; the idle animation never shows in a snapshot), then put the setting back.

Spotify can be checked only with the owner: a player that is not shown is asked nothing until it starts playing, and playback is theirs to start. The log line `active player: spotify` (category `music`) marks the switch, `<player> notification: …` every status the players push, and `<player> not shown: no access / no answer` a question that failed. The first question to Spotify makes macOS ask the owner for permission.

Only one instance should run at a time: stop the installed one before launching a Debug build, and start it again afterwards.

## Architecture

`AppDelegate` (in `NotchMusicApp.swift`) wires the objects and does nothing else: `MusicController` with its two bridges, `LyricsStore`, `TrackAnnouncer`, `LiveEqualizer` and `NotchWindowController`. Unit tests are hosted by the app, so it skips this wiring when it runs under XCTest.

**Music layer (`Music/`, `Model/`).** `MusicController` is the single writer of `PlayerState`, the `ObservableObject` the views read. It talks to a player only through the `MusicBridge` protocol, one bridge per `PlayerSource`: `AppleScriptMusicBridge` for Music and `SpotifyBridge` for Spotify, each running `NSAppleScript` through its own `AppleScriptRunner` (one dedicated `SerialThread` apiece, so a permission prompt for one player does not hold up the other); tests substitute fakes. State arrives two ways:

- Track and status changes are pushed by the players as distributed notifications, `com.apple.Music.playerInfo` and `com.spotify.client.PlaybackStateChanged` (`PlayerInfoParser`; Spotify's duration key differs). They must be observed by name: a nil name delivers nothing.
- Position, favorite flag and the rest come from the `live` script (`MusicScripts.live` or `SpotifyScripts.live`, the same list parsed by `LiveReply`; Spotify reports milliseconds and the script divides), polled once a second only while the panel is expanded and music is playing. Nothing is polled while collapsed.

**Which player is shown.** `SourceSelector` is the pure, tested rule: a player that starts playing takes the panel (of two, the one that started later); the next track of the hidden player does not take it back; when the shown player goes quiet or quits while the other one plays or is known and running, the other one is shown; with both silent the last one stays. The choice (`activePlayer`) is remembered. The selector only names a *candidate*: `MusicController.consider` asks that player for its state first and switches (`activate`) only with the answer in hand, so the panel never blinks while a permission prompt is open. A refused player is shown, as "No access", only while there is no other player to show: it is dropped from `knownPlayers`, and a known player that is running or launches takes the panel from it (`SourceSelector.denied`, `refused`). `activate` counts the change (`handovers`) and forgets everything known about the previous player's track; after every `await`, and in every delayed artwork task, the controller compares that count, so nothing started for one player lands on the other, even with the same song loaded in both. Without a Spotify bridge (as in most tests) the controller behaves exactly as it did with Music alone.

Spotify differs in three places: no favorite star (`starred` is gone from its scripting interface, `isFavorite` stays nil); its picture is downloaded by `SpotifyBridge` from the address the app names (redirects only to the same servers), not while the catalogue is suspended, with Apple's catalogue as the fallback after the last attempt and no "left over from another album" check, which is a Music quirk; a click opens the `spotify:track:` link the app itself reports (`trackLink`), with no catalogue lookup.

Music answers late, so the controller shows the result of a click before Music confirms it: `expectedStatus` for play/pause and `expectedFavorite` for the star. Answers that still carry the old value are ignored for a bounded number of attempts, then the UI falls back to what Music says. `PlaybackClock` extrapolates the position between polls; a backwards step smaller than `readingLag` is treated as measurement delay, not a seek. Any change here needs both sides covered: the instant response and the late or missing confirmation.

Artwork has two sources: Music (`MusicScripts.artwork`, which also says whether the track is streamed; three attempts 1.5 s apart) and an `ArtworkProvider` (`ITunesArtworkClient`, Apple's catalogue search). For streamed tracks Music's scripting interface often returns nothing, or the picture of an album played earlier, even one it never handed out before, for the whole length of the track, although its own window shows the right picture. So a streamed track shows only the catalogue's picture, and nothing while the catalogue is silent or has none: a wrong picture is worse than no picture. Music's own is kept only for streams without an artist or album, such as radio stations. For a library track Music's picture goes first and the catalogue is asked after the last attempt. A picture from Music identical to the last one is dropped when the album differs. The catalogue's album search misses some albums (a self-titled EP, for one), so the client then searches for the song and takes the album from that record. Some albums are missing from the default American catalogue altogether, so an empty result is followed by the same searches in the British one; the country is fixed because macOS does not tell the app which storefront Music uses. The search index also has holes: an album no search returns can still be in the artist's own list (`/lookup?id=<artist>&entity=album`), which is read last and matched by the exact album name, since a full discography makes loose matching unsafe. Catalogue answers, a missing picture included, are remembered per album; nothing is asked while there is no screen with a notch.

A click on the artwork or the title (`MusicController.openSong`) brings Music to the front at once and then asks the same client, as a `SongPageProvider`, for the song's catalogue link, rewritten to `music://` so that it opens in the app with the song on its album page. Without a link (not in the catalogue, no network) it falls back to Music's `reveal current track`. Music does not report which page it shows, so where a link or `reveal` lands can only be checked by eye.

`PlayerState.tint` is the accent colour of the artwork (`ArtworkTint`), used by the equalizer bars. It is set whenever a picture is shown and deliberately outlives it while the next track's picture loads; the controller clears it only when there is no track or the track turns out to have no picture.

**Live equalizer (`Audio/`, `Model/Spectrum*.swift`).** Off by default. `LiveEqualizer` owns the setting and runs an `AudioTap` only while it is on, the shown player is playing and a notch screen is present (`hasNotch`, set by the window controller). `PlayerAudioTap` is the real tap: a Core Audio process tap on the processes of one bundle id, the shown player's, so `LiveEqualizer` stops it and starts another when `PlayerState.source` changes (macOS 14.2+, "System Audio Recording" permission, purple indicator while it runs) with all setup on its own queue, because building it can take seconds; it is rebuilt when the output device changes. Samples go to a `SpectrumMeter` (one per tap run, so a late callback of a stopped tap cannot reach the next run), which wraps the pure `SpectrumAnalyzer`: a 1024-point FFT, four bands, each shown against its own recent peak. A 30 Hz timer hands the heights straight to `EqualizerBarsView.levels`, bypassing SwiftUI. `nil` means "nothing live": before the first non-silent buffer (a denied permission is just silence) and after a stop; the bars then run `EqualizerPattern`, the fixed pseudo-random keyframe loops of the idle animation.

**Lyrics (`Lyrics/`, `Model/SyncedLyrics.swift`).** `LyricsStore` follows the current track in `PlayerState` and asks a `LyricsProvider` (`LRCLIBClient`: exact `/api/get`, then `/api/search` filtered by name and a 2 s duration tolerance). Results, including "no lyrics", are cached in memory. Its `showsLyrics` flag decides the panel height and is kept steady while the next track's lyrics load, so the panel does not jump. `SyncedLyrics` parses LRC and yields the previous/current/next window for a position.

**Notch UI (`Notch/`).** `NotchWindowController` owns a borderless, non-activating `NSPanel` above the menu bar on the built-in display only. Collapsed, the panel ignores mouse events so clicks reach the menu bar; hover is detected with global and local `NSEvent` monitors, not by the window. `NotchGeometry` is the pure, tested source of every rectangle (collapsed, expanded, with and without lyrics). `NotchView` is SwiftUI driven by `NotchViewModel`, `PlayerState`, `LyricsStore` and `TrackAnnouncer`; `SettingsMenu` is the `NSMenu` behind the gear.

Everything drawn at the height of the notch itself is hidden behind the hardware cutout; only the ears beside it are visible. That is why `TrackAnnouncer` names a new track in a strip *below* the notch (`NotchGeometry.announcementHeight`): it announces a track that starts playing and differs from the one that played last, for three seconds, never while the panel is expanded. The shape grows with a bouncy spring and shrinks with a critically damped one (`NotchMotion`): a bounce on the way back lifts the bottom edge above the notch for a moment. When there is no screen with a notch, the panel is hidden and lyrics requests are suspended.

## Xcode project notes

- The app icon is drawn by code: edit `scripts/make-icon.swift` and run `swift scripts/make-icon.swift` to regenerate `NotchMusic/Assets.xcassets/AppIcon.appiconset`. Do not edit the PNGs by hand.
- The project uses synchronized folder groups: a new file under `NotchMusic/` or `NotchMusicTests/` is picked up without editing `project.pbxproj`.
- Info.plist is generated from `INFOPLIST_KEY_*` build settings (the automation prompt text is there, in both configurations) and merged with `NotchMusic-Info.plist`, which holds the one key Xcode has no build setting for, `NSAudioCaptureUsageDescription`. That file sits outside `NotchMusic/` on purpose: inside the synchronized folder it would be copied into the bundle's resources.
- Signing is manual with the owner's Apple Development team so that the permission to control Music survives rebuilds; sandbox and hardened runtime are off. Swift language mode 5, deployment target macOS 14.
- Tests inject short intervals (`favoriteSettleInterval`, `requestDelay`, `durationGrace`) instead of sleeping; keep new timing code injectable the same way.
