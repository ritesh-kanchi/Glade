import UIKit

/// The device's name for user-visible text, since the same sources build the
/// iPad and iPhone apps: "this iPad" / "this iPhone".
enum DeviceNoun {
    @MainActor static var name: String { UIDevice.current.userInterfaceIdiom == .phone ? "iPhone" : "iPad" }
    @MainActor static var this: String { "this \(name)" }
}
