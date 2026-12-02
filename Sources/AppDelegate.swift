import AppKit
import Combine
import SwiftUI

// MARK: - Interactive Draggable Overlay View for Pet Window

final class PetInteractionView: NSView {
    var onDragDelta: ((CGFloat, CGFloat) -> Void)?
    var onDragEnded: (() -> Void)?
    var onSingleClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?

    private var dragStartScreenPoint: NSPoint = .zero
    private var lastScreenPoint: NSPoint = .zero
    private var didDrag = false
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        dragStartScreenPoint = NSEvent.mouseLocation
        lastScreenPoint = dragStartScreenPoint
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        let cur = NSEvent.mouseLocation
        let totalMove = hypot(cur.x - dragStartScreenPoint.x, cur.y - dragStartScreenPoint.y)
        if totalMove > 3.5 {
            didDrag = true
        }
        if didDrag {
            let dx = cur.x - lastScreenPoint.x
            let dy = cur.y - lastScreenPoint.y
            lastScreenPoint = cur
            onDragDelta?(dx, dy)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if didDrag {
            onDragEnded?()
        } else if event.clickCount == 2 {
            onDoubleClick?()
        } else if event.clickCount == 1 {
            onSingleClick?()
        }
        didDrag = false
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onRightClick?(event)
        return nil
    }
}

// MARK: - Non-Activating Transparent Panel

final class FloatingPetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var petPanel: FloatingPetPanel!
    private var hudPanel: FloatingPetPanel!
    private var terminalPanel: FloatingTerminalPanel!
    private var hudHostingView: NSHostingView<ThinkingHUDView>!
    private var petHostingView: NSHostingView<InoriPetSpriteView>!

    private let monitor = OpenBotMonitor()
    private let uiState = PetUIState()
    private let termState = TerminalUIState()
    private var config = PetConfig.load()
    private var cancellables = Set<AnyCancellable>()
    private var spriteImage: NSImage!
    private var iconImage: NSImage?
    private var petVisible = true
    private var terminalVisible = false
    private var lastAutoOpenedCommandId: String? = nil
    private var hiddenForFullscreen = false
    private var fullscreenTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        loadAssets()
        applyConfigToState()
        setupStatusBar()
        setupPetPanel()
        setupHudPanel()
        setupTerminalPanel()
        bindReactiveUpdates()

        monitor.targetAgentId = config.pinnedAgentId
        monitor.isTerminalWindowVisible = terminalVisible
        monitor.start()

        setupFullscreenMonitor()
        positionHudRelativeToPet()
        refreshVisibilityForFullscreenState()

        // Gentle greeting on first launch
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self = self, !self.hiddenForFullscreen else { return }
            self.uiState.showWhisper("我来啦，现在实时连着 OpenBot 呢～", duration: 4.0)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        fullscreenTimer?.invalidate()
        monitor.stop()
        config.save()
    }

    // MARK: - Assets

    private func loadAssets() {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("pet.png"),
            Bundle.main.resourceURL?.appendingPathComponent("inori_pet.png"),
            Bundle.main.resourceURL?.appendingPathComponent("default_pet.png"),
            cwd.appendingPathComponent("assets/custom_pet.png"),
            cwd.appendingPathComponent("assets/inori_pet.png"),
            cwd.appendingPathComponent("assets/default_pet.png")
        ].compactMap { $0 }

        for url in candidates {
            if let img = NSImage(contentsOf: url) {
                spriteImage = img
                break
            }
        }
        if spriteImage == nil {
            spriteImage = NSImage(size: NSSize(width: 168, height: 168))
        }

        let iconCandidates = [
            Bundle.main.resourceURL?.appendingPathComponent("icon.png"),
            Bundle.main.resourceURL?.appendingPathComponent("inori_icon.png"),
            Bundle.main.resourceURL?.appendingPathComponent("default_icon.png"),
            cwd.appendingPathComponent("assets/custom_icon.png"),
            cwd.appendingPathComponent("assets/inori_icon.png"),
            cwd.appendingPathComponent("assets/default_icon.png")
        ].compactMap { $0 }

        for url in iconCandidates {
            if let img = NSImage(contentsOf: url) {
                img.size = NSSize(width: 18, height: 18)
                iconImage = img
                break
            }
        }
    }

    private func applyConfigToState() {
        uiState.petSize = config.sizePreset.points
        uiState.hudMode = config.hudMode
        uiState.preferCharsPerSec = config.preferCharsPerSec
        terminalVisible = config.terminalWindowOpen
        termState.showOutput = config.terminalShowOutput
        termState.alwaysOnTop = config.terminalAlwaysOnTop
        termState.autoOpenOnCommand = config.terminalAutoOpen
    }

    // MARK: - Menu Bar Status Item (Compact Icon Only)

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = statusItem.button {
            if let icon = iconImage {
                btn.image = icon
                btn.imageScaling = .scaleProportionallyDown
            } else {
                btn.title = "祈"
            }
            btn.toolTip = "楪祈 · OpenBot 实时桌面宠物"
            btn.target = self
            btn.action = #selector(statusBarClicked)
        }
    }

    @objc private func statusBarClicked() {
        let menu = buildContextMenu()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // MARK: - Panels

    private func setupPetPanel() {
        let side = uiState.petSize + 36
        let initialOrigin = resolvedInitialOrigin(panelSide: side)

        let panel = FloatingPetPanel(
            contentRect: NSRect(x: initialOrigin.x, y: initialOrigin.y, width: side, height: side),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = config.alwaysOnTop ? .floating : .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false

        let container = NSView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        container.autoresizingMask = [.width, .height]

        let hosting = NSHostingView(rootView: InoriPetSpriteView(monitor: monitor, uiState: uiState, spriteImage: spriteImage))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)

        let interaction = PetInteractionView(frame: container.bounds)
        interaction.autoresizingMask = [.width, .height]
        interaction.onDragDelta = { [weak self] dx, dy in
            self?.movePetBy(dx: dx, dy: dy)
        }
        interaction.onDragEnded = { [weak self] in
            self?.clampPetToScreen()
            self?.saveCurrentPosition()
        }
        interaction.onSingleClick = { [weak self] in
            guard let self = self else { return }
            self.uiState.triggerTap(isActive: self.monitor.snapshot.state.isActive)
        }
        interaction.onDoubleClick = { [weak self] in
            self?.toggleManualHudExpand()
        }
        interaction.onRightClick = { [weak self] _ in
            self?.popupContextMenuAtCursor()
        }
        interaction.onHoverChanged = { [weak self] inside in
            withAnimation(.easeInOut(duration: 0.2)) {
                self?.uiState.isHoveringPet = inside
            }
        }
        container.addSubview(interaction)

        panel.contentView = container
        petPanel = panel
        petHostingView = hosting
    }

    private func setupHudPanel() {
        let panel = FloatingPetPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 48),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = config.alwaysOnTop ? .floating : .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let root = ThinkingHUDView(
            monitor: monitor,
            uiState: uiState,
            onToggleExpand: { [weak self] in self?.toggleManualHudExpand() },
            onOpenOpenBot: { [weak self] in self?.openOpenBotApp() },
            onOpenTerminal: { [weak self] in self?.toggleTerminalWindow() },
            onToggleUnit: { [weak self] in self?.toggleSpeedUnit() }
        )
        let hosting = NSHostingView(rootView: root)
        panel.contentView = hosting

        hudPanel = panel
        hudHostingView = hosting
    }

    private func setupTerminalPanel() {
        let initialFrame = resolvedTerminalInitialFrame()
        let panel = FloatingTerminalPanel(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "实时终端指令"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.minSize = NSSize(width: 440, height: 300)
        panel.level = config.terminalAlwaysOnTop ? .floating : .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self

        let root = TerminalWindowView(
            monitor: monitor,
            termState: termState,
            onToggleAlwaysOnTop: { [weak self] in self?.toggleTerminalAlwaysOnTop() },
            onToggleShowOutput: { [weak self] in self?.toggleTerminalShowOutput() },
            onOpenOpenBot: { [weak self] in self?.openOpenBotApp() }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: initialFrame.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        terminalPanel = panel
    }

    private func resolvedTerminalInitialFrame() -> NSRect {
        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = CGFloat(config.terminalWidth ?? 580)
        let h = CGFloat(config.terminalHeight ?? 420)
        let clampedW = min(max(w, 440), max(440, screenFrame.width - 40))
        let clampedH = min(max(h, 300), max(300, screenFrame.height - 60))

        if let x = config.terminalX, let y = config.terminalY {
            let clampedX = min(max(CGFloat(x), screenFrame.minX + 12), screenFrame.maxX - clampedW - 12)
            let clampedY = min(max(CGFloat(y), screenFrame.minY + 12), screenFrame.maxY - clampedH - 12)
            return NSRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)
        }
        // Default: neatly positioned on the right-center side, clear of the pet in bottom-right
        let defaultX = max(screenFrame.minX + 24, screenFrame.maxX - clampedW - 220)
        let defaultY = max(screenFrame.minY + 48, screenFrame.minY + (screenFrame.height - clampedH) * 0.42)
        return NSRect(x: defaultX, y: defaultY, width: clampedW, height: clampedH)
    }

    private func saveTerminalFrame() {
        guard let panel = terminalPanel else { return }
        let f = panel.frame
        config.terminalX = Double(f.origin.x)
        config.terminalY = Double(f.origin.y)
        config.terminalWidth = Double(f.size.width)
        config.terminalHeight = Double(f.size.height)
        config.save()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === terminalPanel {
            setTerminalWindowVisible(false)
            return false
        }
        return true
    }

    func windowDidMove(_ notification: Notification) {
        if (notification.object as? NSWindow) === terminalPanel {
            saveTerminalFrame()
        }
    }

    func windowDidResize(_ notification: Notification) {
        if (notification.object as? NSWindow) === terminalPanel {
            saveTerminalFrame()
        }
    }

    private func bindReactiveUpdates() {
        monitor.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snap in
                self?.syncHudVisibilityAndLayout()
                self?.handleAutoOpenTerminalIfNeeded(snap: snap)
            }
            .store(in: &cancellables)

        uiState.$manualExpanded
            .merge(with: uiState.$hudMode.map { _ in true })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.syncHudVisibilityAndLayout()
                }
            }
            .store(in: &cancellables)
    }

    private func handleAutoOpenTerminalIfNeeded(snap: OpenBotSnapshot) {
        guard config.terminalAutoOpen, !hiddenForFullscreen else { return }
        guard let running = snap.terminalCommands.last(where: { $0.status.isRunning }) else { return }
        if running.id != lastAutoOpenedCommandId {
            lastAutoOpenedCommandId = running.id
            if !terminalVisible {
                setTerminalWindowVisible(true, activate: false)
            }
        }
    }

    // MARK: - Smart Positioning & Dynamic Sizing

    private func resolvedInitialOrigin(panelSide: CGFloat) -> NSPoint {
        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        if let x = config.posX, let y = config.posY {
            let clampedX = min(max(CGFloat(x), screenFrame.minX - 20), screenFrame.maxX - panelSide + 20)
            let clampedY = min(max(CGFloat(y), screenFrame.minY - 10), screenFrame.maxY - panelSide + 10)
            return NSPoint(x: clampedX, y: clampedY)
        }
        // Default: bottom-right cozy corner with breathing room
        return NSPoint(x: screenFrame.maxX - panelSide - 34, y: screenFrame.minY + 26)
    }

    private func movePetBy(dx: CGFloat, dy: CGFloat) {
        var f = petPanel.frame
        f.origin.x += dx
        f.origin.y += dy
        petPanel.setFrameOrigin(f.origin)
        positionHudRelativeToPet()
    }

    private func clampPetToScreen() {
        let screen = petPanel.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let vis = screen?.visibleFrame else { return }
        var f = petPanel.frame
        f.origin.x = min(max(f.origin.x, vis.minX - 18), vis.maxX - f.width + 18)
        f.origin.y = min(max(f.origin.y, vis.minY - 12), vis.maxY - f.height + 12)
        petPanel.setFrameOrigin(f.origin)
        positionHudRelativeToPet()
    }

    private func saveCurrentPosition() {
        config.posX = Double(petPanel.frame.origin.x)
        config.posY = Double(petPanel.frame.origin.y)
        config.save()
    }

    // MARK: - Fullscreen Auto-Hide Detection

    private func setupFullscreenMonitor() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(self, selector: #selector(handleWorkspaceChange), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        wsCenter.addObserver(self, selector: #selector(handleWorkspaceChange), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        fullscreenTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            self?.refreshVisibilityForFullscreenState()
        }
        fullscreenTimer?.tolerance = 0.15
    }

    @objc private func handleWorkspaceChange() {
        refreshVisibilityForFullscreenState()
        // Re-check slightly later after macOS finishes space/fullscreen transition animation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.refreshVisibilityForFullscreenState()
        }
    }

    private func isOpenBotApp(_ app: NSRunningApplication?) -> Bool {
        guard let app = app else { return false }
        let name = (app.localizedName ?? "").lowercased()
        let bundle = (app.bundleIdentifier ?? "").lowercased()
        return name == "openbot" || bundle.contains("openbot")
    }

    private func isAnyAppFullscreenOnPetScreen() -> Bool {
        guard config.hideInFullscreen else { return false }

        // Always stay visible when OpenBot (even in fullscreen) or InoriPet itself is frontmost!
        let frontApp = NSWorkspace.shared.frontmostApplication
        let myPID = ProcessInfo.processInfo.processIdentifier
        if let front = frontApp {
            if front.processIdentifier == myPID || isOpenBotApp(front) {
                return false
            }
        }

        let targetScreen = petPanel?.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen = targetScreen else { return false }
        let screenFrame = screen.frame
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? screenFrame.maxY

        // Convert AppKit bottom-left screen rect to CoreGraphics top-left display coordinates
        let cgScreenMinX = screenFrame.minX
        let cgScreenMinY = primaryMaxY - screenFrame.maxY
        let cgScreenW = screenFrame.width
        let cgScreenH = screenFrame.height

        let frontPID = frontApp?.processIdentifier
        let ignoredOwners: Set<String> = [
            "Window Server", "WindowManager", "Dock", "Finder", "SystemUIServer",
            "MenuBarAgent", "Control Center", "Notification Center", "Wallpaper",
            "Spotlight", "OpenBot"
        ]

        // Pure zero-TCC-permission fullscreen detection (does NOT rely on kCGWindowName,
        // which macOS hides without Screen Recording permission)
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        var windowManagerFullBackdrops = 0
        var hasDockWindow = false
        var frontHasFullWidthNotchWindow = false
        var frontHasFullscreenToolbarWindow = false
        var openBotHasFullscreenWindow = false

        for info in windowList {
            let owner = (info[kCGWindowOwnerName as String] as? String) ?? ""
            let layer = (info[kCGWindowLayer as String] as? Int) ?? 0
            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            let pid = (info[kCGWindowOwnerPID as String] as? pid_t) ?? -1

            if owner == "Dock" && layer == 20 {
                hasDockWindow = true
            }

            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict) else { continue }

            let onThisScreenWidth = abs(rect.minX - cgScreenMinX) <= 8 && rect.width >= cgScreenW - 10
            let coversFullPhysicalY = abs(rect.minY - cgScreenMinY) <= 6 && rect.height >= cgScreenH - 8
            let coversBelowNotch = rect.minY >= cgScreenMinY && rect.minY <= cgScreenMinY + 52 &&
                rect.maxY >= cgScreenMinY + cgScreenH - 6 && rect.height >= cgScreenH - 54

            // If OpenBot itself is the fullscreen Space window on this screen, never hide!
            if owner == "OpenBot" && layer == 0 && alpha > 0.05 && onThisScreenWidth && (coversFullPhysicalY || coversBelowNotch) {
                openBotHasFullscreenWindow = true
            }

            // Signal 1: In a native macOS Fullscreen Space, WindowManager places TWO full-screen
            // negative-layer windows (Wallpaper + Fullscreen Backdrop), vs only one on normal Desktop.
            if owner == "WindowManager" && layer < 0 && alpha > 0.5 && onThisScreenWidth && coversFullPhysicalY {
                windowManagerFullBackdrops += 1
            }

            if pid == myPID || ignoredOwners.contains(owner) { continue }
            if layer != 0 { continue }

            if let fpid = frontPID, pid == fpid {
                // Signal 2: Borderless / Game / Non-Space fullscreen covering full physical display
                if alpha > 0.05 && onThisScreenWidth && coversFullPhysicalY {
                    return true
                }
                // Signal 3: Notched MacBook native fullscreen window (sits right below notch down to screen bottom)
                if alpha > 0.05 && onThisScreenWidth && coversBelowNotch {
                    frontHasFullWidthNotchWindow = true
                }
                // Companion hidden NSToolbarFullScreenWindow strip (full width, 24..80pt tall)
                if onThisScreenWidth && rect.height >= 24 && rect.height <= 80 &&
                    rect.minY >= cgScreenMinY && rect.minY <= cgScreenMinY + 52 {
                    frontHasFullscreenToolbarWindow = true
                }
            }
        }

        if openBotHasFullscreenWindow {
            return false
        }
        if windowManagerFullBackdrops >= 2 {
            return true
        }
        if frontHasFullWidthNotchWindow && (frontHasFullscreenToolbarWindow || !hasDockWindow) {
            return true
        }
        return false
    }

    private func refreshVisibilityForFullscreenState() {
        let shouldHide = isAnyAppFullscreenOnPetScreen()
        hiddenForFullscreen = shouldHide

        if !petVisible || hiddenForFullscreen {
            if petPanel.isVisible { petPanel.orderOut(nil) }
            if hudPanel.isVisible { hudPanel.orderOut(nil) }
        } else {
            if !petPanel.isVisible { petPanel.orderFrontRegardless() }
            syncHudVisibilityAndLayout()
        }

        if let tp = terminalPanel {
            if !terminalVisible || hiddenForFullscreen {
                if tp.isVisible { tp.orderOut(nil) }
            } else {
                if !tp.isVisible { tp.orderFrontRegardless() }
            }
        }
    }

    private func syncHudVisibilityAndLayout() {
        let state = monitor.snapshot.state
        let shouldShowHud: Bool = {
            guard petVisible && !hiddenForFullscreen else { return false }
            switch config.hudMode {
            case .hidden:
                return false
            case .alwaysExpanded, .compactPill:
                return true
            case .autoExpand:
                return state.isActive || state == .done || uiState.manualExpanded
            }
        }()

        guard shouldShowHud else {
            hudPanel.orderOut(nil)
            return
        }
        hudHostingView.layoutSubtreeIfNeeded()
        let fitting = hudHostingView.fittingSize
        let pad: CGFloat = 16
        let targetW = max(140, ceil(fitting.width) + pad)
        let targetH = max(36, ceil(fitting.height) + pad)

        if abs(hudPanel.frame.width - targetW) > 1.5 || abs(hudPanel.frame.height - targetH) > 1.5 {
            hudPanel.setContentSize(NSSize(width: targetW, height: targetH))
        }
        positionHudRelativeToPet()
        if !hudPanel.isVisible {
            hudPanel.orderFrontRegardless()
        }
    }

    private func positionHudRelativeToPet() {
        let petFrame = petPanel.frame
        let hudSize = hudPanel.frame.size
        let screen = petPanel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        // Default: centered right above Inori's head; if near top edge, flip below
        var hudX = petFrame.midX - hudSize.width * 0.5
        var hudY = petFrame.maxY - 12

        if hudY + hudSize.height > vis.maxY - 6 {
            // Try placing beside Inori on the wider side so it never overlaps her face
            let spaceLeft = petFrame.minX - vis.minX
            let spaceRight = vis.maxX - petFrame.maxX
            if spaceLeft >= hudSize.width + 8 {
                hudX = petFrame.minX - hudSize.width + 8
                hudY = min(vis.maxY - hudSize.height - 8, max(vis.minY + 8, petFrame.midY - hudSize.height * 0.5))
            } else if spaceRight >= hudSize.width + 8 {
                hudX = petFrame.maxX - 8
                hudY = min(vis.maxY - hudSize.height - 8, max(vis.minY + 8, petFrame.midY - hudSize.height * 0.5))
            } else {
                hudY = max(vis.minY + 8, petFrame.minY - hudSize.height + 6)
            }
        }

        // Clamp horizontally inside visible screen frame
        hudX = min(max(hudX, vis.minX + 10), vis.maxX - hudSize.width - 10)
        hudPanel.setFrameOrigin(NSPoint(x: round(hudX), y: round(hudY)))
    }

    // MARK: - Context Menu & Actions

    private func popupContextMenuAtCursor() {
        let menu = buildContextMenu()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let snap = monitor.snapshot

        let header = NSMenuItem(
            title: "楪祈桌宠 · \(snap.connected ? snap.state.label : "OpenBot 未运行")",
            action: nil, keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)

        let statLine = String(
            format: "模型：%@%@ · %.1f tok/s",
            snap.modelDisplayName,
            snap.effortDisplayName.isEmpty ? "" : " (\(snap.effortDisplayName))",
            snap.liveTokensPerSec
        )
        let statItem = NSMenuItem(title: statLine, action: nil, keyEquivalent: "")
        statItem.isEnabled = false
        menu.addItem(statItem)

        if snap.todayTotalTokens > 0 {
            let todayItem = NSMenuItem(
                title: "今日消耗：\(OpenBotFormatters.formatTokens(snap.todayTotalTokens)) tokens（\(snap.todayTurnsCount) 次）",
                action: nil, keyEquivalent: ""
            )
            todayItem.isEnabled = false
            menu.addItem(todayItem)
        }

        menu.addItem(.separator())

        let openOB = NSMenuItem(title: "打开 OpenBot 窗口", action: #selector(openOpenBotApp), keyEquivalent: "o")
        openOB.target = self
        menu.addItem(openOB)

        let toggleVis = NSMenuItem(title: petVisible ? "暂时藏起楪祈" : "叫出楪祈", action: #selector(togglePetVisibility), keyEquivalent: "")
        toggleVis.target = self
        menu.addItem(toggleVis)

        // HUD mode submenu
        let hudSub = NSMenu()
        for mode in HUDDisplayMode.allCases {
            let it = NSMenuItem(title: mode.title, action: #selector(selectHudMode(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = mode.rawValue
            it.state = (config.hudMode == mode) ? .on : .off
            hudSub.addItem(it)
        }
        let hudParent = NSMenuItem(title: "思考与速度面板", action: nil, keyEquivalent: "")
        hudParent.submenu = hudSub
        menu.addItem(hudParent)

        // Live Terminal Monitor 2nd-level submenu
        let termSub = NSMenu()
        termSub.autoenablesItems = false
        let runningCmdCount = snap.terminalCommands.filter { $0.status.isRunning }.count
        let totalCmdCount = snap.terminalCommands.count
        let termStatusTitle: String = {
            if runningCmdCount > 0 {
                let latestSummary = snap.terminalCommands.last(where: { $0.status.isRunning })?.summary ?? "正在执行终端指令"
                return "运行中：\(latestSummary)"
            } else if totalCmdCount > 0 {
                return "本会话已捕获 \(totalCmdCount) 条终端指令"
            } else {
                return "等待捕获终端指令…"
            }
        }()
        let termStatusItem = NSMenuItem(title: termStatusTitle, action: nil, keyEquivalent: "")
        termStatusItem.isEnabled = false
        termSub.addItem(termStatusItem)
        termSub.addItem(.separator())

        let toggleTermItem = NSMenuItem(
            title: terminalVisible ? "隐藏实时终端窗口" : "打开实时终端窗口",
            action: #selector(toggleTerminalWindow),
            keyEquivalent: "t"
        )
        toggleTermItem.target = self
        toggleTermItem.state = terminalVisible ? .on : .off
        termSub.addItem(toggleTermItem)

        termSub.addItem(.separator())

        let autoOpenTermItem = NSMenuItem(
            title: "执行指令时自动弹出",
            action: #selector(toggleTerminalAutoOpen),
            keyEquivalent: ""
        )
        autoOpenTermItem.target = self
        autoOpenTermItem.state = config.terminalAutoOpen ? .on : .off
        termSub.addItem(autoOpenTermItem)

        let showOutputItem = NSMenuItem(
            title: "展开命令输出结果",
            action: #selector(toggleTerminalShowOutput),
            keyEquivalent: ""
        )
        showOutputItem.target = self
        showOutputItem.state = config.terminalShowOutput ? .on : .off
        termSub.addItem(showOutputItem)

        let termTopItem = NSMenuItem(
            title: "终端窗口始终置顶",
            action: #selector(toggleTerminalAlwaysOnTop),
            keyEquivalent: ""
        )
        termTopItem.target = self
        termTopItem.state = config.terminalAlwaysOnTop ? .on : .off
        termSub.addItem(termTopItem)

        termSub.addItem(.separator())

        let copyLatestCmdItem = NSMenuItem(
            title: "复制最新一条指令",
            action: #selector(copyLatestTerminalCommand),
            keyEquivalent: ""
        )
        copyLatestCmdItem.target = self
        copyLatestCmdItem.isEnabled = !snap.terminalCommands.isEmpty
        termSub.addItem(copyLatestCmdItem)

        let clearTermItem = NSMenuItem(
            title: "清空当前终端显示",
            action: #selector(clearTerminalDisplay),
            keyEquivalent: ""
        )
        clearTermItem.target = self
        clearTermItem.isEnabled = !snap.terminalCommands.isEmpty
        termSub.addItem(clearTermItem)

        let resetTermFrameItem = NSMenuItem(
            title: "重置终端窗口位置",
            action: #selector(resetTerminalWindowFrame),
            keyEquivalent: ""
        )
        resetTermFrameItem.target = self
        termSub.addItem(resetTermFrameItem)

        let termParentTitle = runningCmdCount > 0 ? "实时终端指令（运行中）" : "实时终端指令"
        let termParent = NSMenuItem(title: termParentTitle, action: nil, keyEquivalent: "")
        termParent.submenu = termSub
        menu.addItem(termParent)

        // Tracked agent submenu
        let agentSub = NSMenu()
        let autoIt = NSMenuItem(title: "自动跟随当前活跃智能体", action: #selector(selectAgent(_:)), keyEquivalent: "")
        autoIt.target = self
        autoIt.representedObject = "__auto__"
        autoIt.state = (config.pinnedAgentId == nil) ? .on : .off
        agentSub.addItem(autoIt)
        agentSub.addItem(.separator())
        for ag in snap.agents {
            let it = NSMenuItem(title: ag.name, action: #selector(selectAgent(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = ag.id
            it.state = (config.pinnedAgentId == ag.id) ? .on : .off
            agentSub.addItem(it)
        }
        let agentParent = NSMenuItem(title: "监听智能体", action: nil, keyEquivalent: "")
        agentParent.submenu = agentSub
        menu.addItem(agentParent)

        // Size submenu
        let sizeSub = NSMenu()
        for preset in PetSizePreset.allCases {
            let it = NSMenuItem(title: preset.title, action: #selector(selectSize(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = preset.rawValue
            it.state = (config.sizePreset == preset) ? .on : .off
            sizeSub.addItem(it)
        }
        let sizeParent = NSMenuItem(title: "桌宠大小", action: nil, keyEquivalent: "")
        sizeParent.submenu = sizeSub
        menu.addItem(sizeParent)

        let unitItem = NSMenuItem(
            title: config.preferCharsPerSec ? "速度主单位：字/秒（点此切 tok/s）" : "速度主单位：tok/s（点此切 字/秒）",
            action: #selector(toggleSpeedUnit),
            keyEquivalent: ""
        )
        unitItem.target = self
        menu.addItem(unitItem)

        let topItem = NSMenuItem(title: "始终置顶悬浮", action: #selector(toggleAlwaysOnTop), keyEquivalent: "")
        topItem.target = self
        topItem.state = config.alwaysOnTop ? .on : .off
        menu.addItem(topItem)

        let fsItem = NSMenuItem(title: "全屏时自动隐藏", action: #selector(toggleHideInFullscreen), keyEquivalent: "")
        fsItem.target = self
        fsItem.state = config.hideInFullscreen ? .on : .off
        menu.addItem(fsItem)

        menu.addItem(.separator())

        let loginItem = NSMenuItem(title: "开机自动启动", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = PetConfig.isLaunchAtLoginEnabled ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出楪祈桌宠", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)

        return menu
    }

    @objc private func toggleManualHudExpand() {
        if config.hudMode == .hidden {
            config.hudMode = .autoExpand
            uiState.hudMode = .autoExpand
            uiState.manualExpanded = true
            config.save()
        } else if config.hudMode == .alwaysExpanded {
            config.hudMode = .autoExpand
            uiState.hudMode = .autoExpand
            uiState.manualExpanded = false
            config.save()
        } else {
            uiState.manualExpanded.toggle()
        }
        syncHudVisibilityAndLayout()
    }

    @objc private func openOpenBotApp() {
        let appURL = URL(fileURLWithPath: "/Applications/OpenBot.app")
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func togglePetVisibility() {
        petVisible.toggle()
        refreshVisibilityForFullscreenState()
    }

    @objc private func selectHudMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = HUDDisplayMode(rawValue: raw) else { return }
        config.hudMode = mode
        uiState.hudMode = mode
        if mode == .compactPill { uiState.manualExpanded = false }
        config.save()
        syncHudVisibilityAndLayout()
    }

    @objc private func selectAgent(_ sender: NSMenuItem) {
        guard let val = sender.representedObject as? String else { return }
        config.pinnedAgentId = (val == "__auto__") ? nil : val
        config.save()
        monitor.targetAgentId = config.pinnedAgentId
    }

    @objc private func selectSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = PetSizePreset(rawValue: raw) else { return }
        config.sizePreset = preset
        config.save()
        uiState.petSize = preset.points
        let side = preset.points + 36
        let oldCenter = NSPoint(x: petPanel.frame.midX, y: petPanel.frame.minY)
        petPanel.setFrame(NSRect(x: oldCenter.x - side * 0.5, y: oldCenter.y, width: side, height: side), display: true)
        clampPetToScreen()
        saveCurrentPosition()
    }

    @objc private func toggleSpeedUnit() {
        config.preferCharsPerSec.toggle()
        uiState.preferCharsPerSec = config.preferCharsPerSec
        config.save()
    }

    @objc private func toggleAlwaysOnTop() {
        config.alwaysOnTop.toggle()
        config.save()
        let lvl: NSWindow.Level = config.alwaysOnTop ? .floating : .normal
        petPanel.level = lvl
        hudPanel.level = lvl
    }

    @objc private func toggleHideInFullscreen() {
        config.hideInFullscreen.toggle()
        config.save()
        refreshVisibilityForFullscreenState()
    }

    @objc private func toggleLaunchAtLogin() {
        PetConfig.toggleLaunchAtLogin()
    }

    // MARK: - Live Terminal Window Actions

    private func setTerminalWindowVisible(_ visible: Bool, activate: Bool = true) {
        terminalVisible = visible
        config.terminalWindowOpen = visible
        config.save()
        monitor.isTerminalWindowVisible = visible

        if visible && !hiddenForFullscreen {
            terminalPanel.level = config.terminalAlwaysOnTop ? .floating : .normal
            if activate {
                NSApp.activate(ignoringOtherApps: true)
                terminalPanel.makeKeyAndOrderFront(nil)
            } else {
                terminalPanel.orderFrontRegardless()
            }
            monitor.pollNow()
        } else {
            terminalPanel.orderOut(nil)
        }
    }

    @objc private func toggleTerminalWindow() {
        setTerminalWindowVisible(!terminalVisible)
    }

    @objc private func toggleTerminalAutoOpen() {
        config.terminalAutoOpen.toggle()
        termState.autoOpenOnCommand = config.terminalAutoOpen
        config.save()
    }

    @objc private func toggleTerminalShowOutput() {
        config.terminalShowOutput.toggle()
        termState.showOutput = config.terminalShowOutput
        config.save()
    }

    @objc private func toggleTerminalAlwaysOnTop() {
        config.terminalAlwaysOnTop.toggle()
        termState.alwaysOnTop = config.terminalAlwaysOnTop
        config.save()
        terminalPanel.level = config.terminalAlwaysOnTop ? .floating : .normal
    }

    @objc private func copyLatestTerminalCommand() {
        guard let latest = monitor.snapshot.terminalCommands.last else { return }
        termState.copyToClipboard(latest.command, label: "已复制最新指令")
        uiState.showWhisper("已经帮你复制最新那条终端指令啦～", duration: 2.6)
    }

    @objc private func clearTerminalDisplay() {
        let snap = monitor.snapshot
        termState.clearCurrent(
            sessionId: snap.externalSessionId,
            latestStepIndex: snap.terminalCommands.last?.stepIndex
        )
    }

    @objc private func resetTerminalWindowFrame() {
        config.terminalX = nil
        config.terminalY = nil
        config.terminalWidth = nil
        config.terminalHeight = nil
        config.save()
        let frame = resolvedTerminalInitialFrame()
        terminalPanel.setFrame(frame, display: true, animate: true)
        if !terminalVisible {
            setTerminalWindowVisible(true)
        }
    }
}
