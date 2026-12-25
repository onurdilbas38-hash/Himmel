import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct RainLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RainAttributes.self) { context in
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.place).font(.caption).foregroundStyle(.secondary)
                        Text(title(context.state)).font(.headline)
                    }
                    Spacer(minLength: 8)
                    Countdown(state: context.state)
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .frame(maxWidth: 130, alignment: .trailing)
                }
                RainBars(rates: context.state.rates).frame(height: 30)
                Footer(state: context.state, stale: context.isStale)
            }
            .padding(16)
            .widgetURL(URL(string: "himmel://radar"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: symbol(context.state)).font(.title2).foregroundStyle(Palette.rain).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Countdown(state: context.state).font(.title2.weight(.semibold)).frame(maxWidth: 90, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title(context.state)).font(.headline).lineLimit(1)
                        RainBars(rates: context.state.rates).frame(height: 24)
                        Footer(state: context.state, stale: context.isStale)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: symbol(context.state)).foregroundStyle(Palette.rain)
            } compactTrailing: {
                Countdown(state: context.state).font(.caption.weight(.semibold)).frame(maxWidth: 48, alignment: .trailing)
            } minimal: {
                Image(systemName: symbol(context.state)).foregroundStyle(Palette.rain)
            }
            .widgetURL(URL(string: "himmel://radar"))
        }
    }

    /// Der Text darf nicht veralten, deshalb steht die Restzeit nur im mitlaufenden Zähler.
    private func title(_ state: RainAttributes.ContentState) -> String {
        guard state.target != nil else { return state.headline }
        return state.raining ? "Regen endet in" : "Regen beginnt in"
    }

    private func symbol(_ state: RainAttributes.ContentState) -> String { state.raining ? "cloud.rain.fill" : "umbrella.fill" }
}

/// Zählt ohne App-Aktualisierung weiter, weil iOS die Zeit selbst zeichnet.
struct Countdown: View {
    var state: RainAttributes.ContentState

    var body: some View {
        let now = Date()
        if let target = state.target, target > now {
            Text(timerInterval: now...target, countsDown: true).monospacedDigit().multilineTextAlignment(.trailing)
        } else {
            Image(systemName: state.raining ? "cloud.rain.fill" : "checkmark.circle.fill").foregroundStyle(Palette.green)
        }
    }
}

struct Footer: View {
    var state: RainAttributes.ContentState
    var stale: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(stale ? "Bitte aktualisieren" : "Radar von \(Clock.berlin.time(state.updated))")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(intent: RefreshRainIntent()) {
                Label("Aktualisieren", systemImage: "arrow.clockwise").font(.caption.weight(.semibold))
            }
            .tint(Palette.green)
        }
    }
}
