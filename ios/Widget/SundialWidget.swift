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

/// Worked, at its shortest: "3h12m", not "3h 12m".
private func workedText(_ worked: TimeInterval) -> String {
    Format.duration(worked).replacingOccurrences(of: " ", with: "")
}

/// The day filling up: worked today as a share of the target.
private func bar(_ worked: TimeInterval) -> some View {
    GeometryReader { g in
        ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.18))
            Capsule().fill(workColor)
                .frame(width: g.size.width * min(1, max(0, worked / targetSeconds)))
        }
    }
    .frame(height: 6)
}

/// The lock-screen and Dynamic Island face of the activity.
///
/// Everything here is a still snapshot: today's classified work as the app
/// last read it, against the day's target. There is no live ticking and no
/// presence claim, because the phone knows neither — see
/// `WorkActivityAttributes`.
struct SundialWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("●").foregroundStyle(workColor)
                    Text("Sundial").font(.headline)
                    Spacer()
                    Text("\(leftText(context.state.workSecondsToday)) left")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(workColor)
                }
                bar(context.state.workSecondsToday)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(workedText(context.state.workSecondsToday))
                        .font(.title3.weight(.semibold)).monospacedDigit()
                    Text("worked today").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Text("●").foregroundStyle(workColor)
                        Text("Sundial").font(.headline)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(leftText(context.state.workSecondsToday)) left")
                        .font(.headline).foregroundStyle(workColor)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        bar(context.state.workSecondsToday)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(workedText(context.state.workSecondsToday))
                                .font(.headline).monospacedDigit()
                            Text("worked today")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Text("●").foregroundStyle(workColor)
                    Text(workedText(context.state.workSecondsToday)).monospacedDigit()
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
