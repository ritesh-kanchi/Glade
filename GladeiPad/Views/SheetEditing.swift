import SwiftUI

/// Cancel for a sheet that edits something. With unsaved changes it asks
/// first ("Discard Changes?"), anchored on the button; pair it with
/// `.interactiveDismissDisabled(isDirty)` so a swipe can't skip the question.
struct CancelEditingButton: View {
    let isDirty: Bool
    var action: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false

    var body: some View {
        Button("Cancel") {
            if isDirty { confirm = true } else { finish() }
        }
        .confirmationDialog("Discard Changes?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive, action: finish)
            Button("Keep Editing", role: .cancel) {}
        }
    }

    private func finish() {
        if let action { action() } else { dismiss() }
    }
}

extension View {
    /// Grows the tappable area (by `vertical` and `horizontal` points on each
    /// side) without moving anything, so compact chips and swatches still get
    /// a 44 × 44 pt touch target.
    func touchTarget(vertical: CGFloat = 8, horizontal: CGFloat = 0) -> some View {
        padding(.vertical, vertical)
            .padding(.horizontal, horizontal)
            .contentShape(Rectangle())
            .padding(.vertical, -vertical)
            .padding(.horizontal, -horizontal)
    }
}
