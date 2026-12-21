import SwiftUI

struct PrivacyPolicyView: View {
    var body: some View {
        List {
            Section {
                Link("ZiTiA privacy policy", destination: URL(string: "https://wonkrew.fr/privacy-policy-zitia")!)
            }
            Section("Your collection and diary") {
                Text("ZiTiA stores your collected songs, hunt progress, diary entries, and preferences on your device. This version has no developer-operated server, advertising, or analytics. Your device backup settings may include this app’s data.")
                Text("Spotlight can find your collected songs on this device by title, artist, or radio station. Diary entries stay in ZiTiA.")
            }
            Section("Song recognition") {
                Text("When you start listening, ZiTiA requests microphone permission and uses Apple’s ShazamKit service to recognize nearby music. ShazamKit creates an audio signature for matching. ZiTiA does not save microphone recordings.")
                Text("With microphone permission already granted, Siri can collect a song without opening ZiTiA. A Live Activity shows when ZiTiA is listening and lets you stop. Listening ends after a match, an error, or 30 seconds. You can disable Live Activities in Settings.")
            }
            Section("Apple Music and artwork") {
                Text("The radio dial uses Apple Music to play full songs for subscribers. System playback controls may show song details even for mystery tracks. Favorites and your wishlist stay on this device.")
                Text("With your permission, ZiTiA uses Apple Music to search for song information, artwork, and previews. These requests and media downloads connect to Apple and its content delivery services. Remote artwork can also be loaded from the artwork URL supplied by the music service.")
                Link("Apple privacy policy", destination: URL(string: "https://www.apple.com/legal/privacy/")!)
            }
            Section("Reminders") {
                Text("Weekly hunt reminders are scheduled locally on your device with your permission. You can manage microphone, media, and notification permissions in Settings.")
            }
            Section("Sharing and external links") {
                Text("ZiTiA calculates station awards and Wrapped on your device. Shared cards include the details shown in the preview and any screenshot you choose for Wrapped.")
                Text("Screenshots you choose in Photos are copied into your local diary. Sharing a memory card sends the displayed text and screenshot through the share sheet.")
                Text("When you share a mixtape cover, the image includes your selected songs, their artwork where available, and any diary line you choose to include. The image is sent to the app or person you choose through the share sheet. Apple Music and Spotify links open those services, which apply their own privacy policies.")
            }
            Section("Managing your data") {
                Text("To delete a memory, clear its text, remove its screenshot, and save.")
                Text("You can edit or clear a diary entry in the app. Deleting ZiTiA removes its local app data. Restoring a device backup may restore that data.")
            }
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }
}
