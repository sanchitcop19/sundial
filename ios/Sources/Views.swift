import Combine
import SwiftUI
import UniformTypeIdentifiers
import SundialCore

extension TimeCategory {
    var color: Color {
        switch self {
        case .work:         return Color(red: 0.20, green: 0.65, blue: 0.42)
        case .personal:     return Color(red: 0.35, green: 0.52, blue: 0.85)
        case .away:         return Color.secondary.opacity(0.35)
        case .unclassified: return Color(red: 0.92, green: 0.58, blue: 0.16)
        }
    }
}

/// First run: point the app at the folder the Mac backs up to.
struct ConnectView: View {
    @EnvironmentObject var library: Library
    @State private var picking = false

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 44)).foregroundStyle(.tint)
            Text("Connect to your Mac").font(.title2.weight(.semibold))
            Text("Sundial on your Mac backs its record up to a cloud folder. "
                 + "Point this app at the same folder and you can see your day here.")
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal, 28)
            Text("Usually iCloud Drive › Sundial")
                .font(.footnote).foregroundStyle(.tertiary)
            Button { picking = true } label: {
                if library.isBusy(Library.refreshKey) { ProgressView() } else { Text("Choose folder…") }
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(library.isBusy(Library.refreshKey))
            if let s = library.status {
                Text(s).font(.footnote).foregroundStyle(.orange).padding(.horizontal, 28)
            }
            Spacer()
            Text("Your phone cannot see which app you are using — iOS has no such API. "
                 + "This shows the Mac's record and tracks phone work you start yourself.")
                .font(.caption2).foregroundStyle(.tertiary)
                .multilineTextAlignment(.center).padding(.horizontal, 24).padding(.bottom, 12)
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { Task { await library.connect(to: url) } }
        }
    }
}

struct TodayView: View {
    @EnvironmentObject var library: Library

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(TimeCategory.allCases, id: \.self) { c in
                        let v = library.totals.byState[c] ?? 0
                        if v > 0 || c == .work {
                            HStack {
                                Circle().fill(c.color).frame(width: 10, height: 10)
                                Text(c.label)
                                Spacer()
                                Text(Format.duration(v)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text(library.day) }

                Section("Live Activity") {
                    if library.isLiveActivityActive {
                        HStack {
                            Text("Work today")
                            Spacer()
                            Text(Format.duration(library.liveActivityWorkSeconds ?? 0))
                                .monospacedDigit().foregroundStyle(TimeCategory.work.color)
                        }
                        HStack {
                            Text("Left today")
                            Spacer()
                            Text(Format.duration(max(0, 8 * 3600 - (library.liveActivityWorkSeconds ?? 0))))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                        if let at = library.liveActivityUpdatedAt {
                            Text("As of \(Format.clock(at))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        BusyButton("End Live Activity", role: .destructive,
                                   isBusy: library.isBusy(Library.liveActivityKey)) {
                            await library.endLiveActivity()
                        }
                    } else {
                        BusyButton("Start Live Activity",
                                   isBusy: library.isBusy(Library.liveActivityKey)) {
                            await library.startLiveActivity()
                        }
                    }
                    if let m = library.liveActivityMessage {
                        Text(m).font(.footnote).foregroundStyle(.orange)
                    }
                    Text("Updates when you open Sundial. This is the Mac's record "
                         + "as last read here — it does not tick live, and iOS cannot "
                         + "tell whether you are at the Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if let s = library.status {
                    Section { Text(s).font(.footnote).foregroundStyle(.secondary) }
                }

                if let f = library.folder {
                    Section("Connection") {
                        LabeledContent("Folder", value: f.lastPathComponent)
                        Button("Disconnect", role: .destructive) { library.disconnect() }
                    }
                }
            }
            .navigationTitle("Today")
            .refreshable { await library.refresh() }
            .toolbar {
                BusyButton(isBusy: library.isBusy(Library.refreshKey)) {
                    await library.refresh()
                } label: { Image(systemName: "arrow.clockwise") }
            }
        }
    }
}
