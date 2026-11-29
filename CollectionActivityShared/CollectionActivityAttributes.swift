import ActivityKit
import Foundation

nonisolated struct CollectionActivityAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {
        var isListening: Bool
        var message: String
    }
    var deadline: Date
}
