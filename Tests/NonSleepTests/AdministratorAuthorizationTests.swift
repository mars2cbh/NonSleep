import XCTest
@testable import NonSleep

@MainActor
private final class FakeAdministratorPromptEnvironment: AdministratorPromptEnvironment {
    var modifiersPressed = false
    var applicationIsActive = false
    var activationSucceeds = true
    var activations = 0
    var pauses = 0
    var onPause: (() throws -> Void)?
    func activate() {
        activations += 1
        applicationIsActive = activationSucceeds
    }
    func pause() async throws {
        pauses += 1
        try onPause?()
    }
}

@MainActor
final class AdministratorAuthorizationTests: XCTestCase {
    func testHotkeyModifiersAreReleasedBeforeForegroundHandoffAndAuthentication() async throws {
        let environment = FakeAdministratorPromptEnvironment()
        environment.modifiersPressed = true
        environment.onPause = {
            XCTAssertEqual(environment.activations, 0, "Do not activate an app while the hotkey is still held")
            if environment.pauses == 3 { environment.modifiersPressed = false }
        }
        var prepared = false
        var executions = 0
        let authorization = AdministratorAuthorization(environment: environment) { executable, arguments, timeout in
            executions += 1
            XCTAssertTrue(prepared, "Transient UI must close before requesting authentication")
            XCTAssertFalse(environment.modifiersPressed)
            XCTAssertTrue(environment.applicationIsActive)
            XCTAssertEqual(environment.activations, 1, "Do not keep reactivating over SecurityAgent")
            XCTAssertEqual(executable, "/usr/bin/osascript")
            XCTAssertEqual(arguments, ["-e", "activate\ndo shell script \"/usr/bin/pmset -a disablesleep 1\" with administrator privileges"])
            XCTAssertEqual(timeout, 120)
            return ""
        }
        authorization.willPresent = { prepared = true }
        try await authorization.run("/usr/bin/pmset -a disablesleep 1")
        XCTAssertEqual(executions, 1)
        XCTAssertEqual(environment.pauses, 3)
        XCTAssertFalse(authorization.isPresenting)
    }

    func testActivationIsConfirmedBeforeStartingScript() async throws {
        let environment = FakeAdministratorPromptEnvironment()
        environment.activationSucceeds = false
        environment.onPause = {
            if environment.pauses == 2 { environment.applicationIsActive = true }
        }
        var executed = false
        let authorization = AdministratorAuthorization(environment: environment) { _, _, _ in
            executed = true
            XCTAssertTrue(environment.applicationIsActive)
            return ""
        }
        try await authorization.run("/usr/bin/true")
        XCTAssertTrue(executed)
        XCTAssertEqual(environment.pauses, 2)
    }

    func testFailedActivationOrHeldKeysNeverStartAnAdministratorCommand() async {
        for heldKeys in [false, true] {
            let environment = FakeAdministratorPromptEnvironment()
            environment.modifiersPressed = heldKeys
            environment.activationSucceeds = false
            let authorization = AdministratorAuthorization(environment: environment) { _, _, _ in
                XCTFail("No privileged command may start before the foreground handoff succeeds")
                return ""
            }
            do {
                try await authorization.run("/usr/bin/true")
                XCTFail("An unsuccessful handoff must fail explicitly")
            } catch { XCTAssertFalse(error.localizedDescription.isEmpty) }
            XCTAssertEqual(environment.activations, heldKeys ? 0 : 1)
            XCTAssertEqual(environment.pauses, heldKeys ? 200 : 40)
            XCTAssertFalse(authorization.isPresenting)
        }
    }

    func testCancellationReleasesPresentationStateWithoutRetrying() async {
        let environment = FakeAdministratorPromptEnvironment()
        var executions = 0
        let authorization = AdministratorAuthorization(environment: environment) { _, _, _ in
            executions += 1
            throw CancellationError()
        }
        do {
            try await authorization.run("/usr/bin/true")
            XCTFail("Cancellation must propagate")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(executions, 1)
        XCTAssertFalse(authorization.isPresenting)
    }

    func testSecondRequestCannotOpenAnotherPromptDuringAuthentication() async throws {
        let environment = FakeAdministratorPromptEnvironment()
        var authorization: AdministratorAuthorization!
        var executions = 0
        authorization = AdministratorAuthorization(environment: environment) { _, _, _ in
            executions += 1
            XCTAssertTrue(authorization.isPresenting)
            do {
                try await authorization.run("/usr/bin/false")
                XCTFail("A second request must not present another dialog")
            } catch { XCTAssertFalse(error.localizedDescription.isEmpty) }
            return ""
        }
        try await authorization.run("/usr/bin/true")
        XCTAssertEqual(executions, 1)
        XCTAssertFalse(authorization.isPresenting)
    }
}
