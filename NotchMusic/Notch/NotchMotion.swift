import SwiftUI

/// Springs of the notch shape.
enum NotchMotion {
    static let grow = Spring(response: 0.35, dampingRatio: 0.82)
    /// Critically damped: a bounce would lift the bottom edge above the notch for a moment.
    static let shrink = Spring(response: 0.35, dampingRatio: 1)

    static func animation(growing: Bool) -> Animation {
        .spring(growing ? grow : shrink)
    }
}
