import SwiftUI
import SundialCore

struct RootView: View {
    @EnvironmentObject var library: Library
    // Qualified: SundialCore has its own `Environment` type.
    @SwiftUI.Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if library.folder == nil { ConnectView() } else { TodayView() }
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
