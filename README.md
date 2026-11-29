# ZiTiA

ZiTiA is a SwiftUI music discovery and collection app built around the radio
soundtracks of Grand Theft Auto. Identify music playing nearby, explore the
bundled station catalogue, and keep a personal collection of discoveries.

## Features

- Identify nearby songs with ShazamKit and save discoveries locally.
- Browse stations and songs, track collection progress, and open Apple Music
  or Spotify links.
- Listen to available song previews through MusicKit.
- Add diary memories, follow a weekly station hunt, and generate shareable
  weekly mixtape covers with preview playback.
- Find collected songs with Spotlight and use Siri or Shortcuts to collect a
  song or play the latest discovery.
- Follow background Siri recognition through a Live Activity on iPhone.
- Use the app in English, French, Spanish, Brazilian Portuguese, German, or Italian.

## Run in Xcode

### Requirements

- A Mac with Xcode. The project is maintained with **Xcode 27.2** and uses the
  `project.xcproj` project format; use that version or a compatible newer version.
- An iOS Simulator runtime or an iPhone running **iOS 18 or later**.
- An Apple development team for signing when running on a physical device.

The app uses Apple system frameworks; there are no third-party packages or
backend services to install. Spotify developer credentials are only needed for
the optional catalogue maintenance script, not to run the app.

### Launch the app

1. Clone the repository:

   ```sh
   git clone https://github.com/iFaroukGN/zitia.git
   cd zitia
   ```

2. In Xcode, choose **File > Open** and select
   `ZiTiA-build/ZiTiA.xcodeproj`.
3. Select the **ZiTiA** scheme and an **iPhone simulator** as the run destination.
4. Press **⌘R** or choose **Product > Run**.

For a physical iPhone, connect the device and select it as the run destination.
Under **Signing & Capabilities**, select your development team for both the
**ZiTiA** and **CollectionActivityExtension** targets. The repository includes
the original team's signing settings; if necessary, replace the bundle IDs with
unique identifiers and keep the extension ID prefixed by the app's ID, for example
`com.example.zitia` and `com.example.zitia.CollectionActivityExtension`.

### Try music recognition and Siri

Open **Collect** and start a scan to grant microphone access. Play music nearby
and allow network access for recognition. Grant Apple Music access when prompted
to use previews; preview availability depends on the song and region.

Use a physical iPhone to validate recognition, Siri, Lock Screen controls, and
Live Activities. Before trying “Siri, collect this song in ZiTiA,” grant microphone
permission inside the app and enable Live Activities for ZiTiA in Settings.
Before asking Siri to play the latest discovery, play an in-app preview once to
grant Apple Music access. See [Siri setup and device checks](ZiTiA-build/SIRI.md)
for the full workflow.

## Repository layout

| Path | Contents |
| --- | --- |
| `ZiTiA-build/ZiTiA.xcodeproj` | Xcode project and shared ZiTiA scheme |
| `ZiTiA-build/ZiTiA/` | SwiftUI app, bundled catalogue, icons, and artwork |
| `ZiTiA-build/CollectionActivityExtension/` | Listening Live Activity widget |
| `ZiTiA-build/CollectionActivityShared/` | Shared activity attributes and intents |
| `ZiTiA-build/Localization/` | App and widget string catalogue |
| `ZiTiA-build/Tests/` | Standalone Swift validation checks |
| `ZiTiA-build/scripts/` | Localization and Siri build verification scripts |
| `catalog/` | Starter catalogue, Spotify link resolver, and offline tests |
| `Icon studies/` | Icon design studies and comparison images |

## Development checks

Run these commands from the repository root with Python 3.9 or later:

```sh
python3 ZiTiA-build/scripts/verify-localizations.py
python3 -m unittest discover -s catalog -p 'test_*.py' -v
```

For compiled localization and Siri checks, follow
[the validation instructions](ZiTiA-build/SIRI.md). The shared Xcode scheme does
not currently configure a unit test target; the checks above run separately.

See [catalogue maintenance](catalog/README.md) for optional Spotify link updates
and recognition verification notes, [station artwork notes](ZiTiA-build/STATION_COVERS.md),
and the [privacy policy](PRIVACY_POLICY.md) for data handling details.
