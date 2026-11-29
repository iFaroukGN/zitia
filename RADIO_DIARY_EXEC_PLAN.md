# ZiTiA radio diary and collection sharing

A player hears a familiar track halfway through a getaway and writes “I missed the bridge and had to finish the escape in a boat.” The following week, ZiTiA shows them that line. A friend can enjoy the same story on a shared tracklist. The player decides which memories travel with the music.

## 1. Save a moment after recognition

Keep recognition as fast as it is today. Once a song is saved, show **Add a memory** on the result. Tapping opens a single field beginning **I heard this when…**. Keep the keyboard closed until the player asks to write. Allow a short sentence, trim whitespace, and offer Save and Cancel. Also put the action on discovery detail for players who want to finish the mission first.

The collection currently keeps one `FoundSong` per discovery key and preserves its original `foundAt` on repeat recognition. Add a separate local diary store. Each entry needs its own ID, discovery key, optional catalogue track ID, text, and creation date. Link entries across catalogue reconciliation using the discovery key and resolved catalogue ID. For older saves containing only a collected track ID, allow writing directly against that ID. Date the memory from the moment the player writes it. A second hearing can add another entry to the same song.

Show entries newest first on discovery detail, with edit and delete. Persist the entry before confirming Save, prevent duplicate submissions, and retain the draft if saving fails. Editing keeps the original date.

**Release check.** Recognize the same song on two drives, write two lines and relaunch. Both lines should appear under one track with its original discovery date. Repeat with an unmatched discovery and an older collection. Skipping or cancelling the prompt should complete recognition normally.

## 2. Bring a memory back a week later

On opening the collection, show one **From your radio diary** card when an entry is at least seven calendar days old. Show the sentence, track, artist and date alongside the existing preview control when audio is available. Tapping the card opens the full song diary. Someone returning on day ten should still see their memory.

Choose the oldest eligible entry the player has yet to see. Keep the selection stable for the day, record that it appeared, and offer another eligible entry on a later day. Reflect edits immediately and remove deleted entries from consideration. Start with in-app resurfacing so the experience works offline and players can discover it without granting notification permission.

**Release check.** Advance a test clock across days six, seven and ten. Verify the first eligible appearance, a missed week, two eligible entries, relaunch on the same day, and deletion of the current card.

## 3. Share a personal catalog

Use **Share collection** in the collection view. Offer the whole collection, one station, or a handpicked set of songs. Preview the exact export, with title and artist for every included track. A shared station list can show progress such as “8 of 15 discovered.” Include unmatched songs in the whole collection and manual selection. Only show station progress where membership is known.

Use a text tracklist through the iOS share sheet for the first release. It handles both a single song and a long catalog, and a friend can read it without ZiTiA. Diary text starts private. In the preview, the sender can select individual memories to include. Generate the export from the visible selection so an omitted note stays private. Label it as a snapshot with its creation date.

**Release check.** Send a station list and a full collection to a phone without ZiTiA. Compare the received text to the preview, including a deliberately excluded memory, accented titles, and the last track in a long list. An empty collection should invite the first discovery.

## 4. Make remembering playable

| Idea | How it plays | When to build |
| --- | --- | --- |
| **Guess the track** | On the weekly card, offer a mode that shows the player's sentence first. Let them guess the title or reveal it, then show the track and preview. Hide identifying artwork and audio until reveal. | First experiment. It turns the player's own words into a game with one entry. |
| **Radio passport** | Earn a station stamp for a first recognized song on that station. Tap the stamp to see discoveries and progress toward completing its tracklist. For multi-station songs, ask which station the player heard before awarding the stamp. | Next, if players revisit station collections. |
| **Three-song mixtape** | Invite the player to curate three saved songs for a theme such as “The getaway went wrong.” Completing the tracklist unlocks a themed cover to keep or share. Each note is optional. | After catalog sharing works and players are curating selections. |

Start with **Guess the track** as an explicit choice beside **Read memory**. Show the sentence alone before the player picks a mode so the answer stays hidden. Reuse the existing clue game's title comparison and reveal behavior where practical. Use the original diary text locally. A guess or reveal leaves discovery counts intact. Let players skip a week or keep every entry private and still enjoy the full game.

## Pilot and release decision

Ship diary capture and weekly return together to a small group. Ask players to use ZiTiA during two actual play sessions, then reopen their collection the following week. Check whether they write about a second hearing and whether reading a line brings back a detail of the drive. Next, have a friend receive a list and ask the sender to identify exactly which notes the friend could see.

For the game experiment, watch whether players choose to guess and whether they come back to try another memory. Count saves, eligible returns, guesses and reveals if measuring usage. Keep diary text out of analytics. Prioritize the passport if players ask what to discover next, or the mixtape if they spend time arranging tracks to send a friend.
