import Foundation

/// Rejects single-frame Vision spike glitches before smoothing.
struct Median3Filter {
    private var a: Double?
    private var b: Double?
    private var c: Double?

    mutating func reset() {
        a = nil; b = nil; c = nil
    }

    mutating func push(_ value: Double) -> Double {
        a = b
        b = c
        c = value
        guard let v1 = a, let v2 = b, let v3 = c else { return value }
        if (v1 <= v2 && v2 <= v3) || (v3 <= v2 && v2 <= v1) { return v2 }
        if (v2 <= v1 && v1 <= v3) || (v3 <= v1 && v1 <= v2) { return v1 }
        return v3
    }
}

/// Adaptive One-Euro Filter tuned for smooth, wobble-free steering angles.
final class OneEuroAngleFilter {
    var minCutoff: Double
    var beta: Double
    private let dCutoff: Double

    private var xPrev: Double?
    private var dxPrev: Double = 0.0
    private var tPrev: Double?

    init(minCutoff: Double = 0.85, beta: Double = 0.018, dCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
    }

    func reset() {
        xPrev = nil
        dxPrev = 0.0
        tPrev = nil
    }

    func filter(value: Double, timestamp: Double) -> Double {
        guard let prevX = xPrev, let prevT = tPrev else {
            xPrev = value
            tPrev = timestamp
            dxPrev = 0.0
            return value
        }
        let dt = max(1.0 / 240.0, timestamp - prevT)
        let dx = (value - prevX) / dt
        let aD = alpha(dt: dt, cutoff: dCutoff)
        let dxHat = aD * dx + (1.0 - aD) * dxPrev

        let cutoff = minCutoff + beta * abs(dxHat)
        let a = alpha(dt: dt, cutoff: cutoff)
        let xHat = a * value + (1.0 - a) * prevX

        xPrev = xHat
        dxPrev = dxHat
        tPrev = timestamp
        return xHat
    }

    private func alpha(dt: Double, cutoff: Double) -> Double {
        let r = 2.0 * Double.pi * cutoff * dt
        return r / (r + 1.0)
    }
}
