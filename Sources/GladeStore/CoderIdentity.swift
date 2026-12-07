import CloudKit
import Foundation
import Observation

/// The current coder's ID: the CloudKit user record name when an iCloud account
/// is available, else `DeviceSettings.localCoderID`. Coding actions wait until
/// `coderID` is non-nil.
@MainActor
@Observable
public final class CoderIdentity {
    public private(set) var coderID: String?
    public private(set) var isSignedInToICloud = false
    /// Display names for coder IDs (from CKShare participants in Phase 2).
    public private(set) var displayNames: [String: String] = [:]

    public init(fixedID: String) {
        coderID = fixedID
        displayNames[fixedID] = "You"
    }

    public init() {}

    /// Resolves the coder ID. With `containerIdentifier == nil` (no iCloud
    /// configured), uses the local coder ID immediately.
    public func resolve(containerIdentifier: String?, localCoderID: String) async {
        guard let containerIdentifier else {
            set(localCoderID)
            return
        }
        let container = CKContainer(identifier: containerIdentifier)
        do {
            let status = try await container.accountStatus()
            guard status == .available else {
                set(localCoderID)
                return
            }
            let record = try await container.userRecordID()
            isSignedInToICloud = true
            set(record.recordName)
        } catch {
            set(localCoderID)
        }
    }

    public func displayName(for id: String) -> String {
        if id == coderID { return "You" }
        if let n = displayNames[id] { return n }
        return "Coder \(id.suffix(4))"
    }

    public func registerDisplayName(_ name: String, for id: String) {
        displayNames[id] = name
    }

    private func set(_ id: String) {
        coderID = id
        displayNames[id] = "You"
    }
}
