# Collect with Siri in the background

## Play the last discovery

Say **“Siri, play my last discovery in ZiTiA.”** Alternatives include “Play my
latest discovery in ZiTiA,” “Play my last discovered song in ZiTiA,” and “Play my
last song in ZiTiA.” Say **“Siri, stop the preview in ZiTiA”** to stop.

First play a preview inside ZiTiA once and grant Apple Music access. The Siri
action checks existing authorization instead of opening a permission prompt.
It selects the song with the latest original discovery date; collecting the same
song again retains its original date. Undated legacy entries are excluded.

The action prepares an exact title/artist preview match, speaks “Here is a preview
of [title] by [artist], featured on [radio names],” then starts the preview. Radio
credits are omitted when unavailable and exclude album/playlist entries. They
describe catalogue associations, not a detected broadcast source. The spoken
introduction uses a system speech voice in the app's selected language, not
Siri's voice. Song titles, artist names, and station names keep their original text.

`PlayLastDiscoveryIntent` adopts `AudioPlaybackIntent` and runs without opening
the app. `LastDiscoveryPlayer` retains the speech synthesizer and audio player
independently of visible views. Its speech delegate completes the introduction
before music starts; it does not depend on Siri speaking a returned dialog.
The player exposes title/artist and pause, resume, and stop controls through Now
Playing. Pause/stop during the introduction cancels it. Startup has a 25-second
limit; a 90-second playback limit prevents a stalled stream from running forever.
Interruptions, headphone disconnection, and another play/collect action stop it.
Preview playback uses the existing audio background mode; no Live Activity or
microphone access is needed for playback.

Validate on an iPhone:

1. Discover a song and grant Apple Music permission by playing an in-app preview.
   Return Home, invoke the action, and confirm the title/artist/radio introduction
   finishes before the preview starts, with ZiTiA's UI remaining closed.
2. Lock the phone and repeat. Check Now Playing controls, pause/resume, headset
   controls, and “Stop the preview in ZiTiA.” Confirm playback continues after
   Siri dismisses and ends cleanly at the end of the preview.
3. Test a non-catalogue discovery and one with several radio credits. Confirm no
   invented station credit and no album/playlist credits.
4. Test an empty collection, missing Apple Music permission, unavailable preview,
   and no network. Confirm no stale audio or metadata and a useful Siri error.
5. Invoke again during the introduction and during playback. Start collection
   during playback, and start playback during collection. Confirm previous audio
   stops and no competing speech, music, or microphone session remains.
6. Unplug headphones and interrupt with a call during speech and music. Confirm
   playback stops. Cancel the shortcut before playback starts and try again.

The metadata policy checks can be run on a Mac:

```sh
xcrun swiftc -module-cache-path /private/tmp/zitia-policy-module-cache -parse-as-library ZiTiA/CollectionStore.swift ZiTiA/CollectionSpotlight.swift ZiTiA/DiscoveryPreview.swift Tests/DiscoveryPreviewChecks.swift -o /private/tmp/zitia-discovery-preview-checks
/private/tmp/zitia-discovery-preview-checks
```

These checks cover discovery ordering, missing metadata, and radio announcements.
They do not validate speech, audio routes, or Siri runtime behavior.

## Collect a song

Say **“Siri, collect this song in ZiTiA.”** Registered phrases are:

- Collect a song in ZiTiA
- Collect this song in ZiTiA
- Save this song in ZiTiA
- Save a song in ZiTiA
- Add this song to ZiTiA
- Identify this song with ZiTiA
- Identify a song with ZiTiA
- Recognize this song with ZiTiA

All phrases run the same recognition-and-save action. The action is also
available in Shortcuts, where a user can create a shortcut with a custom name
such as “Collect this song” to try invoking it without the app name.

Open ZiTiA once and use **Collect a song** to grant microphone permission before
using Siri. Live Activities must be enabled for ZiTiA in Settings. If either
requirement is missing, Siri explains what to enable without opening the app.

Siri starts a background scan and a Live Activity on the Lock Screen and Dynamic
Island. The activity displays a countdown and a Stop button. A successful match
is saved locally using the same catalogue matching, duplicate handling, and
weekly hunt tracking as the app. Siri reports the outcome. Listening stops on
completion, cancellation, error, activity dismissal, or after 30 seconds. The
ended activity displays the result for up to 30 more seconds.

## Languages

ZiTiA supports English (`en`), French (`fr`), Spanish (`es`), Brazilian Portuguese
(`pt-BR`), German (`de`), and Italian (`it`). iOS selects a supported language from
the user's preferences. Users can change ZiTiA's language in the app's iOS Settings
page. English remains the development language and fallback.

The interface, accessibility labels, privacy explanation, permission prompts,
notifications, listening results, widget, and spoken preview announcements are
localized. Song/artist/station names and diary text are not translated.

The localized onboarding shows these example Siri phrases:

| Language | Collect | Play | Stop |
| --- | --- | --- | --- |
| English | Collect this song in ZiTiA | Play my last discovery in ZiTiA | Stop the preview in ZiTiA |
| French | Collecte ce morceau dans ZiTiA | Joue ma dernière découverte dans ZiTiA | Arrête l’extrait dans ZiTiA |
| Spanish | Recopila esta canción en ZiTiA | Reproduce mi último descubrimiento en ZiTiA | Detén el fragmento en ZiTiA |
| Brazilian Portuguese | Colete esta música no ZiTiA | Toque minha última descoberta no ZiTiA | Pare a prévia no ZiTiA |
| German | Sammle diesen Song in ZiTiA | Spiele meine letzte Entdeckung in ZiTiA | Stoppe die Hörprobe in ZiTiA |
| Italian | Raccogli questo brano in ZiTiA | Riproduci la mia ultima scoperta in ZiTiA | Interrompi l’anteprima in ZiTiA |

Siri's configured language should match the phrase being tested. The build
generates Siri phrase resources for each language; voice invocation still needs
verification on a physical device.

`Localization/Localizable.xcstrings` is shared by the app and widget extension.
`ZiTiA/AppShortcuts.xcstrings` contains phrase alternatives and preserves the
`${applicationName}` token. Each target has its own `InfoPlist.xcstrings` for
permission explanations or the widget display name. Add new user-facing strings
through localizable SwiftUI literals, `String(localized:)`, or
`LocalizedStringResource`; translate complete sentences with interpolation rather
than concatenating translated fragments.

After building, run these checks from the repository root (substitute the build
directory if different):

```sh
python3 scripts/verify-localizations.py --derived-data /private/tmp/zitia-control-build --app /private/tmp/zitia-control-build/Build/Products/Debug-iphonesimulator/ZiTiA.app
xcrun swift -module-cache-path /private/tmp/zitia-policy-module-cache Tests/LocalizationChecks.swift /private/tmp/zitia-control-build/Build/Products/Debug-iphonesimulator/ZiTiA.app
```

They validate six-language coverage, placeholders, inactive-feature static
strings, compiled app/widget resources, Siri phrase tokens, plurals, permission
text, runtime interpolation, and English fallback. App Store listing text and
marketing screenshots are managed separately in App Store Connect.

## Implementation

- `CollectionStore.swift` contains the existing models, matching, persistence,
  and hunt logic. A main-actor singleton keeps Siri and visible views in sync.
- `SongCollector.swift` owns the single recognition task, microphone permission,
  timeout, saving, artwork enrichment, and Live Activity lifecycle. Concurrent
  requests share an ongoing task. An app-button scan retains its existing
  foreground behavior and stops when the app enters the background.
- `CollectSongIntent` adopts `AudioRecordingIntent` and `LiveActivityIntent`.
  It executes in the app process without presenting its UI and awaits the scan
  before returning a Siri dialog. iOS 26+ uses background `supportedModes`;
  iOS 18–25 uses `openAppWhenRun = false`.
- `CollectionActivityExtension` supplies the Lock Screen and all Dynamic Island
  presentations. Shared attributes and the Stop intent compile into both targets.
  The Stop intent runs in the app process and awaits microphone/activity cleanup.
- The app embeds the widget extension, declares `NSSupportsLiveActivities`, and
  enables the `audio` background mode through `AppInfo.plist`. No push server,
  recording files, or shared app-group database is needed.

## Validation

An unsigned iOS build validates both targets, extension embedding, intent metadata,
spoken phrase training, and packaged Info.plist settings. It does **not** validate
Siri microphone handoff, live matches, or lock-screen permissions.

On a physical iPhone, check the following on iOS 18 and iOS 26 or later:

1. Grant microphone access using the Collect button. Background or terminate
   ZiTiA, play audible music nearby, and invoke the Siri phrase. Confirm ZiTiA's
   UI stays closed, the Live Activity appears before listening, Siri reports the
   match, and the song appears in Collection when ZiTiA is opened later.
2. Repeat from the lock screen, completing any system authentication prompt.
   Check the Lock Screen and compact, minimal, and expanded Dynamic Island views.
3. Press Stop, dismiss the activity, and cancel the shortcut while listening.
   Each must stop the microphone, save no song, and end the activity. Test a new
   invocation immediately after stopping to check that cleanup cannot cancel it.
4. Use silence, disable networking, and interrupt with a phone call. Confirm an
   error or timeout ends listening and the activity does not remain active.
5. Deny microphone access, then disable Live Activities separately. Siri must
   give setup guidance and start no recording. Test before granting permission
   for the first time as well.
6. Invoke repeatedly during a scan. Confirm only one microphone session and one
   Live Activity exist, and a song is saved only once.
7. Keep ZiTiA open on another tab during a Siri scan; confirm Collection updates
   without relaunching. Confirm duplicate matches retain the original discovery
   date and count only once toward the station hunt.
8. Use the Collect button, including its first-permission flow and Stop button.
   Background the app mid-scan and confirm this foreground scan stops. Verify
   catalogue matching, artwork, first-collection reminder, and Siri tip dismissal.
9. With an active Siri scan, terminate ZiTiA. Confirm recording stops; a later
   Siri scan should remove any stale activity before creating its own.
