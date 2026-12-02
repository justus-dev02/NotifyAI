//
//  AsyncActionModel.swift
//  NotifyAI
//

import Foundation
import Observation

/// View state of one action the user starts and that can fail: whether it runs and what went
/// wrong. Sheets, rows and buttons keep one of these instead of a busy flag, an error string
/// and a `do`/`catch` of their own, so a running action disables its button, a second request
/// is ignored and the failure is shown the same way everywhere.
@MainActor
@Observable
final class AsyncActionModel {
    private(set) var isRunning = false
    /// The message of the last failure, shown until the user dismisses it. A new run clears it.
    var errorMessage: String?

    /// Runs the action unless one is running.
    /// - Returns: Whether the action ran and finished without an error.
    @discardableResult
    func run(_ action: () async throws -> Void) async -> Bool {
        guard !isRunning else { return false }
        isRunning = true
        errorMessage = nil
        defer { isRunning = false }
        do {
            try await action()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
