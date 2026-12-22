import AppKit
import MenuBarKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = AppConfigStore()
    private let statusBar = StatusBarController()
    private let presenter = BannerNotificationPresenter()
    private lazy var notifications = NotificationManager(scheduler: UNUserNotificationCenter.current())
    private var coordinator: MountCoordinator?
    private var prefs: PreferencesWindowController?
    private var wakeObserver: NSObjectProtocol?
    private var networkObserver: NetworkChangeObserver?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(appName: "NASPulse")
        UNUserNotificationCenter.current().delegate = presenter
        var config = store.load()
        config.normalize()
        let coordinator = MountCoordinator(config: config)
        self.coordinator = coordinator
        connect(coordinator)
        wakeObserver = observeWake { [unowned coordinator] in coordinator.environmentChanged() }
        networkObserver = NetworkChangeObserver { [weak coordinator] in coordinator?.environmentChanged() }
        coordinator.refresh()
        coordinator.start()
        if !config.isConfigured { showPreferences() }
    }

    private func connect(_ coordinator: MountCoordinator) {
        coordinator.onUpdate = { [unowned self] state in statusBar.render(state) }
        coordinator.onEvent = { [unowned self, unowned coordinator] lost, restored in
            if coordinator.config.notificationsEnabled { notifications.notify(lost: lost, restored: restored) }
        }
        statusBar.isAutoMountOn = { [unowned coordinator] in coordinator.config.autoMount }
        statusBar.onMountAll = { [unowned coordinator] in coordinator.mountAll() }
        statusBar.onUnmountAll = { [unowned coordinator] in coordinator.unmountAll() }
        statusBar.onAction = { [unowned self] action, share in perform(action, share) }
        statusBar.onToggleAutoMount = { [unowned self, unowned coordinator] in
            var config = coordinator.config
            config.autoMount.toggle()
            apply(config)
        }
        statusBar.onPreferences = { [unowned self] in showPreferences() }
    }

    private func perform(_ action: ShareAction, _ share: ShareState) {
        switch action {
        case .open:
            guard let path = share.mountPoint else { return }
            NSWorkspace.shared.open(URL(fileURLWithPath: path), configuration: .init(), completionHandler: nil)
        case .mount: coordinator?.mount(share.name)
        case .unmount: coordinator?.unmount(share.name)
        case .forceUnmount:
            if confirmForce(share.name) { coordinator?.unmount(share.name, force: true) }
        }
    }

    private func confirmForce(_ name: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Force unmount “\(name)”?"
        alert.informativeText = "Unsaved changes in files that are still open on this share will be lost."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Force Unmount").hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func apply(_ config: AppConfig) {
        if config.notificationsEnabled, coordinator?.config.notificationsEnabled == false {
            notifications.requestAuthorization()
        }
        store.save(config)
        coordinator?.config = config
        prefs?.config = config
    }

    private func showPreferences() {
        guard let coordinator else { return }
        let prefs = self.prefs ?? PreferencesWindowController(config: coordinator.config)
        prefs.config = coordinator.config
        prefs.onChange = { [unowned self] config in apply(config) }
        self.prefs = prefs
        prefs.show()
    }
}
