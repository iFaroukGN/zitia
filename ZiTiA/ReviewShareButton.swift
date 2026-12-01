import CoreTransferable
import StoreKit
import SwiftUI
#if os(iOS)
import UIKit
import UniformTypeIdentifiers
#endif

struct ReviewShareButton<Item: Transferable, Label: View>: View {
    let item: Item
    let title: LocalizedStringResource
    let filename: String
    let makePNG: @MainActor () throws -> Data
    @ViewBuilder let label: () -> Label

    #if os(iOS)
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase
    @State private var share: ShareRequest?
    @State private var pendingReview: UUID?

    var body: some View {
        Button {
            pendingReview = nil
            let provider = NSItemProvider()
            provider.suggestedName = filename
            provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
                Task { @MainActor in
                    do { completion(try makePNG(), nil) }
                    catch { completion(nil, error) }
                }
                return nil
            }
            let configuration = UIActivityItemsConfiguration(itemProviders: [provider])
            let previewTitle = String(localized: title)
            configuration.metadataProvider = { $0 == .title ? previewTitle : nil }
            share = ShareRequest(configuration: configuration)
        } label: {
            label()
        }
        .sheet(item: $share, onDismiss: {
            // Opening the share sheet qualifies, even if the user dismisses it.
            if scenePhase == .active { pendingReview = UUID() }
        }) { request in
            ActivitySheet(configuration: request.configuration) { share = nil }
        }
        .task(id: pendingReview) {
            guard let event = pendingReview else { return }
            await AppReview.requestWhenSettled(using: requestReview)
            if !Task.isCancelled, pendingReview == event { pendingReview = nil }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { pendingReview = nil }
        }
        .onDisappear { pendingReview = nil }
    }

    private struct ShareRequest: Identifiable {
        let id = UUID()
        let configuration: UIActivityItemsConfiguration
    }

    private struct ActivitySheet: UIViewControllerRepresentable {
        let configuration: UIActivityItemsConfiguration
        let dismiss: @MainActor () -> Void

        func makeUIViewController(context: Context) -> UIActivityViewController {
            let controller = UIActivityViewController(activityItemsConfiguration: configuration)
            controller.completionWithItemsHandler = { _, _, _, _ in
                Task { @MainActor in dismiss() }
            }
            return controller
        }

        func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    }
    #else
    var body: some View {
        ShareLink(item: item, preview: SharePreview(Text(title)), label: label)
    }
    #endif
}
