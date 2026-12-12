import ActivityKit
import Foundation
import Combine
import SundialCore

/// Reads the record the Mac mirrors to cloud storage, and posts changes back.
///
/// iOS cannot see which app is in front - there is no API for it, and Screen
/// Time data never leaves its own report extension. So this is a companion, not
/// a second tracker: it shows the Mac's record for today.
///
/// Writes never touch the mirrored files, which the Mac overwrites. They go
/// into an `inbox` folder the Mac drains, so neither side can clobber the other.
@MainActor
final class Library: ObservableObject {
    @Published private(set) var folder: URL?
    @Published private(set) var day: String = Format.day(Date())
    @Published private(set) var totals = Totals()
    @Published private(set) var rules = RuleSet()
    @Published private(set) var status: String?
    @Published private(set) var pendingCount = 0

    /// Today's classified work seconds as last read here, or nil when this
    /// load knows no total for today (see `TodayWork`). Nil is unknown,
    /// never zero.
    @Published private(set) var todayWorkSeconds: TimeInterval?
    /// The Live Activity's own last-pushed snapshot, shown in the app so the
    /// screen and the lock screen agree. Kept — not zeroed — while a reload
    /// has no total to push.
    @Published private(set) var liveActivityWorkSeconds: TimeInterval?
    @Published private(set) var liveActivityUpdatedAt: Date?
    @Published private(set) var liveActivityMessage: String?
    @Published private(set) var isLiveActivityActive = false

    private var liveActivity: Activity<WorkActivityAttributes>?

    private let bookmarkKey = "sundial.folder.bookmark"

    init() {
        restoreFolder()
        // Adopt an activity left running by a previous session so the screen
        // reflects it (and the first reload can update or roll it over).
        if let existing = Activity<WorkActivityAttributes>.activities.first {
            liveActivity = existing
            isLiveActivityActive = true
            liveActivityWorkSeconds = existing.content.state.workSecondsToday
            liveActivityUpdatedAt = existing.content.state.updatedAt
        }
    }

    // MARK: - Connecting

    private func restoreFolder() {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return }
        folder = url
    }

    func connect(to url: URL) async {
        guard url.startAccessingSecurityScopedResource() else {
            status = "Could not open that folder."
            return
        }
        if let data = try? url.bookmarkData(options: .minimalBookmark,
                                            includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
        folder = url
        await refresh()
    }

    func disconnect() {
        folder?.stopAccessingSecurityScopedResource()
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        folder = nil
        totals = Totals()
        // No total is known any more. An active activity keeps its last
        // snapshot (and its "as of" time stands) rather than being zeroed.
        todayWorkSeconds = nil
    }

    // MARK: - Busy state

    /// Jobs started from a button and not yet finished. Buttons show a
    /// spinner while their job is here, and a second press is ignored.
    @Published private(set) var busy = BusyTracker()

    func isBusy(_ key: String) -> Bool { busy.isBusy(key) }

    static let refreshKey = "refresh"

    /// Runs `work` under `key`, unless a job with that key is already running.
    private func run(_ key: String, _ work: () async -> Void) async {
        guard busy.begin(key) else { return }
        await work()
        busy.end(key)
    }

    // MARK: - Reading

    /// Everything one read of the folder produces. Built off the main thread:
    /// cloud files can take a while to come down, and the screen has to keep
    /// drawing its spinner meanwhile.
    private struct Loaded {
        var rules: RuleSet
        var daily: [DailySummary] = []
        var day: String
        var hasDetail = false
        var status: String?
        var segments: [Segment] = []
        var totals = Totals()
        var pendingCount: Int?
    }

    func refresh() async {
        await run(Self.refreshKey) { await reload() }
    }

    private func reload() async {
        guard let folder else { return }
        let current = rules
        let loaded = await Task.detached(priority: .userInitiated) {
            Library.load(from: folder, rules: current)
        }.value
        // Disconnected or pointed elsewhere while reading: drop the result.
        guard self.folder == folder else { return }
        rules = loaded.rules
        day = loaded.day
        status = loaded.status
        totals = loaded.totals
        if let n = loaded.pendingCount { pendingCount = n }
        let today = Format.day(Date())
        todayWorkSeconds = TodayWork.seconds(today: today, totalsDay: loaded.day,
                                             totals: loaded.totals,
                                             hasDetail: loaded.hasDetail,
                                             daily: loaded.daily)
        await syncLiveActivity(today: today)
    }

    // MARK: - Live Activity

    static let liveActivityKey = "liveActivity"

    /// Starts the lock-screen/Dynamic Island activity with today's total as
    /// last read. No server push is involved (`pushType: nil`): the phone
    /// cannot learn new totals while it is closed, so the activity only
    /// ever shows what a refresh here last read, with that time on it.
    func startLiveActivity() async {
        await run(Self.liveActivityKey) { await startLiveActivityNow() }
    }

    private func startLiveActivityNow() async {
        liveActivityMessage = nil
        guard liveActivity == nil else {
            liveActivityMessage = "A Live Activity is already running."
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            liveActivityMessage = "Live Activities are turned off for Sundial, or "
                + "unavailable on this device. Turn them on in Settings › Sundial "
                + "› Live Activities, then try again."
            return
        }
        // Read fresh first, so a total loaded yesterday is never started as
        // today's, and so the reason below can be honest about what is known.
        await reload()
        guard let seconds = todayWorkSeconds else {
            liveActivityMessage = "No work total for today yet. It appears once "
                + "the Mac's record for today is in the connected folder — "
                + "refresh, then try again."
            return
        }
        let now = Date()
        let state = WorkActivityAttributes.ContentState(
            workSecondsToday: seconds, updatedAt: now)
        do {
            liveActivity = try Activity.request(
                attributes: WorkActivityAttributes(day: Format.day(now)),
                content: ActivityContent(
                    state: state,
                    staleDate: WorkActivityAttributes.endOfToday(now)),
                pushType: nil)
            isLiveActivityActive = true
            liveActivityWorkSeconds = seconds
            liveActivityUpdatedAt = now
        } catch {
            liveActivityMessage = "Could not start the Live Activity. "
                + error.localizedDescription
        }
    }

    func endLiveActivity() async {
        await run(Self.liveActivityKey) { await endLiveActivityNow() }
    }

    private func endLiveActivityNow() async {
        guard let activity = liveActivity else {
            isLiveActivityActive = false
            return
        }
        await activity.end(dismissalPolicy: .immediate)
        clearLiveActivity()
    }

    private func clearLiveActivity() {
        liveActivity = nil
        isLiveActivityActive = false
        liveActivityWorkSeconds = nil
        liveActivityUpdatedAt = nil
        liveActivityMessage = nil
    }

    /// Runs after every reload. Ends an activity left over from another day,
    /// drops one the system already ended, and otherwise pushes the freshly
    /// read total. When this load knows no total for today the activity
    /// keeps its last snapshot untouched — unknown is not zero.
    private func syncLiveActivity(today: String) async {
        guard let activity = liveActivity else { return }
        switch activity.activityState {
        case .active, .stale:
            break
        case .ended, .dismissed:
            clearLiveActivity()
            return
        @unknown default:
            break
        }
        if TodayWork.shouldEnd(activityDay: activity.attributes.day, today: today) {
            await activity.end(dismissalPolicy: .immediate)
            clearLiveActivity()
            return
        }
        guard let seconds = todayWorkSeconds else { return }
        let state = WorkActivityAttributes.ContentState(
            workSecondsToday: seconds, updatedAt: Date())
        await activity.update(ActivityContent(
            state: state, staleDate: WorkActivityAttributes.endOfToday()))
        liveActivityWorkSeconds = seconds
        liveActivityUpdatedAt = state.updatedAt
    }

    private nonisolated static func load(from folder: URL, rules current: RuleSet) -> Loaded {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }

        var out = Loaded(rules: current, day: Format.day(Date()))
        let fm = FileManager.default
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let full = ISO8601DateFormatter()
            full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = full.date(from: text) { return d }
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            if let d = plain.date(from: text) { return d }
            throw DecodingError.dataCorruptedError(in: try decoder.singleValueContainer(),
                                                   debugDescription: "bad date")
        }

        if let d = try? Data(contentsOf: folder.appendingPathComponent("rules.json")),
           let r = try? dec.decode(RuleSet.self, from: d) {
            out.rules = r
        }
        if let text = try? String(contentsOf: folder.appendingPathComponent("daily.csv"),
                                  encoding: .utf8) {
            out.daily = text.split(separator: "\n").compactMap { DailySummary.parse(row: String($0)) }
                .sorted { $0.date < $1.date }
        }

        // The detailed record is optional on the Mac side, so its absence is a
        // state to explain rather than an error.
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        let obsName = names.first { $0 == "observations-\(out.day).jsonl" }
            ?? names.filter { $0.hasPrefix("observations-") }.sorted().last
        guard let obsName else {
            out.status = out.daily.isEmpty
                ? "No record found in that folder."
                : "Daily totals only. Turn on “Include the raw record” in the Mac app to review here."
            return out
        }
        out.hasDetail = true
        if let dayFromName = obsName.split(separator: "-").dropFirst().joined(separator: "-")
            .replacingOccurrences(of: ".jsonl", with: "") as String?, dayFromName.count == 10 {
            out.day = dayFromName
        }

        var observations: [ObservationSpan] = []
        if let text = try? String(contentsOf: folder.appendingPathComponent(obsName), encoding: .utf8) {
            observations = text.split(separator: "\n").compactMap {
                guard let d = $0.data(using: .utf8) else { return nil }
                return try? dec.decode(ObservationSpan.self, from: d)
            }
        }
        var presence = PresenceLog()
        if let d = try? Data(contentsOf: folder.appendingPathComponent("presence-\(out.day).json")),
           let p = try? dec.decode(PresenceLog.self, from: d) {
            presence = p
        }
        // Anything already sent from the phone counts too.
        let (extraObs, extraInput) = pendingSessions(in: folder, day: out.day)
        observations.append(contentsOf: extraObs)
        presence.input.append(contentsOf: extraInput)
        presence.normalise()

        out.segments = Classifier(rules: out.rules, settings: .default)
            .classify(observations: observations, presence: presence)
        out.totals = Totals.compute(out.segments)
        out.pendingCount = (try? fm.contentsOfDirectory(atPath: inbox(in: folder).path).count) ?? 0
        return out
    }

    // MARK: - Writing back

    private nonisolated static func inbox(in folder: URL) -> URL {
        let dir = folder.appendingPathComponent("inbox")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Sessions still waiting for the Mac to pick them up.
    private nonisolated static func pendingSessions(in folder: URL,
                                                    day: String) -> ([ObservationSpan], [Span]) {
        let dir = folder.appendingPathComponent("inbox")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
            return ([], [])
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .custom { d in
            let t = try d.singleValueContainer().decode(String.self)
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let v = f.date(from: t) { return v }
            let plain = ISO8601DateFormatter(); plain.formatOptions = [.withInternetDateTime]
            return plain.date(from: t) ?? Date()
        }
        var obs: [ObservationSpan] = []
        for n in names where n.hasPrefix("session-") {
            if let d = try? Data(contentsOf: dir.appendingPathComponent(n)),
               let s = try? dec.decode(ObservationSpan.self, from: d),
               Format.day(s.start) == day {
                obs.append(s)
            }
        }
        return (obs, obs.map { Span($0.start, $0.end) })
    }
}
