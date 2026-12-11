import SwiftUI
import SundialCore

struct RootView: View {
    @EnvironmentObject var library: Library
    // Qualified: SundialCore has its own `Environment` type.
    @SwiftUI.Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if library.folder == nil { ConnectView() } else { MainTabs() }
        }
        .task { await library.refresh() }
        // Coming back to the foreground is when the record is re-read, when
        // a Live Activity gets its honest update, and when one left over
        // from yesterday is ended instead of carried over.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await library.refresh() } }
        }
    }
}

struct MainTabs: View {
    @EnvironmentObject var library: Library

    var body: some View {
        TabView {
            TodayView()
                .tabItem { Label("Today", systemImage: "chart.bar.fill") }
            MobileReviewView()
                .tabItem { Label("Review", systemImage: "questionmark.circle") }
                .badge(library.reviewItems.count)
            SessionView()
                .tabItem { Label("Session", systemImage: "record.circle") }
        }
    }
}
