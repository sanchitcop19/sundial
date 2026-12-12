import ActivityKit
import SwiftUI
import WidgetKit
import SundialCore

/// Matches `TimeCategory.work.color` in the app's Views.swift, so the
/// activity and the app speak in the same colours.
private let workColor = Color(red: 0.20, green: 0.65, blue: 0.42)

/// The workday the pill counts down from: worked today, and left of this.
private let targetSeconds: TimeInterval = 8 * 3600

private func leftText(_ worked: TimeInterval) -> String {
    Format.duration(max(0, targetSeconds - worked))
}

/// The lock-screen and Dynamic Island face of the activity.
///
/// Everything here is a still snapshot: today's classified work as the app
/// last read it, plus when that was. There is no live ticking and no
/// presence claim, because the phone knows neither — see
/// `WorkActivityAttributes`.
struct SundialWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkActivityAttributes.self) { context in
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("●").foregroundStyle(workColor)
                        Text("Sundial · Work today").font(.headline)
                    }
                    Text("\(leftText(context.state.workSecondsToday)) left today · "
                         + "as of \(Format.clock(context.state.updatedAt)) · "
                         + "updates when you open Sundial")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(Format.duration(context.state.workSecondsToday))
                    .font(.title3.weight(.semibold)).monospacedDigit()
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("●").foregroundStyle(workColor)
                            Text("Sundial").font(.headline)
                        }
                        Text(context.attributes.day)
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Format.duration(context.state.workSecondsToday))
                            .font(.headline).monospacedDigit()
                        Text("\(leftText(context.state.workSecondsToday)) left")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text("As of \(Format.clock(context.state.updatedAt)) · "
                         + "Updates when you open Sundial")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Text("●").foregroundStyle(workColor)
                    Text(Format.duration(context.state.workSecondsToday)).monospacedDigit()
                }
            } compactTrailing: {
                Text("\(leftText(context.state.workSecondsToday)) left")
            } minimal: {
                Text("●").foregroundStyle(workColor)
            }
        }
    }
}

@main
struct SundialWidgetBundle: WidgetBundle {
    var body: some Widget {
        SundialWidget()
    }
}
