import Foundation

/// Harmonic spring damper parameterized by natural frequency (Hz) and damping ratio (zeta).
struct SpringDamper {
    let k: Double
    let c: Double

    init(frequencyHz: Double, dampingRatio: Double) {
        let omega = 2.0 * Double.pi * frequencyHz
        self.k = omega * omega
        self.c = 2.0 * dampingRatio * omega
    }

    @discardableResult
    func step(position: inout Double, velocity: inout Double, target: Double, dt: Double, threshold: Double = 0.05) -> Bool {
        let clampedDt = max(0.0, min(0.08, dt))
        guard clampedDt > 0 else {
            return abs(position - target) < threshold && abs(velocity) < threshold
        }

        // Substep high-frequency springs (e.g. 5.5 Hz caret at 30fps) so explicit Euler stays unconditionally stable.
        let substeps = max(1, min(20, Int(ceil(clampedDt / 0.004))))
        let h = clampedDt / Double(substeps)
        for _ in 0..<substeps {
            let displacement = position - target
            let force = (-k * displacement) - (c * velocity)
            velocity += force * h
            position += velocity * h
        }

        if abs(position - target) < threshold && abs(velocity) < threshold {
            position = target
            velocity = 0.0
            return true
        }
        return false
    }

    static let lineFluid = SpringDamper(frequencyHz: 1.65, dampingRatio: 0.88)
    static let lineSnappy = SpringDamper(frequencyHz: 2.35, dampingRatio: 0.72)
    static let wordYFluid = SpringDamper(frequencyHz: 1.35, dampingRatio: 0.72)
    static let wordYSnappy = SpringDamper(frequencyHz: 2.10, dampingRatio: 0.70)
    static let wordScaleFluid = SpringDamper(frequencyHz: 1.45, dampingRatio: 0.68)
    static let wordScaleSnappy = SpringDamper(frequencyHz: 2.20, dampingRatio: 0.65)
    static let glowDecayFluid = SpringDamper(frequencyHz: 1.15, dampingRatio: 0.95)
    static let glowDecaySnappy = SpringDamper(frequencyHz: 1.80, dampingRatio: 0.90)
}
