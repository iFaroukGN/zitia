import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct CollectionActivityBundle: WidgetBundle {
    var body: some Widget {
        CollectionActivityWidget()
        CollectSongControl()
    }
}

struct CollectSongControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "fr.wonkrew.zitia.collect-song") {
            ControlWidgetButton(action: CollectSongIntent()) {
                Label("Collect this song", systemImage: "mic.fill")
            }
        }
        .displayName("Collect this song")
        .description("Identify nearby music and save it to your ZiTiA collection.")
    }
}

struct CollectionActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CollectionActivityAttributes.self) { context in
            HStack(spacing: 16) {
                Image(systemName: context.state.isListening ? "waveform" : "music.note")
                    .font(.title).foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("ZiTiA").font(.caption.bold()).foregroundStyle(.secondary)
                    Text(context.isStale && context.state.isListening ? String(localized: "Listening timed out") : context.state.message)
                        .font(.headline).lineLimit(3)
                    if context.state.isListening && !context.isStale {
                        Text(timerInterval: context.attributes.deadline.addingTimeInterval(-30)...context.attributes.deadline, countsDown: true)
                            .font(.caption.monospacedDigit())
                    }
                }
                Spacer(minLength: 0)
                if context.state.isListening && !context.isStale {
                    Button(intent: StopCollectingIntent()) {
                        Image(systemName: "stop.fill")
                    }
                    .accessibilityLabel("Stop listening")
                    .buttonStyle(.bordered)
                }
            }
            .padding(16)
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("ZiTiA", systemImage: "waveform").foregroundStyle(.orange)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.isListening && !context.isStale {
                        Button("Stop", intent: StopCollectingIntent())
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.isStale && context.state.isListening ? String(localized: "Listening timed out") : context.state.message)
                        .font(.headline)
                }
            } compactLeading: {
                Image(systemName: "waveform").foregroundStyle(.orange)
            } compactTrailing: {
                Image(systemName: context.state.isListening && !context.isStale ? "mic.fill" : "music.note")
                    .accessibilityLabel(context.state.isListening && !context.isStale ? String(localized: "Listening") : String(localized: "Finished listening"))
            } minimal: {
                Image(systemName: "waveform").foregroundStyle(.orange)
            }
        }
    }
}
