import Foundation

/// Code highlight hues. A code's id hashes to one of twelve evenly spaced
/// hues, ordered so neighboring slots sit far apart on the color wheel.
/// Codes can share a slot; color is never the only cue (names are in the
/// inspector, tooltips, and the VoiceOver rotor).
public enum CodePalette {
    /// Twelve hues in `0..<1`, 1/12 apart, slot `i` at `(i * 5) % 12 / 12`.
    public static let hues: [Double] = (0..<12).map { Double(($0 * 5) % 12) / 12 }

    /// A stable slot for `id`: FNV-1a over its uuidString, mod 12.
    public static func slot(for id: UUID) -> Int {
        var h: UInt64 = 1_469_598_103_934_665_603
        for b in id.uuidString.utf8 { h = (h ^ UInt64(b)) &* 1_099_511_628_211 }
        return Int(h % UInt64(hues.count))
    }

    public static func hue(for id: UUID) -> Double { hues[slot(for: id)] }
}
