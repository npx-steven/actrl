import Foundation
import Testing
@testable import ACControl

/// Runs small shell scripts in place of the Python helper.
struct HelperClientTests {
    private final class Events { var all: [DeviceEvent] = [] }

    private func client(
        _ script: String, retry: Duration = .seconds(30), silence: Duration = .seconds(60)
    ) throws -> (HelperClient, Events) {
        let file = FileManager.default.temporaryDirectory.appending(path: "helper-\(UUID().uuidString)")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        let client = HelperClient(program: file, retryDelays: [retry], silenceLimit: silence)
        let events = Events()
        client.onEvent = { events.all.append($0) }
        return (client, events)
    }

    @Test func readsUpdatesInOrderEvenInPieces() async throws {
        let (client, events) = try client(#"""
        printf '{"connection": "conn'; sleep 0.05; printf 'ecting"}\n{"account": null}\n'
        echo 'not json'; echo '{"connection": "connected"}'; cat > /dev/null
        """#)
        client.start()
        await eventually { events.all.count == 3 }
        #expect(events.all == [.connection(.connecting), .account(nil), .connection(.connected)])
        client.stop()
    }

    @Test func matchesRepliesToCommands() async throws {
        // Answers the first two commands in reverse order
        let (client, _) = try client(#"""
        read a; read b
        echo '{"id": 2, "ok": true}'; echo '{"id": 1, "ok": false, "code": "acOffline", "error": "Details"}'; cat > /dev/null
        """#)
        client.start()
        let first = Task { try await client.send(.set(Changes(on: true))) }
        let second = Task { try await client.send(.reconnect) }
        try await second.value
        await #expect(throws: DeviceError(reason: .acOffline, details: "Details")) { try await first.value }
        client.stop()
    }

    @Test func aStoppedHelperFailsItsCommandsAndStartsAgain() async throws {
        let (client, events) = try client(#"echo '{"connection": "connected"}'; read line"#, retry: .milliseconds(50))
        client.start()
        await eventually { events.all == [.connection(.connected)] }
        await #expect(throws: DeviceError(reason: .stopped)) { try await client.send(.reconnect) }
        await eventually { events.all == [.connection(.connected), .connection(.connecting), .connection(.connected)] }
        client.stop()
    }

    @Test func aHelperThatStopsAnsweringIsReplaced() async throws {
        // Reads the command but never answers, and ignores being asked to end
        let (client, events) = try client(
            #"trap '' TERM; echo '{"connection": "connected"}'; read line; while true; do sleep 1; done"#,
            retry: .milliseconds(50), silence: .milliseconds(300)
        )
        client.start()
        await eventually { events.all == [.connection(.connected)] }
        await #expect(throws: DeviceError(reason: .stopped)) { try await client.send(.set(Changes(on: true))) }
        await eventually { events.all == [.connection(.connected), .connection(.connecting), .connection(.connected)] }
        client.stop()
    }

    @Test func aHelperThatStillTalksIsLeftAlone() async throws {
        let (client, events) = try client(
            #"""
            read line; for i in 1 2 3 4 5 6; do sleep 0.1; echo '{"account": null}'; done
            echo '{"id": 1, "ok": true}'; cat > /dev/null
            """#,
            silence: .milliseconds(400)
        )
        client.start()
        try await client.send(.reconnect)
        await wait(500)  // Nobody waits for an answer now, so silence is fine.
        #expect(events.all == Array(repeating: .account(nil), count: 6))
        client.stop()
    }

    /// The user may be looking for the code, or reading a question from the Keychain.
    @Test(arguments: [
        Command.login(email: "", password: "", region: "US"), .loginCode("123456"), .logout,
    ])
    func whatWaitsForTheUserHasNoLimit(command: Command) async throws {
        let (client, events) = try client(
            #"read line; sleep 0.5; echo '{"id": 1, "ok": true}'; cat > /dev/null"#, silence: .milliseconds(100)
        )
        client.start()
        try await client.send(command)
        #expect(events.all.isEmpty)
        client.stop()
    }

    @Test func aHelperThatKeepsStoppingIsAProblem() async throws {
        let (client, events) = try client("exit 1", retry: .milliseconds(20))
        client.start()
        await eventually { events.all.count >= 3 }
        #expect(events.all.prefix(3) == [.connection(.connecting), .connection(.connecting), .connection(.stopped)])
        client.stop()
    }

    @Test func aMissingHelperIsAProblem() async throws {
        let client = HelperClient(program: URL(filePath: "/nowhere/ac-helper"), retryDelays: [.seconds(30)])
        let events = Events()
        client.onEvent = { events.all.append($0) }
        client.start()
        #expect(events.all == [.connection(.stopped)])
        await #expect(throws: DeviceError(reason: .stopped)) { try await client.send(.reconnect) }
        client.stop()
    }

    @Test func stoppingEndsTheHelper() async throws {
        let marker = FileManager.default.temporaryDirectory.appending(path: "ended-\(UUID().uuidString)")
        let (client, events) = try client(#"echo '{"connection": "connected"}'; cat > /dev/null; touch '\#(marker.path)'"#)
        client.start()
        await eventually { events.all.count == 1 }
        client.stop()
        await eventually { FileManager.default.fileExists(atPath: marker.path) }
        #expect(events.all.count == 1)
    }
}
