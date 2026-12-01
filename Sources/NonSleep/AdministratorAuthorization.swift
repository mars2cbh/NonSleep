import AppKit
import NonSleepCore

@MainActor
protocol AdministratorPromptEnvironment {
    var modifiersPressed: Bool { get }
    var applicationIsActive: Bool { get }
    func activate()
    func pause() async throws
}

@MainActor
private struct NativeAdministratorPromptEnvironment: AdministratorPromptEnvironment {
    var modifiersPressed: Bool {
        !NSEvent.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
    }
    var applicationIsActive: Bool { NSApp.isActive }
    func activate() { NSApp.activate(ignoringOtherApps: true) }
    func pause() async throws { try await Task.sleep(for: .milliseconds(25)) }
}

/// One foreground handoff for every password-based power operation. Never
/// reactivate NonSleep after launching osascript: SecurityAgent owns focus then.
@MainActor
final class AdministratorAuthorization {
    static let shared = AdministratorAuthorization()
    private(set) var isPresenting = false
    var willPresent: (() -> Void)?
    private let environment: any AdministratorPromptEnvironment
    private let execute: (String, [String], TimeInterval) async throws -> String

    init(environment: (any AdministratorPromptEnvironment)? = nil,
         execute: @escaping (String, [String], TimeInterval) async throws -> String = {
             try await Commands.checked($0, $1, timeout: $2)
         }) {
        self.environment = environment ?? NativeAdministratorPromptEnvironment()
        self.execute = execute
    }

    func run(_ command: String) async throws {
        guard !isPresenting else {
            throw AppError.message(L10n.tr("An administrator authentication request is already open. Complete or cancel it first."))
        }
        isPresenting = true
        defer { isPresenting = false }
        // Close transient UI before activation; its delayed closing must not
        // race the authorization dialog. Callers suppress new UI until done.
        willPresent?()

        // Global hotkeys arrive on key-down, often with Command/Option/Control
        // still held. Do not open a secure input dialog in that key sequence.
        try await waitUntil({ !environment.modifiersPressed }, attempts: 200,
                            message: L10n.tr("Release the shortcut keys, then try again. No administrator action was started."))
        environment.activate()
        try await waitUntil({ environment.applicationIsActive }, attempts: 40,
                            message: L10n.tr("NonSleep could not come to the foreground. Click its menu bar icon and try again."))
        try Task.checkCancellation()
        // Activate the script host as well as its responsible app. This avoids
        // a background osascript presenting an authorization dialog behind the
        // app that owned focus when a global hotkey was pressed.
        let script = "activate\ndo shell script \(PowerSettings.appleScriptString(command)) with administrator privileges"
        _ = try await execute("/usr/bin/osascript", ["-e", script], 120)
    }

    private func waitUntil(_ condition: () -> Bool, attempts: Int, message: String) async throws {
        for _ in 0..<attempts {
            try Task.checkCancellation()
            if condition() { return }
            try await environment.pause()
        }
        guard condition() else { throw AppError.message(message) }
    }
}
