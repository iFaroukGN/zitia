# ZiTiA clue game execution plan

**Outcome.** A player turns a discovery into a clue. A friend guesses the song and can immediately make a challenge in return. Ship the exchange on one phone first, then across phones. Neither player needs a ZiTiA account or an active iCloud login.

## 1. Build the one-phone round

Start in the existing discovery detail in `ZiTiA-build/ZiTiA/ContentView.swift`. Reuse the collection store, the catalogue track ID and the existing radio-station filter. Add a small challenge view and round model alongside the current views. Pass them the values they need so the existing private catalogue types can stay scoped to their file.

1. **Choose.** Show **Write a clue** on a collected track with at least one radio station. Select the station automatically when there is one. Offer a choice when there are several. Discoveries without a catalogue match or radio station stay available in the collection.
2. **Compose.** Show the author the song, artist and station. Accept a trimmed clue of 1–180 characters. Preview the exact recipient card. For example, Flash FM and “My title turns celebrity into a weapon.” Keep the draft editable until the author taps **Hand over phone**.
3. **Hand over.** Replace the author screen with a full-screen recipient view. Dismiss the keyboard and reset accessibility focus to the station and clue. Keep the song detail, artwork, author preview and answer out of the recipient navigation stack and accessibility tree.
4. **Guess.** Accept a typed title. Compare using case and diacritic folding and consistent punctuation and whitespace normalization. Require a nonempty normalized guess. A miss gives another try. A match or an explicit **Reveal answer** shows the title and artist. Preserve the distinction between a solve and a reveal.
5. **Return.** Offer **Write one back** and **Done**. On one phone, the friend chooses from that phone’s eligible discoveries. Across phones, they choose from their own device. If their collection is empty, offer the existing discovery flow and a way to finish the round.

Keep draft, guessing and reveal state local. Returning from the background should resume the same side of the card. Guessing or revealing must never call the recognition or collection-unlock path.

**Acceptance.** Put a phone in airplane mode. Have two people play the Flash FM example, try a wrong guess, solve it with “fame is a gun”, and exchange a second clue. Repeat using **Reveal answer**. Verify collection counts, VoiceOver output and the screen shown after a background/foreground cycle. Record whether the solver chooses to write back without prompting.

## 2. Ship picture sharing

Add **Share picture** to the author's preview. Render a PNG from the same station-and-clue view used for handoff. Include the prompt “Which song am I?” and a small ZiTiA credit. Use station styling and a neutral filename such as `zitia-clue.png`. Export only the image through the iOS share sheet. A friend can see it in their messaging app and reply with a guess in that conversation.

**Acceptance.** Send the PNG to a phone without ZiTiA, with the sender signed out of iCloud. Confirm receipt as an ordinary image with the entire longest supported clue readable. Inspect the filename, metadata and artwork for answer leaks. Cancelling the share sheet should return to the draft. This milestone can ship independently of online play.

## 3. Publish playable challenges through CloudKit

**Architecture decision.** Treat “no account” as including players who are signed out of iCloud. Native CloudKit clients can read the public database in that state, but publishing directly from the client requires an active iCloud account. Use a small HTTPS service to publish challenges using a CloudKit server-to-server key. Keep the private key in the service’s secret store. The same service can serve the picture for a link opened in a browser. [Apple’s CloudKit account requirements](https://developer.apple.com/documentation/cloudkit/ckdatabase) · [Apple’s server-to-server setup](https://developer.apple.com/library/archive/documentation/DataManagement/Conceptual/CloudKitWebServicesReference/SettingUpWebServices.html)

1. **Prove publication first.** Provision a development CloudKit container and a test HTTPS host. From a signed-out phone, publish a sample via the service and fetch it by ID on a second signed-out phone. Verify CloudKit permissions allow the service to create records while denying direct client writes. Do this before wiring the share sheet.
2. **Define the record.** Store one immutable `ClueChallenge` per published card with an opaque random record ID, schema version, catalogue track ID, station ID and clue. Keep guesses, solve state, collections and recipient details on-device. Validate the clue length and track/station pair against the bundled catalogue’s published counterpart at the service. Apply request size and publication rate limits to the anonymous endpoint.
3. **Publish only on request.** **Share playable link** posts the validated draft to the service. Reuse a random per-draft publication ID across retries so a lost response cannot create another card. Bind retries to the original contents and allocate a fresh ID after edits. Return an HTTPS URL of the form `/c/<opaque-id>` after CloudKit confirms the save. On failure, preserve the draft and offer **Retry** or **Share picture**.
4. **Route the link.** Configure Associated Domains for the signed ZiTiA target and publish the domain’s `apple-app-site-association` file for the challenge path. At the SwiftUI app entry in `ZiTiA-build/ZiTiA/MyApp.swift`, route cold and warm opens to the same recipient view as handoff. Validate the host and path, load the record via the service and resolve the answer from the local catalogue. Offer retry on network failure and explain a missing record or unsupported catalogue version. [Apple’s universal link guide](https://developer.apple.com/documentation/xcode/allowing-apps-and-websites-to-link-to-your-content)
5. **Serve the picture on the web.** On a browser request to the same URL, render a readable image from the stored clue and station. Use the card image and a generic title for message previews. Keep the answer out of the HTML, image metadata and URL. This gives a sender one link when they do not know who has ZiTiA. **Share picture** remains the explicit choice for sending an actual attachment.
6. **Close the exchange.** After a remote solve, **Write one back** starts a new clue on the recipient’s device. The recipient sends it to the original conversation using the system share sheet. The messaging app supplies the return address.

## 4. Release checks

| Scenario | Pass condition |
| --- | --- |
| Two iPhones with ZiTiA, both signed out of iCloud | A sends a link, B opens it from Messages, guesses and sends a new clue back. A can play it. Exercise both fresh launch and already-open app. |
| Friend without ZiTiA | A shared PNG arrives as a picture. A playable link opened in a browser displays the corresponding picture without a login or installation prompt. |
| Repeated opens and failed requests | Reopening a link works independently for each recipient. Double taps and timed-out uploads reuse the same published card. An invalid ID or offline fetch leaves navigation usable. |
| Answer concealment | Before reveal, check the recipient view, VoiceOver, message preview, filename and browser fallback. Only the author’s clue and station identify the song. |
| Production readiness | Deploy the CloudKit record type and roles to production, provision the production service key and associated domain, and repeat the two-phone exchange with a TestFlight build. |

**Done** means two people can complete a return round on one phone, repeat it across two installed apps with no sign-in, and send a standalone clue picture to a friend who has never installed ZiTiA.
