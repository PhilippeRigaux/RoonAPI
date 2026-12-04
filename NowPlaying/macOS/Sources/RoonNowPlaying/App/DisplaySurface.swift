import AppKit
import CoreGraphics
import SwiftUI

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    var persistentID: String? {
        guard let displayID, let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

private final class ArtworkContent: NSHostingView<NowPlayingView> {
    private lazy var transparentCursor = NSCursor(
        image: NSImage(size: NSSize(width: 8, height: 8), flipped: false) { _ in true },
        hotSpot: .zero
    )

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: transparentCursor)
    }
}

private final class ArtworkPanel: NSPanel {
    var openMenu: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) ||
            (event.type == .keyDown && event.keyCode == 53) {
            openMenu?()
        } else {
            super.sendEvent(event)
        }
    }
}

@MainActor
final class DisplaySurface {
    private let panel: ArtworkPanel
    private var screen: NSScreen?
    private var cursorTimer: Timer?
    private var cursorHidden = false
    private var pointerInside = false
    private var previousApplication: NSRunningApplication?

    init(model: PlaybackModel, openMenu: @escaping () -> Void) {
        panel = ArtworkPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        panel.openMenu = openMenu
        panel.title = "Roon Now Playing"
        panel.backgroundColor = .black
        panel.isOpaque = true
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.contentView = ArtworkContent(rootView: NowPlayingView(model: model))
    }

    func show(on screen: NSScreen) {
        if self.screen?.displayID != screen.displayID { hide() }
        self.screen = screen
        panel.setFrame(screen.frame, display: true)
        if !panel.isVisible { panel.orderFrontRegardless() }
        updateCursor()
        guard cursorTimer == nil else { return }
        // Quartz counts cursor hides globally. Check which display contains the pointer
        // without an input tap, accessibility permission, or moving the pointer.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateCursor() }
        }
        RunLoop.main.add(timer, forMode: .common)
        cursorTimer = timer
    }

    func hide() {
        cursorTimer?.invalidate()
        cursorTimer = nil
        showCursor()
        pointerInside = false
        screen = nil
        panel.orderOut(nil)
        restoreForeground()
    }

    private func updateCursor() {
        guard let screen, let id = screen.displayID else { return }
        let inside = NSMouseInRect(NSEvent.mouseLocation, screen.frame, false)
        if inside && !pointerInside {
            if !NSApp.isActive {
                previousApplication = NSWorkspace.shared.frontmostApplication
                NSApp.activate(ignoringOtherApps: true)
            }
            panel.makeKeyAndOrderFront(nil)
        }
        pointerInside = inside
        if inside && NSApp.isActive {
            if !cursorHidden { cursorHidden = CGDisplayHideCursor(id) == .success }
        } else {
            showCursor()
            if !inside { restoreForeground() }
        }
    }

    func willResignActive() { showCursor() }

    private func showCursor() {
        guard cursorHidden else { return }
        if CGDisplayShowCursor(CGMainDisplayID()) == .success { cursorHidden = false }
    }

    private func restoreForeground() {
        if let app = previousApplication, NSApp.isActive, !app.isTerminated {
            app.activate(options: [])
        }
        previousApplication = nil
    }
}
