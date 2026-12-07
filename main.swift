// The button in the menu bar, left of the notch, and the menu it opens.
import AppKit

private let refreshInterval: TimeInterval = 2
private let activeWindow: TimeInterval = 60 * 60

private let sidePadding: CGFloat = 8
/// Room a text label needs around its text (2 points on each side).
private let labelInset: CGFloat = 4
private let cornerRadius: CGFloat = 8
private let gapBeforeNotch: CGFloat = 8
private let leftEdgeWithoutNotch: CGFloat = 320
private let gapAboveMenu: CGFloat = 2
/// Where the folder names start in a menu row, and the space before the age column.
private let nameColumn: CGFloat = 46
private let columnGap: CGFloat = 24

private let buttonFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
private let menuFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
private let okColor = NSColor(srgbRed: 0.62, green: 0.74, blue: 0.64, alpha: 1)
private let amberColor = NSColor(srgbRed: 1.0, green: 0.72, blue: 0.0, alpha: 1)
private let redColor = NSColor(srgbRed: 1.0, green: 0.36, blue: 0.32, alpha: 1)
private let countColor = NSColor(white: 0.7, alpha: 1)

/// The same folder feed.sh writes to. An empty variable counts as unset, as it does there.
private func sessionsDirectory() -> URL {
    let override = ProcessInfo.processInfo.environment["CONTEXT_OVERLAY_DIR"] ?? ""
    let base = override.isEmpty
        ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".context-overlay")
        : URL(fileURLWithPath: override)
    return base.appendingPathComponent("sessions")
}

private func color(for band: Band) -> NSColor {
    switch band {
    case .ok: return okColor
    case .amber: return amberColor
    case .red: return redColor
    }
}

private func text(_ string: String, font: NSFont, color: NSColor) -> NSAttributedString {
    NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
}

@MainActor
private func buttonText(_ label: ButtonLabel) -> NSAttributedString {
    let result = NSMutableAttributedString(attributedString: text(label.percentText, font: buttonFont, color: color(for: label.band)))
    result.append(text(label.countText, font: buttonFont, color: countColor))
    return result
}

private func width(of string: String) -> CGFloat {
    ceil((string as NSString).size(withAttributes: [.font: menuFont]).width)
}

/// Percent, folder name and age in three columns; the ages line up on the right.
@MainActor
private func menuItems(_ rows: [MenuRow]) -> [NSMenuItem] {
    let nameWidth = rows.map { width(of: $0.project) }.max() ?? 0
    let ageWidth = rows.map { width(of: $0.ageText) }.max() ?? 0
    let style = NSMutableParagraphStyle()
    style.tabStops = [
        NSTextTab(textAlignment: .left, location: nameColumn),
        NSTextTab(textAlignment: .right, location: nameColumn + nameWidth + columnGap + ageWidth),
    ]
    return rows.map { row in
        let title = NSMutableAttributedString(attributedString: text(row.percentText, font: menuFont, color: color(for: row.band)))
        title.append(text("\t\(row.project)\t", font: menuFont, color: .labelColor))
        title.append(text(row.ageText, font: menuFont, color: .secondaryLabelColor))
        title.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: title.length))
        // Enabled without an action, so the row keeps its colours and choosing it only closes the menu.
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.attributedTitle = title
        item.isEnabled = true
        return item
    }
}

/// Left of the notch on the screen that has one; otherwise at a fixed place in the first screen's menu bar.
@MainActor
private func panelFrame(width: CGFloat) -> NSRect? {
    // Only the area's size is used, so the result holds wherever that screen sits among the others.
    for screen in NSScreen.screens {
        guard let area = screen.auxiliaryTopLeftArea else { continue }
        let right = screen.frame.minX + area.width - gapBeforeNotch
        return NSRect(x: right - width, y: screen.frame.maxY - area.height, width: width, height: area.height)
    }
    guard let screen = NSScreen.screens.first else { return nil }
    // The menu bar takes no space while it is hidden automatically, so fall back to its usual thickness.
    let height = max(screen.frame.maxY - screen.visibleFrame.maxY, NSStatusBar.system.thickness)
    return NSRect(x: screen.frame.minX + leftEdgeWithoutNotch, y: screen.frame.maxY - height, width: width, height: height)
}

/// A stretchable rounded rectangle: the way to round the corners of a behind-window blur.
private func roundedMask(radius: CGFloat) -> NSImage {
    let side = radius * 2 + 1
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
        NSColor.black.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        return true
    }
    image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
    image.resizingMode = .stretch
    return image
}

/// The clickable background. The first click counts, although this app is never the active one.
private final class ButtonView: NSVisualEffectView {
    var onClick: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The whole button takes the click, including the part covered by the label.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

@MainActor
private func makePanel(content: NSView) -> NSPanel {
    // Non-activating: clicking the button leaves the app being worked in active.
    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
    // No .fullScreenAuxiliary: the button stays off full-screen apps.
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    panel.hidesOnDeactivate = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    // Dark to match the notch, and so the text colours stay readable in light mode too. The menu inherits it.
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.contentView = content
    return panel
}

@MainActor
private final class Strip {
    private let directory: URL
    private let label = NSTextField(labelWithString: "")
    private let button = ButtonView()
    private let panel: NSPanel

    init(directory: URL) {
        button.material = .menu
        button.blendingMode = .behindWindow
        button.state = .active
        button.maskImage = roundedMask(radius: cornerRadius)
        label.maximumNumberOfLines = 1
        button.addSubview(label)

        self.directory = directory
        panel = makePanel(content: button)
        button.onClick = { [weak self] in self?.openMenu() }
    }

    func start() {
        refresh()
        let timer = Timer(timeInterval: refreshInterval, repeats: true) { [weak self] _ in
            // The timer is on the main run loop, so this runs on the main thread.
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = refreshInterval / 10
        // Common modes: the button keeps updating while its menu is open.
        RunLoop.main.add(timer, forMode: .common)
    }

    private func activeSessions() -> [SessionInfo] {
        loadSessions(dir: directory, now: Date(), activeWindow: activeWindow)
    }

    private func refresh() {
        guard let content = buttonLabel(activeSessions()) else {
            panel.orderOut(nil)
            return
        }
        let title = buttonText(content)
        let textWidth = ceil(title.size().width) + labelInset
        guard let frame = panelFrame(width: textWidth + 2 * sidePadding) else {
            panel.orderOut(nil)
            return
        }
        label.attributedStringValue = title
        panel.setFrame(frame, display: true)
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(x: sidePadding, y: ((frame.height - height) / 2).rounded(), width: textWidth, height: height)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// Built from the files as they are now. Returns when the menu closes.
    private func openMenu() {
        let rows = menuRows(activeSessions(), now: Date())
        guard !rows.isEmpty else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menuItems(rows).forEach(menu.addItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApplication.shared
        menu.addItem(quit)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -gapAboveMenu), in: button)
    }
}

// The top level of a program runs on the main thread.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let strip = Strip(directory: sessionsDirectory())
    strip.start()
    // The timer and the button hold the strip weakly, so it has to be kept alive here.
    withExtendedLifetime(strip) { app.run() }
}
