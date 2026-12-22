import AppKit
import MenuBarKit

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    var onAction: ((ShareAction, ShareState) -> Void)?
    var onMountAll: (() -> Void)?
    var onUnmountAll: (() -> Void)?
    var onToggleAutoMount: (() -> Void)?
    var onPreferences: (() -> Void)?
    var isAutoMountOn: () -> Bool = { true }

    let menu = NSMenu()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var state = NASState()
    private var isOpen = false

    override init() {
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        renderIcon()
    }

    func render(_ state: NASState) {
        guard state != self.state else { return }
        self.state = state
        renderIcon()
        if isOpen { rebuild() }
    }

    /// Never use `contentTintColor`: on current macOS it renders the whole status item black.
    private func renderIcon() {
        guard let button = statusItem.button else { return }
        let icon = StatusIcon(state)
        let symbol = switch icon {
        case .checking, .allMounted: "externaldrive.fill"
        case .notMounted: "externaldrive.badge.xmark"
        case .unreachable: "circle.fill"
        }
        var image = NSImage(systemSymbolName: symbol, accessibilityDescription: icon.label)
        if icon == .unreachable {
            image = image?.withSymbolConfiguration(.init(paletteColors: [.systemRed]))
        }
        image?.isTemplate = icon != .unreachable
        button.image = image
        button.toolTip = icon.label
        button.appearsDisabled = icon == .checking
    }

    // MARK: NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) { rebuild() }

    func menuWillOpen(_ menu: NSMenu) { isOpen = true }

    func menuDidClose(_ menu: NSMenu) { isOpen = false }

    // MARK: Building

    func rebuild() {
        menu.removeAllItems()
        menu.addItem(.info(Self.text(MenuModel.header(state), weight: .semibold)))
        for share in state.shares {
            menu.addItem(.separator())
            menu.addItem(.info(title(share)))
            for action in MenuModel.actions(share, state.reachability) {
                let item = NSMenuItem.item(action.title, action: #selector(shareAction(_:)), target: self)
                item.indentationLevel = 1
                item.representedObject = ShareCommand(action: action, share: share)
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        let mountAll = NSMenuItem.item("Mount All", action: #selector(mountAll), key: "m", target: self)
        mountAll.isEnabled = MenuModel.canMountAll(state)
        menu.addItem(mountAll)
        let unmountAll = NSMenuItem.item("Unmount All", action: #selector(unmountAll), key: "u", target: self)
        unmountAll.isEnabled = MenuModel.canUnmountAll(state)
        menu.addItem(unmountAll)
        let auto = NSMenuItem.item("Mount Automatically", action: #selector(toggleAutoMount), target: self)
        auto.state = isAutoMountOn() ? .on : .off
        menu.addItem(auto)
        menu.addItem(.separator())
        menu.addItem(.item("Preferences…", action: #selector(preferences), key: ",", target: self))
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func title(_ share: ShareState) -> NSAttributedString {
        let title = NSMutableAttributedString(attributedString: Self.text(share.name))
        title.append(Self.text("  " + MenuModel.detail(share, state.reachability), secondary: true))
        return title
    }

    private static func text(_ text: String, weight: NSFont.Weight = .regular, secondary: Bool = false)
        -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: weight),
            .foregroundColor: secondary ? NSColor.secondaryLabelColor : NSColor.labelColor
        ])
    }

    // MARK: Actions

    private final class ShareCommand {
        let action: ShareAction
        let share: ShareState
        init(action: ShareAction, share: ShareState) {
            self.action = action
            self.share = share
        }
    }

    @objc private func shareAction(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? ShareCommand else { return }
        onAction?(command.action, command.share)
    }

    @objc private func mountAll() { onMountAll?() }

    @objc private func unmountAll() { onUnmountAll?() }

    @objc private func toggleAutoMount() { onToggleAutoMount?() }

    @objc private func preferences() { onPreferences?() }
}
