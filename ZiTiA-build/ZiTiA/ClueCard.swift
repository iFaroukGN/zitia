import SwiftUI
import CoreTransferable
import ImageIO
import UniformTypeIdentifiers

struct ClueCard: View, Transferable {
    let station: String
    let clue: String

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label(station, systemImage: "radio")
                .font(.headline)
                .foregroundStyle(Color(red: 1, green: 0.74, blue: 0.40))
            Text(verbatim: clue)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.19, green: 0.12, blue: 0.09), in: RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }

    nonisolated static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { card in
            try await card.pngData()
        }
        .suggestedFileName("clue-card.png")
    }

    @MainActor func pngData() throws -> Data {
        let content = self
            .frame(width: 400)
            .padding(12)
            .background(.white)
            .environment(\.dynamicTypeSize, .large)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        renderer.isOpaque = true
        let data = NSMutableData()
        guard let image = renderer.cgImage,
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
