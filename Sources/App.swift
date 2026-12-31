import AppKit

final class AirWheelAppDelegate: NSObject, NSApplicationDelegate, WheelTrackerDelegate {
    private let tracker = WheelTracker()
    private let keyDriver = KeyDriver()
    private var hud: WheelHUDPanel!
    private var statusItem: NSStatusItem!
    private let statusMenu = NSMenu()
    private var pollTimer: Timer?

    private var driveEnabled = true
    private var cameraAuthorized = false
    private var lastSnapshot = WheelSnapshot(
        angleDegrees: 0, rawAngleDegrees: 0, handsDetected: 0,
        leftPalm: nil, rightPalm: nil, wheelCenter: CGPoint(x: 0.5, y: 0.5),
        status: .noHands, steerLeft: false, steerRight: false,
        gasDown: false, brakeDown: false, boostDown: false, fps: 0
    )

    private let defaults = UserDefaults.standard

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        if let rawScheme = defaults.string(forKey: "wheelScheme"),
           let sc = KeyScheme(rawValue: rawScheme) {
            keyDriver.scheme = sc
        }
        if defaults.object(forKey: "wheelDeadzone") != nil {
            tracker.deadzoneDegrees = defaults.double(forKey: "wheelDeadzone")
        }
        if defaults.object(forKey: "wheelStability") != nil {
            tracker.stabilityLevel = defaults.double(forKey: "wheelStability")
        }
        if defaults.object(forKey: "wheelAutoGas") != nil {
            tracker.autoGas = defaults.bool(forKey: "wheelAutoGas")
        }

        tracker.delegate = self

        hud = WheelHUDPanel(session: tracker.session)
        hud.deadzoneSlider.doubleValue = tracker.deadzoneDegrees
        hud.stabilitySlider.doubleValue = tracker.stabilityLevel
        hud.schemeButton.title = keyDriver.scheme.rawValue
        hud.gasButton.title = tracker.autoGas ? "Gas: AUTO" : "Gas: OFF"
        hud.modeButton.title = tracker.steerMode.rawValue

        hud.onToggleDrive = { [weak self] in self?.toggleDrive() }
        hud.onToggleScheme = { [weak self] in self?.toggleScheme() }
        hud.onToggleGas = { [weak self] in self?.toggleGas() }
        hud.onZero = { [weak self] in self?.tracker.calibrateZero() }
        hud.onSwitchCam = { [weak self] in self?.switchCam() }
        hud.onToggleMode = { [weak self] in self?.toggleMode() }
        hud.onClose = { [weak self] in
            self?.keyDriver.releaseAll()
            self?.hud.orderOut(nil)
        }
        hud.onDeadzoneChanged = { [weak self] v in
            self?.tracker.deadzoneDegrees = v
            self?.defaults.set(v, forKey: "wheelDeadzone")
        }
        hud.onStabilityChanged = { [weak self] v in
            self?.tracker.stabilityLevel = v
            self?.defaults.set(v, forKey: "wheelStability")
        }
        hud.onRequestAccess = { KeyDriver.openAccessibilitySettings() }
        hud.onRequestCam = { [weak self] in
            KeyDriver.openCameraSettings()
            self?.tracker.start()
        }

        if let visible = NSScreen.main?.visibleFrame ?? NSScreen.screens.first?.visibleFrame {
            // Place nicely in bottom-right so Safari racing game center stays clear!
            hud.setFrameOrigin(NSPoint(
                x: visible.maxX - hud.frame.width - 18,
                y: visible.minY + 18
            ))
        }

        setupMenuBar()
        hud.orderFrontRegardless()

        if !KeyDriver.hasAccessibility {
            KeyDriver.promptAccessibility()
        }
        tracker.start()

        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.hud.ensurePreviewMirrored()
            self.hud.update(
                snapshot: self.lastSnapshot,
                driveEnabled: self.driveEnabled,
                hasAccessibility: KeyDriver.hasAccessibility,
                cameraAuthorized: self.cameraAuthorized,
                deadzone: self.tracker.deadzoneDegrees
            )
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        keyDriver.releaseAll()
        tracker.stop()
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = statusItem.button {
            btn.image = NSImage(systemSymbolName: "steeringwheel", accessibilityDescription: "AirWheel")
                ?? NSImage(systemSymbolName: "car.fill", accessibilityDescription: "AirWheel")
            btn.image?.isTemplate = true
            btn.toolTip = "AirWheel — Virtual Steering Wheel"
        }
        rebuildMenu()
        statusItem.menu = statusMenu
    }

    private func rebuildMenu() {
        statusMenu.removeAllItems()
        let h = NSMenuItem(title: "AirWheel — Racing Steering", action: nil, keyEquivalent: "")
        h.isEnabled = false
        statusMenu.addItem(h)
        statusMenu.addItem(.separator())

        let showItem = NSMenuItem(title: "Show Steering HUD", action: #selector(showHUD), keyEquivalent: "s")
        showItem.target = self
        statusMenu.addItem(showItem)

        let driveItem = NSMenuItem(title: driveEnabled ? "Pause Driving" : "Resume Driving", action: #selector(toggleDrive), keyEquivalent: "d")
        driveItem.target = self
        statusMenu.addItem(driveItem)

        let schemeItem = NSMenuItem(title: "Keys: \(keyDriver.scheme.rawValue) (switch)", action: #selector(toggleScheme), keyEquivalent: "k")
        schemeItem.target = self
        statusMenu.addItem(schemeItem)

        let gasItem = NSMenuItem(title: tracker.autoGas ? "Disable Auto-Gas" : "Enable Auto-Gas", action: #selector(toggleGas), keyEquivalent: "g")
        gasItem.target = self
        statusMenu.addItem(gasItem)

        let zeroItem = NSMenuItem(title: "Recenter Wheel (Zero)", action: #selector(calibrate), keyEquivalent: "z")
        zeroItem.target = self
        statusMenu.addItem(zeroItem)

        statusMenu.addItem(.separator())
        let q = NSMenuItem(title: "Quit AirWheel", action: #selector(quit), keyEquivalent: "q")
        q.target = self
        statusMenu.addItem(q)
    }

    @objc private func showHUD() { hud.orderFrontRegardless() }

    @objc private func toggleDrive() {
        driveEnabled.toggle()
        if !driveEnabled { keyDriver.releaseAll() }
        hud.update(
            snapshot: lastSnapshot,
            driveEnabled: driveEnabled,
            hasAccessibility: KeyDriver.hasAccessibility,
            cameraAuthorized: cameraAuthorized,
            deadzone: tracker.deadzoneDegrees
        )
        rebuildMenu()
    }

    @objc private func toggleScheme() {
        keyDriver.scheme = (keyDriver.scheme == .arrows) ? .wasd : .arrows
        hud.schemeButton.title = keyDriver.scheme.rawValue
        defaults.set(keyDriver.scheme.rawValue, forKey: "wheelScheme")
        rebuildMenu()
    }

    @objc private func toggleGas() {
        tracker.autoGas.toggle()
        hud.gasButton.title = tracker.autoGas ? "Gas: AUTO" : "Gas: OFF"
        defaults.set(tracker.autoGas, forKey: "wheelAutoGas")
        rebuildMenu()
    }

    @objc private func calibrate() { tracker.calibrateZero() }

    private func toggleMode() {
        switch tracker.steerMode {
        case .auto: tracker.steerMode = .twoHand
        case .twoHand: tracker.steerMode = .oneHand
        case .oneHand: tracker.steerMode = .auto
        }
        hud.modeButton.title = tracker.steerMode.rawValue
    }

    private func switchCam() {
        tracker.refreshDevices()
        let devs = tracker.availableDevices
        guard devs.count > 1 else { return }
        let idx = devs.firstIndex(where: { $0.uniqueID == tracker.currentDeviceID }) ?? 0
        tracker.switchDevice(to: devs[(idx + 1) % devs.count].uniqueID)
    }

    @objc private func quit() {
        keyDriver.releaseAll()
        NSApp.terminate(nil)
    }

    // MARK: - WheelTrackerDelegate

    func wheelTracker(_ tracker: WheelTracker, didUpdate snapshot: WheelSnapshot) {
        lastSnapshot = snapshot
        hud.update(
            snapshot: snapshot,
            driveEnabled: driveEnabled,
            hasAccessibility: KeyDriver.hasAccessibility,
            cameraAuthorized: cameraAuthorized,
            deadzone: tracker.deadzoneDegrees
        )

        if driveEnabled && snapshot.handsDetected > 0 {
            keyDriver.apply(
                steerLeft: snapshot.steerLeft,
                steerRight: snapshot.steerRight,
                gas: snapshot.gasDown,
                brake: snapshot.brakeDown,
                boost: snapshot.boostDown
            )
        } else if driveEnabled && (snapshot.steerLeft || snapshot.steerRight) && snapshot.status != .noHands {
            // Brief dropout hold keeps car steady mid-corner
            keyDriver.apply(
                steerLeft: snapshot.steerLeft,
                steerRight: snapshot.steerRight,
                gas: snapshot.gasDown,
                brake: false,
                boost: false
            )
        } else {
            keyDriver.releaseAll()
        }
    }

    func wheelTracker(_ tracker: WheelTracker, cameraStatusChanged authorized: Bool) {
        cameraAuthorized = authorized
        hud.ensurePreviewMirrored()
        hud.update(
            snapshot: lastSnapshot,
            driveEnabled: driveEnabled,
            hasAccessibility: KeyDriver.hasAccessibility,
            cameraAuthorized: authorized,
            deadzone: tracker.deadzoneDegrees
        )
    }
}

@main
struct AirWheelMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AirWheelAppDelegate()
        app.delegate = delegate
        app.run()
    }
}
