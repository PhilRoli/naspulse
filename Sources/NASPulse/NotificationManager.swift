import MenuBarKit
import UserNotifications

@MainActor
final class NotificationManager {
    private let scheduler: NotificationScheduler

    init(scheduler: NotificationScheduler) {
        self.scheduler = scheduler
    }

    func requestAuthorization() {
        Task { [scheduler] in _ = try? await scheduler.requestAuthorization(options: [.alert, .sound]) }
    }

    func notify(lost: [String], restored: [String]) {
        if !lost.isEmpty { post("NAS share unavailable", lost) }
        if !restored.isEmpty { post("NAS share available again", restored) }
    }

    /// One identifier, so a later message replaces the outdated one.
    private func post(_ title: String, _ shares: [String]) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = shares.joined(separator: ", ")
        content.sound = .default
        scheduler.add(UNNotificationRequest(identifier: "nas-status", content: content, trigger: nil),
                      withCompletionHandler: nil)
    }
}
