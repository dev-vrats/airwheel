import AppKit
import AVFoundation

// MARK: - Translucent Rotating Virtual Steering Wheel Overlay

final class SteeringWheelOverlayView: NSView {
    var snapshot: WheelSnapshot? { didSet { needsDisplay = true } }
    var deadzoneDegrees: Double = 9.0 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let h = bounds.height
        let cx = w * 0.5
        let cy = h * 0.48
        let wheelR = min(w, h) * 0.34

        let angleDeg = snapshot?.angleDegrees ?? 0.0
        let leftPalm = snapshot?.leftPalm
        let rightPalm = snapshot?.rightPalm
        let handsCount = snapshot?.handsDetected ?? 0

        let accent: NSColor
        switch snapshot?.status ?? .noHands {
        case .left, .right: accent = NSColor(srgbRed: 1.0, green: 0.75, blue: 0.08, alpha: 1.0)
        case .brake: accent = NSColor(srgbRed: 1.0, green: 0.30, blue: 0.38, alpha: 1.0)
        case .boost: accent = NSColor(srgbRed: 0.25, green: 0.85, blue: 1.0, alpha: 1.0)
        case .straight: accent = NSColor(srgbRed: 0.05, green: 0.90, blue: 0.65, alpha: 1.0)
        case .noHands: accent = NSColor(white: 1.0, alpha: 0.55)
        }

        // Draw deadzone arc at top of wheel
        let dz = CGFloat(deadzoneDegrees)
        let arcR = wheelR + 12
        let dzArc = NSBezierPath()
        dzArc.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: arcR, startAngle: 90 - dz, endAngle: 90 + dz, clockwise: false)
        dzArc.lineWidth = 4.0
        dzArc.lineCapStyle = .round
        NSColor(srgbRed: 0.1, green: 0.9, blue: 0.65, alpha: 0.65).setStroke()
        dzArc.stroke()

        // Outer steering gauge track
        let trackArc = NSBezierPath()
        trackArc.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: arcR, startAngle: 30, endAngle: 150, clockwise: false)
        trackArc.lineWidth = 1.6
        NSColor(white: 1.0, alpha: 0.35).setStroke()
        trackArc.stroke()

        // Active hand-connection line (exact visual alignment with user's palms!)
        if let lp = leftPalm, let rp = rightPalm {
            let p1 = NSPoint(x: lp.x * w, y: lp.y * h)
            let p2 = NSPoint(x: rp.x * w, y: rp.y * h)
            let line = NSBezierPath()
            line.move(to: p1)
            line.line(to: p2)
            line.lineWidth = 2.4
            line.setLineDash([5, 4], count: 2, phase: 0)
            accent.withAlphaComponent(0.75).setStroke()
            line.stroke()
        }

        // Rotating Steering Wheel graphic
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.translateBy(x: cx, y: cy)
            // Positive angleDeg = clockwise RIGHT turn -> negative radians in AppKit bottom-left
            ctx.rotate(by: CGFloat(-angleDeg * Double.pi / 180.0))

            // Shadow rim for daylight/dark camera visibility
            let rimRect = NSRect(x: -wheelR, y: -wheelR, width: wheelR * 2, height: wheelR * 2)
            let shadowRim = NSBezierPath(ovalIn: rimRect)
            shadowRim.lineWidth = 11.0
            NSColor(white: 0.0, alpha: 0.38).setStroke()
            shadowRim.stroke()

            // Main wheel rim
            let rim = NSBezierPath(ovalIn: rimRect)
            rim.lineWidth = 7.0
            accent.withAlphaComponent(handsCount > 0 ? 0.92 : 0.45).setStroke()
            rim.stroke()

            // Top center racing stripe marker (shows exact wheel rotation!)
            let marker = NSBezierPath(roundedRect: NSRect(x: -4, y: wheelR - 6, width: 8, height: 12), xRadius: 2, yRadius: 2)
            NSColor(srgbRed: 1.0, green: 0.30, blue: 0.38, alpha: 0.95).setFill()
            marker.fill()
            NSColor.white.setStroke()
            marker.lineWidth = 1.2
            marker.stroke()

            // 3 sleek spokes
            let spokePath = NSBezierPath()
            spokePath.lineWidth = 6.0
            spokePath.lineCapStyle = .round
            spokePath.move(to: NSPoint(x: -wheelR + 5, y: 0))
            spokePath.line(to: NSPoint(x: wheelR - 5, y: 0))
            spokePath.move(to: NSPoint(x: 0, y: 0))
            spokePath.line(to: NSPoint(x: 0, y: -wheelR + 5))
            NSColor(white: 1.0, alpha: handsCount > 0 ? 0.85 : 0.4).setStroke()
            spokePath.stroke()

            // Hub circle
            let hub = NSBezierPath(ovalIn: NSRect(x: -16, y: -16, width: 32, height: 32))
            NSColor(srgbRed: 0.12, green: 0.15, blue: 0.22, alpha: 0.86).setFill()
            hub.fill()
            accent.setStroke()
            hub.lineWidth = 2.2
            hub.stroke()

            // Angle degree readout inside hub
            let degText = String(format: "%+.0f°", angleDeg)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold),
                .foregroundColor: NSColor.white,
            ]
            let s = NSAttributedString(string: degText, attributes: attrs)
            let sz = s.size()
            s.draw(at: NSPoint(x: -sz.width / 2, y: -sz.height / 2))

            ctx.restoreGState()
        }

        // Glowing palm grip dots
        for pOpt in [leftPalm, rightPalm] {
            guard let p = pOpt else { continue }
            let pt = NSPoint(x: p.x * w, y: p.y * h)
            let dot = NSBezierPath(ovalIn: NSRect(x: pt.x - 8, y: pt.y - 8, width: 16, height: 16))
            accent.setFill()
            dot.fill()
            NSColor.white.setStroke()
            dot.lineWidth = 2.2
            dot.stroke()
        }

        // Live pedal & key indicator pills along bottom of camera view
        let pills: [(String, Bool, NSColor)] = [
            ("◄", snapshot?.steerLeft ?? false, NSColor(srgbRed: 1.0, green: 0.72, blue: 0.08, alpha: 1)),
            ("GAS", snapshot?.gasDown ?? false, NSColor(srgbRed: 0.05, green: 0.82, blue: 0.56, alpha: 1)),
            ("BRK", snapshot?.brakeDown ?? false, NSColor(srgbRed: 1.0, green: 0.30, blue: 0.38, alpha: 1)),
            ("►", snapshot?.steerRight ?? false, NSColor(srgbRed: 1.0, green: 0.72, blue: 0.08, alpha: 1)),
        ]
        let pillW: CGFloat = 46
        let gap: CGFloat = 6
        let totalW = CGFloat(pills.count) * pillW + CGFloat(pills.count - 1) * gap
        var px = (w - totalW) / 2
        let py: CGFloat = 10
        for (lbl, active, col) in pills {
            let r = NSRect(x: px, y: py, width: pillW, height: 18)
            let bp = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
            (active ? col : NSColor(white: 0.0, alpha: 0.42)).setFill()
            bp.fill()
            NSColor(white: 1.0, alpha: active ? 0.9 : 0.35).setStroke()
            bp.lineWidth = 1.0
            bp.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9.5, weight: .heavy),
                .foregroundColor: active ? NSColor(white: 0.08, alpha: 1) : NSColor(white: 1.0, alpha: 0.85),
            ]
            let s = NSAttributedString(string: lbl, attributes: attrs)
            let sz = s.size()
            s.draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2 + 0.5))
            px += pillW + gap
        }
    }
}

// MARK: - Bright Frosted Floating Steering Wheel HUD

final class WheelHUDPanel: NSPanel {
    private let effectView = NSVisualEffectView()
    private let previewContainer = NSView()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    let wheelOverlay = SteeringWheelOverlayView()

    private let statusBadge = NSView()
    private let statusLabel = NSTextField(labelWithString: "NO HANDS")
    private let fpsLabel = NSTextField(labelWithString: "-- FPS")
    private let accessButton = NSButton(title: "⚠ Allow Accessibility (for steering)", target: nil, action: nil)
    private let camPermButton = NSButton(title: "Enable Camera", target: nil, action: nil)

    let driveButton = NSButton(title: "Drive ON", target: nil, action: nil)
    let schemeButton = NSButton(title: "ARROWS", target: nil, action: nil)
    let gasButton = NSButton(title: "Auto-Gas", target: nil, action: nil)
    let zeroButton = NSButton(title: "Zero", target: nil, action: nil)
    let camButton = NSButton(title: "Cam", target: nil, action: nil)
    let modeButton = NSButton(title: "AUTO", target: nil, action: nil)
    let closeButton = NSButton(title: "✕", target: nil, action: nil)

    let deadzoneSlider = NSSlider(value: 9.0, minValue: 4.0, maxValue: 22.0, target: nil, action: nil)
    let stabilitySlider = NSSlider(value: 0.65, minValue: 0.0, maxValue: 1.0, target: nil, action: nil)

    var onToggleDrive: (() -> Void)?
    var onToggleScheme: (() -> Void)?
    var onToggleGas: (() -> Void)?
    var onZero: (() -> Void)?
    var onSwitchCam: (() -> Void)?
    var onToggleMode: (() -> Void)?
    var onClose: (() -> Void)?
    var onDeadzoneChanged: ((Double) -> Void)?
    var onStabilityChanged: ((Double) -> Void)?
    var onRequestAccess: (() -> Void)?
    var onRequestCam: (() -> Void)?

    private var dragStartScreen: NSPoint = .zero
    private var windowStartOrigin: NSPoint = .zero

    init(session: AVCaptureSession) {
        let size = NSSize(width: 404, height: 416)
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false

        setupUI(size: size, session: session)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private func setupUI(size: NSSize, session: AVCaptureSession) {
        effectView.frame = NSRect(origin: .zero, size: size)
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.appearance = NSAppearance(named: .aqua)
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 16
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1.0
        effectView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.72).cgColor
        contentView = effectView

        // Header
        let titleLabel = NSTextField(labelWithString: "AIRWHEEL")
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .heavy)
        titleLabel.textColor = NSColor(srgbRed: 0.10, green: 0.13, blue: 0.22, alpha: 1.0)
        titleLabel.frame = NSRect(x: 14, y: size.height - 27, width: 82, height: 18)
        effectView.addSubview(titleLabel)

        statusBadge.frame = NSRect(x: 94, y: size.height - 27, width: 100, height: 19)
        statusBadge.wantsLayer = true
        statusBadge.layer?.cornerRadius = 9
        statusBadge.layer?.backgroundColor = NSColor(srgbRed: 0.35, green: 0.4, blue: 0.5, alpha: 0.9).cgColor
        effectView.addSubview(statusBadge)

        statusLabel.font = NSFont.monospacedSystemFont(ofSize: 10.0, weight: .bold)
        statusLabel.textColor = .white
        statusLabel.alignment = .center
        statusLabel.frame = NSRect(x: 2, y: 2.5, width: 96, height: 14)
        statusBadge.addSubview(statusLabel)

        fpsLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .semibold)
        fpsLabel.textColor = NSColor(srgbRed: 0.28, green: 0.32, blue: 0.4, alpha: 0.9)
        fpsLabel.alignment = .right
        fpsLabel.frame = NSRect(x: size.width - 88, y: size.height - 26, width: 52, height: 16)
        effectView.addSubview(fpsLabel)

        closeButton.frame = NSRect(x: size.width - 30, y: size.height - 28, width: 22, height: 22)
        closeButton.bezelStyle = .inline
        closeButton.isBordered = false
        closeButton.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        effectView.addSubview(closeButton)

        // Exact 4:3 mirrored webcam view (380 x 285)
        previewContainer.frame = NSRect(x: 12, y: 94, width: 380, height: 285)
        previewContainer.wantsLayer = true
        previewContainer.layer?.cornerRadius = 12
        previewContainer.layer?.masksToBounds = true
        previewContainer.layer?.backgroundColor = NSColor(srgbRed: 0.14, green: 0.16, blue: 0.24, alpha: 1.0).cgColor
        effectView.addSubview(previewContainer)

        let pLayer = AVCaptureVideoPreviewLayer(session: session)
        pLayer.frame = previewContainer.bounds
        pLayer.videoGravity = .resizeAspectFill
        if let conn = pLayer.connection, conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = true
        } else {
            pLayer.transform = CATransform3DMakeScale(-1, 1, 1)
        }
        previewContainer.layer?.addSublayer(pLayer)
        self.previewLayer = pLayer

        wheelOverlay.frame = previewContainer.bounds
        previewContainer.addSubview(wheelOverlay)

        accessButton.frame = NSRect(x: 68, y: 38, width: 244, height: 28)
        accessButton.bezelStyle = .rounded
        accessButton.contentTintColor = .systemRed
        accessButton.font = NSFont.systemFont(ofSize: 11.5, weight: .bold)
        accessButton.target = self
        accessButton.action = #selector(accessTapped)
        accessButton.isHidden = true
        previewContainer.addSubview(accessButton)

        camPermButton.frame = NSRect(x: 100, y: 130, width: 180, height: 30)
        camPermButton.bezelStyle = .rounded
        camPermButton.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        camPermButton.target = self
        camPermButton.action = #selector(camPermTapped)
        camPermButton.isHidden = true
        previewContainer.addSubview(camPermButton)

        // Controls row 1
        let y1: CGFloat = 60
        pill(driveButton, frame: NSRect(x: 12, y: y1, width: 78, height: 25), action: #selector(driveTapped))
        pill(schemeButton, frame: NSRect(x: 94, y: y1, width: 68, height: 25), action: #selector(schemeTapped))
        pill(gasButton, frame: NSRect(x: 166, y: y1, width: 74, height: 25), action: #selector(gasTapped))
        pill(modeButton, frame: NSRect(x: 244, y: y1, width: 58, height: 25), action: #selector(modeTapped))
        pill(zeroButton, frame: NSRect(x: 306, y: y1, width: 42, height: 25), action: #selector(zeroTapped))
        pill(camButton, frame: NSRect(x: 352, y: y1, width: 40, height: 25), action: #selector(camTapped))

        // Slider 1: Deadzone (keeps straight roads rock-solid!)
        let dzLbl = NSTextField(labelWithString: "DEADZONE")
        dzLbl.font = NSFont.systemFont(ofSize: 9.5, weight: .bold)
        dzLbl.textColor = NSColor(srgbRed: 0.25, green: 0.28, blue: 0.36, alpha: 0.9)
        dzLbl.frame = NSRect(x: 14, y: 34, width: 64, height: 14)
        effectView.addSubview(dzLbl)

        deadzoneSlider.frame = NSRect(x: 80, y: 32, width: 310, height: 18)
        deadzoneSlider.controlSize = .small
        deadzoneSlider.target = self
        deadzoneSlider.action = #selector(dzChanged)
        effectView.addSubview(deadzoneSlider)

        // Slider 2: Stability (anti-wobble smoothing!)
        let stLbl = NSTextField(labelWithString: "STABILITY")
        stLbl.font = NSFont.systemFont(ofSize: 9.5, weight: .bold)
        stLbl.textColor = NSColor(srgbRed: 0.25, green: 0.28, blue: 0.36, alpha: 0.9)
        stLbl.frame = NSRect(x: 14, y: 11, width: 64, height: 14)
        effectView.addSubview(stLbl)

        stabilitySlider.frame = NSRect(x: 80, y: 9, width: 310, height: 18)
        stabilitySlider.controlSize = .small
        stabilitySlider.target = self
        stabilitySlider.action = #selector(stChanged)
        effectView.addSubview(stabilitySlider)
    }

    private func pill(_ b: NSButton, frame: NSRect, action: Selector) {
        b.frame = frame
        b.bezelStyle = .recessed
        b.isBordered = true
        b.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        b.target = self
        b.action = action
        effectView.addSubview(b)
    }

    func ensurePreviewMirrored() {
        if let conn = previewLayer?.connection, conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = true
        }
    }

    func update(snapshot: WheelSnapshot, driveEnabled: Bool, hasAccessibility: Bool, cameraAuthorized: Bool, deadzone: Double) {
        wheelOverlay.deadzoneDegrees = deadzone
        wheelOverlay.snapshot = snapshot
        fpsLabel.stringValue = "\(Int(round(snapshot.fps))) FPS"

        let color: NSColor
        if !hasAccessibility {
            statusLabel.stringValue = "NO ACCESS"
            color = NSColor(srgbRed: 0.90, green: 0.22, blue: 0.28, alpha: 0.98)
        } else if !driveEnabled {
            statusLabel.stringValue = "PAUSED"
            color = NSColor(srgbRed: 0.45, green: 0.48, blue: 0.56, alpha: 0.92)
        } else {
            statusLabel.stringValue = snapshot.status.rawValue
            switch snapshot.status {
            case .straight: color = NSColor(srgbRed: 0.0, green: 0.68, blue: 0.50, alpha: 0.95)
            case .left, .right: color = NSColor(srgbRed: 0.95, green: 0.58, blue: 0.0, alpha: 0.98)
            case .brake: color = NSColor(srgbRed: 0.92, green: 0.24, blue: 0.36, alpha: 0.98)
            case .boost: color = NSColor(srgbRed: 0.08, green: 0.62, blue: 0.95, alpha: 0.98)
            case .noHands: color = NSColor(srgbRed: 0.38, green: 0.42, blue: 0.50, alpha: 0.88)
            }
        }
        statusBadge.layer?.backgroundColor = color.cgColor

        driveButton.title = driveEnabled ? "Drive ON" : "Drive OFF"
        accessButton.isHidden = hasAccessibility
        camPermButton.isHidden = cameraAuthorized
    }

    override func mouseDown(with event: NSEvent) {
        dragStartScreen = NSEvent.mouseLocation
        windowStartOrigin = frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        let cur = NSEvent.mouseLocation
        setFrameOrigin(NSPoint(
            x: windowStartOrigin.x + (cur.x - dragStartScreen.x),
            y: windowStartOrigin.y + (cur.y - dragStartScreen.y)
        ))
    }

    @objc private func driveTapped() { onToggleDrive?() }
    @objc private func schemeTapped() { onToggleScheme?() }
    @objc private func gasTapped() { onToggleGas?() }
    @objc private func zeroTapped() { onZero?() }
    @objc private func camTapped() { onSwitchCam?() }
    @objc private func modeTapped() { onToggleMode?() }
    @objc private func closeTapped() { onClose?() }
    @objc private func dzChanged() { onDeadzoneChanged?(deadzoneSlider.doubleValue) }
    @objc private func stChanged() { onStabilityChanged?(stabilitySlider.doubleValue) }
    @objc private func accessTapped() { onRequestAccess?() }
    @objc private func camPermTapped() { onRequestCam?() }
}
