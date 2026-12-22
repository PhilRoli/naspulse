import AppKit
import MenuBarKit

@MainActor
final class PreferencesWindowController: NSObject, NSTextFieldDelegate {
    var onChange: ((AppConfig) -> Void)?
    var config: AppConfig

    let hostField = NSTextField()
    let userField = NSTextField()
    let addField = NSTextField()
    let errorLabel = NSTextField(labelWithString: "")
    private let loginItem: LoginItemController
    private lazy var window: NSWindow = {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 300),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "NASPulse Preferences"
        window.isReleasedWhenClosed = false
        return window
    }()

    init(config: AppConfig, loginItem: LoginItemController? = nil) {
        self.config = config
        self.loginItem = loginItem ?? LoginItemController()
        super.init()
        addField.widthAnchor.constraint(equalToConstant: 220).isActive = true
        for field in [hostField, userField] {
            field.delegate = self
            field.widthAnchor.constraint(equalToConstant: 220).isActive = true
        }
        errorLabel.font = .systemFont(ofSize: 11)
        errorLabel.textColor = .systemRed
    }

    func show() {
        errorLabel.stringValue = ""
        rebuild()
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Layout

    private func rebuild() {
        window.contentView?.subviews.forEach { $0.removeFromSuperview() }
        hostField.placeholderString = "nas.local or IP address"
        hostField.stringValue = config.host
        userField.stringValue = config.user
        let shares = NSStackView(views: config.shares.map(shareRow))
        shares.orientation = .vertical
        shares.alignment = .leading
        shares.spacing = 4
        let stack = NSStackView(views: [
            PreferencesLayout.sectionLabel("NAS"),
            row("Address", hostField), row("User", userField),
            PreferencesLayout.separator(width: 340),
            PreferencesLayout.sectionLabel("Shares"), shares, addRow(), errorLabel,
            PreferencesLayout.separator(width: 340),
            checkbox("Mount automatically", on: config.autoMount, action: #selector(toggleAutoMount(_:))),
            checkbox("Notify when a share is lost or restored", on: config.notificationsEnabled,
                     action: #selector(toggleNotifications(_:))),
            checkbox("Launch at login", on: loginItem.isEnabled, action: #selector(toggleLogin(_:))),
            PreferencesLayout.versionLabel()
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        PreferencesLayout.pinAndFit(stack, in: window)
    }

    private func row(_ title: String, _ field: NSTextField) -> NSView {
        let label = PreferencesLayout.label(title)
        label.widthAnchor.constraint(equalToConstant: 70).isActive = true
        return NSStackView(views: [label, field])
    }

    private func shareRow(_ share: String) -> NSView {
        let remove = NSButton(image: NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Remove")!,
                              target: self, action: #selector(removeShare(_:)))
        remove.isBordered = false
        remove.identifier = NSUserInterfaceItemIdentifier(share)
        return NSStackView(views: [PreferencesLayout.label(share), remove])
    }

    private func addRow() -> NSView {
        addField.placeholderString = "Share name"
        addField.target = self
        addField.action = #selector(addShare)
        return NSStackView(views: [addField, NSButton(title: "Add", target: self, action: #selector(addShare))])
    }

    private func checkbox(_ title: String, on: Bool, action: Selector) -> NSButton {
        let box = NSButton(checkboxWithTitle: title, target: self, action: action)
        box.state = on ? .on : .off
        return box
    }

    // MARK: Actions

    private func commit() {
        errorLabel.stringValue = ""
        onChange?(config)
    }

    @objc func addShare() {
        // Leaving the field empty is no mistake: its action also fires when it loses focus.
        guard !addField.stringValue.isEmpty else { return }
        guard let share = AppConfig.parseShare(addField.stringValue) else {
            errorLabel.stringValue = "This share name can't be used"
            return
        }
        guard !config.contains(share: share) else {
            errorLabel.stringValue = "Already in the list"
            return
        }
        config.shares.append(share)
        addField.stringValue = ""
        commit()
        rebuild()
    }

    @objc private func removeShare(_ sender: NSButton) {
        config.shares.removeAll { $0 == sender.identifier?.rawValue }
        commit()
        rebuild()
    }

    @objc private func toggleAutoMount(_ sender: NSButton) {
        config.autoMount = sender.state == .on
        commit()
    }

    @objc private func toggleNotifications(_ sender: NSButton) {
        config.notificationsEnabled = sender.state == .on
        commit()
    }

    @objc private func toggleLogin(_ sender: NSButton) {
        _ = loginItem.setEnabled(sender.state == .on)
        sender.state = loginItem.isEnabled ? .on : .off
        errorLabel.stringValue = loginItem.requiresApproval
            ? "Allow NASPulse in System Settings → General → Login Items" : ""
    }

    func controlTextDidEndEditing(_ notification: Notification) { commitServer() }

    func commitServer() {
        guard let host = AppConfig.parseHost(hostField.stringValue) else {
            errorLabel.stringValue = "Enter a host name or IP address"
            return
        }
        guard let user = AppConfig.parseUser(userField.stringValue) else {
            errorLabel.stringValue = "Enter a user name"
            return
        }
        guard host != config.host || user != config.user else { return }
        config.host = host
        config.user = user
        commit()
    }
}
