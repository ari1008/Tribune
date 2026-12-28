// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import BackgroundTasks
import Combine
import UIKit
import UserNotifications

/// Keeps the alerts current: when the app comes forward, when follows or the guide change,
/// and a few times a day in the background, when iOS allows it.
@MainActor
final class IOSAlertCenter: ObservableObject {
    static let shared = IOSAlertCenter()
    static let sportKey = "alertsSport", releasesKey = "alertsReleases"
    private static let taskIdentifier = "com.gstudios.rivulet.alerts.refresh"
    private static let sportPrefix = "alert.sport.", releasePrefix = "alert.release.", newsPrefix = "alert.news.", recordingPrefix = "alert.recording."
    private static let toldOverlapsKey = "alertsToldOverlaps"
    private nonisolated static let readyPrefix = "alert.ready."

    @Published private(set) var isAllowed = true
    @Published private(set) var sportAlerts: [PlannedAlert] = []
    /// The arrival the person tapped, until the app opens it.
    @Published var openedArrival: SeerrTitle.ID?

    private let center = UNUserNotificationCenter.current()
    private var cancellables = Set<AnyCancellable>()
    private var refreshing: Task<Void, Never>?
    private let taps = IOSAlertTaps()

    private var wantsSport: Bool { UserDefaults.standard.object(forKey: Self.sportKey) as? Bool ?? true }
    private var wantsReleases: Bool { UserDefaults.standard.object(forKey: Self.releasesKey) as? Bool ?? true }

    /// Call while the app launches: iOS takes background task registrations only then.
    func start() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: .main) { task in
            MainActor.assumeIsolated { IOSAlertCenter.shared.runInBackground(task) }
        }
        // Before the launch ends, or iOS drops the tap that opened the app.
        center.delegate = taps
        // Someone else is here: what the last person asked for is not theirs to read.
        ViewerStore.shared.$activeID.dropFirst().removeDuplicates()
            .sink { [weak self] _ in
                self?.openedArrival = nil
                Task { await self?.takeBackArrivals() }
            }
            .store(in: &cancellables)
        let notifications = NotificationCenter.default
        notifications.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.scheduleBackgroundRun() }
            .store(in: &cancellables)
        Publishers.Merge4(
            notifications.publisher(for: UIApplication.didBecomeActiveNotification).map { _ in () },
            SportFollowStore.shared.objectWillChange.map { _ in () },
            ViewerStore.shared.$activeID.dropFirst().map { _ in () },
            LiveTVDataStore.shared.$isLoadingEPG.removeDuplicates().filter { !$0 }.map { _ in () })
            .debounce(for: .seconds(3), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.refresh() }
            .store(in: &cancellables)
    }

    /// Asks for permission, once the viewer follows something: at launch the question would mean nothing.
    func allow() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        await readPermission()
    }

    func readPermission() async {
        isAllowed = await center.notificationSettings().authorizationStatus != .denied
    }

    func refresh() {
        refreshing?.cancel()
        refreshing = Task {
            await updateArrivals()
            if !Task.isCancelled { await update() }
        }
    }

    private func update() async {
        let follows = SportFollowStore.shared
        if !follows.teams.isEmpty || !follows.competitions.isEmpty { await allow() }
        await updateRecordings()
        guard !Task.isCancelled else { return }
        await updateSport()
        guard !Task.isCancelled else { return }
        await updateReleases()
    }

    // MARK: Recorded teams

    /// Sets the new matches to record, here so that a background run does it too, and tells of a choice to make.
    private func updateRecordings() async {
        guard !LiveTVDataStore.shared.epg.isEmpty else { return }
        let recordings = TeamRecordings.shared
        await recordings.refresh()
        for event in recordings.overlapping where toldOverlaps.insert(event.id).inserted {
            await add(PlannedAlert(id: event.id, date: Date(), title: String(localized: "Two Matches at the Same Time"),
                                   body: "\(event.name). \(recordings.states[event.id]?.text ?? "")"), prefix: Self.recordingPrefix)
        }
    }

    /// Kept, so that opening the app again doesn't tell it twice.
    private var toldOverlaps: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.toldOverlapsKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue.suffix(50)), forKey: Self.toldOverlapsKey) }
    }

    // MARK: Arrivals

    /// Tells what the person asked for that can now be watched.
    private func updateArrivals() async {
        let ready = ReadyRequests.shared
        let arrivals = await ready.check()
        // Asked once something is on its way: that is when the question means something.
        if ready.isWaiting || !arrivals.isEmpty { await allow() }
        guard !arrivals.isEmpty, !Task.isCancelled else { return }
        // Before they are planned: a second look must not tell them again.
        ready.markTold(arrivals)
        let messages = ReadyRequests.messages(for: arrivals)
        for (index, message) in messages.enumerated() {
            await add(message, prefix: Self.readyPrefix, info: IOSAlertTaps.info(messages.count == arrivals.count ? arrivals[index].title.id : nil))
        }
    }

    private func takeBackArrivals() async {
        let shown = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(Self.readyPrefix) }
        center.removeDeliveredNotifications(withIdentifiers: shown)
        await replace(Self.readyPrefix, with: [])
    }

    nonisolated static func isArrival(_ identifier: String) -> Bool { identifier.hasPrefix(readyPrefix) }

    // MARK: Sport

    private func updateSport() async {
        guard wantsSport else {
            sportAlerts = []
            return await replace(Self.sportPrefix, with: [])
        }
        // Without the guide no channel is known: keep the alerts already planned.
        guard !LiveTVDataStore.shared.epg.isEmpty else { return }
        let alerts = await SportAlertPlanner().alerts(follows: .shared)
        guard !Task.isCancelled else { return }
        sportAlerts = alerts.sorted { $0.date < $1.date }
        await replace(Self.sportPrefix, with: alerts)
    }

    // MARK: Releases

    private func updateReleases() async {
        guard wantsReleases else { return await replace(Self.releasePrefix, with: []) }
        let watch = ReleaseWatch.shared
        if watch.isDue() {
            let liked = await FavoritesFeed.load(from: MediaProviderRegistry.shared.enabledProviders())
            guard !Task.isCancelled else { return }
            let titles = liked.compactMap(LikedTitle.init)
            if !titles.isEmpty {
                await allow()
                for alert in await watch.check(titles) { await add(alert, prefix: Self.newsPrefix) }
            }
        }
        guard !Task.isCancelled else { return }
        await replace(Self.releasePrefix, with: Array(watch.releaseDayAlerts().prefix(10)))
    }

    // MARK: Notifications

    private func replace(_ prefix: String, with alerts: [PlannedAlert]) async {
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        for alert in alerts { await add(alert, prefix: prefix) }
    }

    private func add(_ alert: PlannedAlert, prefix: String, info: [String: String] = [:]) async {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        content.userInfo = info
        let wait = max(alert.date.timeIntervalSinceNow, 1)
        try? await center.add(UNNotificationRequest(identifier: prefix + alert.id, content: content,
                                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
    }

    // MARK: Background

    private func scheduleBackgroundRun() {
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        // No sooner than this; iOS picks the moment, and may skip it.
        request.earliestBeginDate = Date(timeIntervalSinceNow: ReadyRequests.shared.isWaiting ? 1800 : 4 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    private func runInBackground(_ task: BGTask) {
        scheduleBackgroundRun()
        let work = Task {
            // First: it is one small question, and iOS gives a run in the background little time.
            await updateArrivals()
            guard !Task.isCancelled else { return task.setTaskCompleted(success: false) }
            await LiveTVDataStore.shared.refreshIfStale()
            await update()
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { work.cancel() }
    }
}

/// Hears a tap on a notification, and shows an arrival while the app is open.
private final class IOSAlertTaps: NSObject, UNUserNotificationCenterDelegate {
    static func info(_ title: SeerrTitle.ID?) -> [String: String] {
        title.map { ["type": $0.type.rawValue, "tmdb": "\($0.tmdbID)"] } ?? [:]
    }

    private nonisolated static func title(_ info: [AnyHashable: Any]) -> SeerrTitle.ID? {
        guard let type = (info["type"] as? String).flatMap(SeerrMediaType.init), let id = (info["tmdb"] as? String).flatMap(Int.init) else { return nil }
        return .init(type: type, tmdbID: id)
    }

    // The forms with a completion, answered on the main thread: the async ones answer elsewhere, and UIKit then stops the app.

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion(IOSAlertCenter.isArrival(notification.request.identifier) ? [.banner, .list, .sound] : [])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completion: @escaping () -> Void) {
        let title = Self.title(response.notification.request.content.userInfo)
        nonisolated(unsafe) let completion = completion
        DispatchQueue.main.async {
            if let title { IOSAlertCenter.shared.openedArrival = title }
            completion()
        }
    }
}
