import Foundation
@testable import GladeCodebook
import Testing

@Suite("CodePalette")
struct CodePaletteTests {
    @Test func hasTwelveHuesInRange() {
        #expect(CodePalette.hues.count == 12)
        #expect(CodePalette.hues.allSatisfy { $0 >= 0 && $0 < 1 })
    }

    @Test func huesAreEvenlySpreadAroundTheWheel() {
        let hues = CodePalette.hues
        var minDistance = 1.0
        for i in hues.indices {
            for j in hues.indices where j > i {
                let d = abs(hues[i] - hues[j])
                minDistance = min(minDistance, min(d, 1 - d))
            }
        }
        #expect(minDistance >= 1.0 / 12 - 0.001)
    }

    @Test func slotIsStableAndInRange() {
        let id = UUID()
        let slot = CodePalette.slot(for: id)
        #expect((0..<12).contains(slot))
        #expect(CodePalette.slot(for: id) == slot)
        #expect(CodePalette.hue(for: id) == CodePalette.hues[slot])
    }

    @Test func everySlotGetsUsed() {
        let slots = Set((0..<1000).map { _ in CodePalette.slot(for: UUID()) })
        #expect(slots == Set(0..<12))
    }
}
