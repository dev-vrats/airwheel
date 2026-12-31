import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum KeyScheme: String {
    case wasd = "WASD"
    case arrows = "ARROWS"

    var left: CGKeyCode { self == .wasd ? CGKeyCode(kVK_ANSI_A) : CGKeyCode(kVK_LeftArrow) }
    var right: CGKeyCode { self == .wasd ? CGKeyCode(kVK_ANSI_D) : CGKeyCode(kVK_RightArrow) }
    var gas: CGKeyCode { self == .wasd ? CGKeyCode(kVK_ANSI_W) : CGKeyCode(kVK_UpArrow) }
    var brake: CGKeyCode { self == .wasd ? CGKeyCode(kVK_ANSI_S) : CGKeyCode(kVK_DownArrow) }
    var boost: CGKeyCode { CGKeyCode(kVK_Space) }
}

/// Safe key-state driver: sends clean down/up transitions only (zero key spam / zero stuck keys).
final class KeyDriver {
    private let source = CGEventSource(stateID: .hidSystemState)
    private var heldKeys = Set<CGKeyCode>()
    var scheme: KeyScheme = .arrows {
        didSet {
            if oldValue != scheme {
                releaseAll()
            }
        }
    }

    static var hasAccessibility: Bool {
        AXIsProcessTrusted()
    }

    static func promptAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openCameraSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    func apply(steerLeft: Bool, steerRight: Bool, gas: Bool, brake: Bool, boost: Bool) {
        guard Self.hasAccessibility else {
            releaseAll()
            return
        }
        setKey(scheme.left, down: steerLeft)
        setKey(scheme.right, down: steerRight)
        setKey(scheme.gas, down: gas)
        setKey(scheme.brake, down: brake)
        setKey(scheme.boost, down: boost)
    }

    func releaseAll() {
        let keys = Array(heldKeys)
        heldKeys.removeAll()
        for code in keys {
            post(keyCode: code, down: false)
        }
    }

    private func setKey(_ code: CGKeyCode, down: Bool) {
        if down && !heldKeys.contains(code) {
            heldKeys.insert(code)
            post(keyCode: code, down: true)
        } else if !down && heldKeys.contains(code) {
            heldKeys.remove(code)
            post(keyCode: code, down: false)
        }
    }

    private func post(keyCode: CGKeyCode, down: Bool) {
        guard let ev = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { return }
        ev.post(tap: .cghidEventTap)
    }

    deinit {
        releaseAll()
    }
}
