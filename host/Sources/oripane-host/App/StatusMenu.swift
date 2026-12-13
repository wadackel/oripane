import AppKit
import OripaneCore

/// The menu bar icon and its menu. The menu is rebuilt each time it opens, from the latest state.
final class StatusMenu: NSObject, NSMenuDelegate {
    private unowned let app: HostApp
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    /// While the menu is open and the pairing window with it: the first line counts down.
    private var countdown: Timer?
    private weak var pairingLine: NSMenuItem?
    private var isOpen = false

    init(app: HostApp) {
        self.app = app
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        refresh()
    }

    /// Only the icon: the menu itself is built when it opens.
    func refresh() {
        let m = app.menuState
        switch m.icon {
        case .idle: item.button?.image = Mark.menuBarImage(idle: true)
        case .connected: item.button?.image = Mark.menuBarImage(idle: false)
        case .attention:
            let image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Oripane")
            image?.isTemplate = true
            item.button?.image = image
        }
        item.button?.toolTip = "Oripane — \(m.line)"
    }

    /// The pairing window opened or closed: an open menu is rebuilt in place.
    func pairingChanged() {
        if isOpen { menuNeedsUpdate(menu) }
    }

    func menuWillOpen(_ menu: NSMenu) {
        isOpen = true
        // In .common, which includes the event tracking mode a menu runs in while it is open.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        countdown = timer
    }

    func menuDidClose(_ menu: NSMenu) {
        isOpen = false
        countdown?.invalidate()
        countdown = nil
    }

    private func tick() {
        guard let line = pairingLine else { return }
        if let left = app.pairing.remaining {
            line.title = PairingWindow.line(remaining: left)
        } else {
            // Ahead of the window's own timer when that fires late; closing rebuilds the menu.
            app.pairing.close(reason: "timeout")
            menuNeedsUpdate(menu)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        pairingLine = nil
        if let left = app.pairing.remaining {
            let line = NSMenuItem(title: PairingWindow.line(remaining: left), action: nil, keyEquivalent: "")
            line.isEnabled = false
            menu.addItem(line)
            pairingLine = line
            menu.addItem(action("Stop Accepting Requests", #selector(stopPairing)))
            menu.addItem(.separator())
        }
        let m = app.menuState
        let status = NSMenuItem(title: m.line, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if case .relaunchNeeded = app.status { menu.addItem(action("Relaunch Oripane", #selector(relaunch))) }
        for w in m.warnings {
            let i = action(w, #selector(setup))
            i.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            menu.addItem(i)
        }
        menu.addItem(.separator())
        menu.addItem(hideItem())
        menu.addItem(.separator())
        if app.pairing.remaining == nil {
            let pair = action("Pair a New Phone…", #selector(openPairing))
            // A window opened while nothing listens would only run down its two minutes.
            pair.isEnabled = app.setupModel.pairingReady
            menu.addItem(pair)
        }
        menu.addItem(pairedPhones())
        menu.addItem(.separator())
        let login = action("Open at Login", #selector(toggleLogin))
        login.state = LoginItem.isOn ? .on : .off
        menu.addItem(login)
        if LoginItem.status == .requiresApproval {
            menu.addItem(action("Allow Oripane in Login Items…", #selector(loginSettings)))
        }
        menu.addItem(action("Setup…", #selector(setup)))
        menu.addItem(action("Show Log", #selector(showLog)))
        menu.addItem(action("About Oripane", #selector(about)))
        menu.addItem(.separator())
        menu.addItem(action("Quit Oripane", #selector(quit), key: "q"))
    }

    /// Only turns hiding on: while hidden, the click that opens this menu locks the Mac.
    private func hideItem() -> NSMenuItem {
        let item = action("Hide the Mac's Screen", #selector(hideScreen))
        switch app.hider.state {
        case .pending:
            item.title = "Hiding the Mac's Screen…"
            item.isEnabled = false
        case .hidden:
            item.state = .on
            item.isEnabled = false
        case .shown:
            // Nothing could connect to use the Mac meanwhile.
            item.isEnabled = app.setupModel.pairingReady && app.hider.unavailable == nil
            if app.hider.unavailable == "accessibility" { item.title = "Hide the Mac's Screen (needs Accessibility)" }
        }
        return item
    }

    private func pairedPhones() -> NSMenuItem {
        let item = NSMenuItem(title: "Paired Phones", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        let phones = app.store.all()
        if phones.isEmpty {
            let none = NSMenuItem(title: "No paired phones", action: nil, keyEquivalent: "")
            none.isEnabled = false
            sub.addItem(none)
        }
        var connected: String?
        if case let .connected(_, _, _, clientId) = app.status { connected = clientId }
        let rows = PairedPhoneRows.rows(
            phones.map { PairedPhone(id: $0.0, name: $0.1.name, pairedAt: $0.1.pairedAt, lastUsedAt: $0.1.lastUsedAt) },
            connectedId: connected,
            timeZone: .current
        )
        for r in rows {
            let phone = NSMenuItem(title: r.title, action: nil, keyEquivalent: "")
            phone.state = r.connected ? .on : .off
            let detail = NSMenu()
            detail.autoenablesItems = false
            for line in r.details {
                let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
                item.isEnabled = false
                detail.addItem(item)
            }
            let unpair = action("Unpair…", #selector(unpair(_:)))
            unpair.representedObject = r.id
            detail.addItem(unpair)
            phone.submenu = detail
            sub.addItem(phone)
        }
        item.submenu = sub
        return item
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func unpair(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let phone = app.store.all().first(where: { $0.0 == id })?.1 else { return }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Unpair “\(phone.name)”?"
        alert.informativeText = "The phone disconnects now. To use it with this Mac again, choose Pair a New Phone… and pair it again."
        alert.addButton(withTitle: "Unpair")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        app.unpair(id)
    }

    @objc private func toggleLogin() {
        if let error = LoginItem.set(!LoginItem.isOn) { app.showSetup(loginError: error.localizedDescription) }
    }

    @objc private func openPairing() { app.openPairing() }
    @objc private func hideScreen() { app.hideScreen() }
    @objc private func stopPairing() { app.stopPairing() }
    @objc private func loginSettings() { LoginItem.openSettings() }
    @objc private func setup() { app.showSetup() }
    @objc private func relaunch() { app.relaunch() }
    @objc private func showLog() { app.showLog() }
    @objc private func about() { app.showAbout() }
    @objc private func quit() { HostApp.quit() }
}
