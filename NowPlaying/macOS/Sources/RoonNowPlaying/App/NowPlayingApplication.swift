import AppKit
import Combine
import CoreGraphics

@main
@MainActor
enum NowPlayingApplication {
    static func main() {
        let application = NSApplication.shared
        let delegate = NowPlayingDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
private final class NowPlayingDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let screenPreference = "presentationDisplayUUID"
    private let model = PlaybackModel()
    private let menu = NSMenu()
    private var item: NSStatusItem?
    private var display: DisplaySurface?
    private var visibility: AnyCancellable?
    private var desiredVisibility = false
    private var contextMenuOpen = false
    private var terminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Roon Now Playing")
        item.button?.toolTip = "Roon Now Playing"
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        self.item = item
        display = DisplaySurface(model: model) { [weak self] in self?.showContextMenu() }
        visibility = model.$isVisible.removeDuplicates().sink { [weak self] visible in
            self?.desiredVisibility = visible
            self?.updatePresentation()
        }
        model.start()
    }

    func applicationWillResignActive(_ notification: Notification) { display?.willResignActive() }

    func applicationDidChangeScreenParameters(_ notification: Notification) { updatePresentation() }

    func applicationWillTerminate(_ notification: Notification) {
        terminating = true
        visibility?.cancel()
        display?.hide()
        model.stop()
    }

    private func selectedScreen() -> NSScreen? {
        let screens = NSScreen.screens
        if let saved = UserDefaults.standard.string(forKey: Self.screenPreference) {
            // Do not move playback onto a different display when the chosen screen goes offline.
            return screens.first { $0.persistentID == saved }
        }
        let portrait = screens.filter { $0.frame.height > $0.frame.width }
        let external = screens.filter { $0.displayID.map { CGDisplayIsBuiltin($0) == 0 } ?? false }
        let choice = portrait.count == 1 ? portrait.first : (external.count == 1 ? external.first : screens.first)
        if let id = choice?.persistentID { UserDefaults.standard.set(id, forKey: Self.screenPreference) }
        return choice
    }

    private func updatePresentation() {
        if desiredVisibility, !contextMenuOpen, !terminating, let screen = selectedScreen() {
            display?.show(on: screen)
        } else {
            display?.hide()
        }
    }

    private func showContextMenu() {
        guard !contextMenuOpen, !terminating else { return }
        contextMenuOpen = true
        let position = NSEvent.mouseLocation
        display?.hide()
        menu.popUp(positioning: nil, at: position, in: nil)
        contextMenuOpen = false
        updatePresentation()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        menu.removeAllItems()
        menu.addItem(label("Roon Now Playing"))
        menu.addItem(label(model.status))
        if model.cores.isEmpty {
            menu.addItem(label("Enable Roon Now Playing in Roon → Settings → Extensions."))
        }
        menu.addItem(.separator())
        addChoices("Roon Server", choices: model.cores.map { ($0.id, $0.name) },
                   selected: model.selectedCoreID, empty: "Waiting for a server", action: #selector(selectCore(_:)))
        addChoices("Zone", choices: model.zones.map { ($0.id, $0.name) },
                   selected: model.selectedZoneID, empty: "Waiting for zones", action: #selector(selectZone(_:)))
        let selected = selectedScreen()
        let choices = NSScreen.screens.compactMap { screen -> (String, String)? in
            guard let id = screen.persistentID else { return nil }
            return (id, "\(screen.localizedName) (\(Int(screen.frame.width)) × \(Int(screen.frame.height)))")
        }
        addChoices("Display", choices: choices, selected: selected?.persistentID,
                   empty: "No display available", action: #selector(selectScreen(_:)))
        if selected == nil { menu.addItem(label("Selected display is disconnected")) }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Roon Now Playing", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    private func label(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func addChoices(_ title: String, choices: [(String, String)], selected: String?, empty: String, action: Selector) {
        let group = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        if choices.isEmpty { submenu.addItem(label(empty)) }
        for (id, text) in choices {
            let item = NSMenuItem(title: text, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = id
            item.state = id == selected ? .on : .off
            submenu.addItem(item)
        }
        group.submenu = submenu
        menu.addItem(group)
    }

    @objc private func selectCore(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { model.selectCore(id) }
    }

    @objc private func selectZone(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { model.selectZone(id) }
    }

    @objc private func selectScreen(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        UserDefaults.standard.set(id, forKey: Self.screenPreference)
        updatePresentation()
    }
}
