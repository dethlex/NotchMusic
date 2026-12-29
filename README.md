# NotchMusic

Apple Music controls in the MacBook notch: artwork, track title, scrubbing,
playback buttons, favorites, and lyrics that follow the music.

<img src="docs/screenshot.png" width="380" alt="The expanded NotchMusic panel">

## Features

- **Collapsed**, the notch grows slightly wider: a small artwork on the left,
  equalizer bars on the right, tinted with the colour of the artwork. On pause
  the bars rest at the bottom; when playback is stopped or Music is closed,
  nothing is shown.
- **When a new track starts**, a strip slides out under the notch for three
  seconds with the title and the artist.
- **Hover over the notch** and the panel expands: artwork, title, artist and
  album, a progress bar you can scrub, and previous, play/pause and next
  buttons. Click the artwork or the title to open the song on its album page in
  Music.
- **A favorite star** to the right of the buttons: outlined when the track is
  not a favorite, filled when it is.
- **Lyrics** under the buttons: the previous, current and next line.
- **Live Equalizer**, off by default: the bars follow the real sound of Music
  instead of running their own pattern. See
  [Live Equalizer](#live-equalizer) for what it needs.
- **A menu under the gear**: Show Lyrics, Announce Track Changes, Live
  Equalizer, Launch at Login, Quit.

The app has no Dock icon and no menu bar icon. To quit, use the gear in the
expanded panel.

## Requirements

- macOS 14 or later.
- A MacBook with a notch. The panel lives only on the built-in display; with
  the lid closed it is hidden.
- Apple's Music app. Browsers and other players are not supported.

## Installation

1. Download `NotchMusic-<version>.zip` from
   [Releases](../../releases/latest) and unzip it.
2. Move `NotchMusic.app` to Applications and launch it.
3. The app is not notarized, so macOS refuses to open it the first time. Open
   System Settings → Privacy & Security, find the message about NotchMusic at
   the bottom and allow it to run. Alternatively, remove the quarantine flag in
   Terminal:

   ```bash
   xattr -dr com.apple.quarantine /Applications/NotchMusic.app
   ```

4. Allow NotchMusic to control Music when macOS asks. If you decline, the panel
   shows "No access to Music" and a button that opens the right section of
   System Settings.

The released build is ad-hoc signed, without a developer certificate. Because
of that, macOS asks for permission to control Music again after you install a
new version, and may do the same for Live Equalizer.

## What goes over the network

Three things, and nothing else:

- **Lyrics** come from [LRCLIB](https://lrclib.net), an open service. When the
  track changes, the app sends the title, artist, album and duration. With Show
  Lyrics unchecked, this request is not sent.
- **Artwork** of tracks in your library comes from Music itself. For tracks
  streamed from Apple Music, Music often hands out no picture, or the picture
  of an album played earlier, so for them the app asks Apple's public catalogue
  search (`itunes.apple.com`) with the artist and album, once per album, and
  downloads the picture from Apple's image servers (`mzstatic.com`). If that
  search does not return the album, one more is made with the artist and the
  track title, and if the American catalogue has neither, both are repeated in
  the British one. If no search returns the album, the app looks the artist up by
  name and goes through the artist's list of albums. A streamed track the
  catalogue does not have is shown without a picture. The catalogue is asked for a
  library track only when Music has no picture.
- **The album page** of a song: when you click the artwork or the title, the app
  asks the same catalogue search, American and then British, with the artist and
  the track title, or looks the album up in the artist's list, and Music opens the
  page it names. A song the catalogue does not have is shown with
  Music's own command instead.

No account, key or identifier is involved in any of them, and nothing is kept on
disk.

Not every song has lyrics: when there are no time-synced lyrics, the panel
looks the same as without them.

## Live Equalizer

Out of the box the equalizer bars are an animation that knows nothing about
the music. Check **Live Equalizer** under the gear and each of the four bars
shows one band of what Music is playing, from bass on the left to treble on
the right.

To do that the app has to listen to Music's output, so:

- macOS asks for the **System Audio Recording** permission the first time. You
  can change the answer later in System Settings → Privacy & Security →
  Screen & System Audio Recording → System Audio Recording Only.
- While the app listens, macOS shows its purple recording dot beside the
  Control Center icon. That is every moment music plays, which is why the
  setting is off by default.
- Only Music is listened to, never other apps or the microphone. The sound is
  turned into four numbers in memory and thrown away: nothing is recorded,
  stored or sent anywhere.
- The app listens only while the setting is on, music is playing and the
  built-in display is in use. On pause the dot goes away.

Without the permission, or whenever no sound arrives, the bars simply run
their usual animation. The setting needs macOS 14.2 or later and is hidden on
older systems. It has not been tried with AirPlay speakers, where the bars may
run ahead of the sound.

## Building from source

There are no third-party dependencies. The build was checked with Xcode 27.3.

```bash
xcodebuild build -project NotchMusic.xcodeproj -scheme NotchMusic -configuration Release -destination 'generic/platform=macOS' -derivedDataPath build/ReleaseData CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
```

The app appears in `build/ReleaseData/Build/Products/Release/NotchMusic.app`.
This command signs it ad hoc. To keep the permission to control Music across
rebuilds, open the project in Xcode and set your own development team under
Signing & Capabilities.

Tests:

```bash
xcodebuild test -project NotchMusic.xcodeproj -scheme NotchMusic -destination 'platform=macOS' -derivedDataPath build/DerivedData
```

## How it works

- The window is a borderless `NSPanel` above the menu bar; the interface is
  SwiftUI. While collapsed, the window lets clicks pass through.
- The app talks to Music through AppleScript. It never launches Music on its
  own: every request is made only if Music is already running.
- Music announces track changes with a notification. The app polls the playback
  position once a second while the panel is expanded and music is playing;
  while collapsed it does not poll at all.

## Limitations

- The interface is in English only.
- External displays are not supported.
- The collapsed "ears" take about 36 pt of the menu bar on each side of the
  notch and can cover the outermost menu or status item if it sits right next
  to the notch.
- Music reports a new favorite with a delay of a couple of seconds. The star
  changes at once and goes back if Music never confirms the change.

## License

[MIT](LICENSE)
