import Foundation
import Testing
@testable import ACControl

/// The lines are copied from the real helper, with a made-up ID and email.
struct MessagesTests {
    private func read(_ line: String) throws -> HelperMessage {
        try JSONDecoder().decode(HelperMessage.self, from: Data(line.utf8))
    }

    @Test func readsCapabilities() throws {
        let message = try read(#"{"capabilities": {"applianceId": "ABC123", "applianceType": "portable", "brand": "GE Profile", "modelName": "GE Profile Portable AC", "modelNumber": "PPHV10WWF", "modes": ["Cool", "Dry", "Fan"], "fanSpeeds": ["Auto", "Low", "Med", "High"], "features": [], "setRange": {"min": 61, "max": 86}, "roomTemperature": true, "filterAlert": false, "wifiName": false}}"#)
        #expect(message == .event(.capabilities(Capabilities(
            applianceID: "ABC123", applianceType: "portable", modelName: "GE Profile Portable AC",
            modelNumber: "PPHV10WWF", modes: [.cool, .dry, .fan], fanSpeeds: FanSpeed.allCases,
            roomTemperature: true
        ))))
    }

    @Test func skipsUnknownNamesAndKeepsTheDesignsOrder() throws {
        let message = try read(#"{"capabilities": {"applianceId": "A", "applianceType": "split", "brand": null, "modelName": "GE air conditioner", "modelNumber": null, "modes": ["Fan", "Turbo", "Cool"], "fanSpeeds": ["High", "Low"], "features": ["swing", "timer", "sleep"], "setRange": {"min": 86, "max": 61}, "roomTemperature": false, "filterAlert": true, "wifiName": false}}"#)
        guard case .event(.capabilities(let capabilities)) = message else { return #expect(Bool(false)) }
        #expect(capabilities.modes == [.cool, .fan])
        #expect(capabilities.fanSpeeds == [.low, .high])
        #expect(capabilities.features == [.sleep, .swing])
        #expect(capabilities.setRange == 61...86)
        #expect(capabilities.modelNumber == nil)
    }

    @Test func readsState() throws {
        #expect(try read(#"{"state": {"on": false, "mode": "Cool", "fan": "High", "target": 70, "roomTemperature": 74}}"#)
            == .event(.state(ACState(on: false, mode: .cool, fan: .high, target: 70, roomTemperature: 74))))
        #expect(try read(#"{"state": {"on": null, "mode": null, "fan": null, "target": null, "roomTemperature": null}}"#)
            == .event(.state(ACState())))
    }

    @Test(arguments: [
        (#"{"connection": "connected"}"#, Connection.connected),
        (#"{"connection": "connecting"}"#, .connecting),
        (#"{"connection": "offline"}"#, .offline),
        (#"{"connection": "offline", "reason": "noAppliance"}"#, .noAppliance),
        (#"{"connection": "offline", "reason": "acOffline"}"#, .acOffline),
        (#"{"connection": "offline", "reason": "a newer one"}"#, .offline),
        (#"{"connection": "loggedOut"}"#, .loggedOut),
    ])
    func readsConnection(line: String, connection: Connection) throws {
        #expect(try read(line) == .event(.connection(connection)))
    }

    @Test func readsAccountCodeAndReplies() throws {
        #expect(try read(#"{"account": {"email": "name@example.com", "region": "US"}}"#)
            == .event(.account(Account(email: "name@example.com", region: "US"))))
        #expect(try read(#"{"account": null}"#) == .event(.account(nil)))
        #expect(try read(#"{"needsCode": true}"#) == .event(.needsCode))
        #expect(try read(#"{"id": 3, "ok": true}"#) == .reply(id: 3, error: nil))
        #expect(try read(#"{"id": 4, "ok": false, "code": "wrongCode", "error": "No"}"#)
            == .reply(id: 4, error: DeviceError(reason: .wrongCode, details: "No")))
        #expect(try read(#"{"id": null, "ok": false, "code": "a newer one", "error": "Bad"}"#)
            == .reply(id: nil, error: DeviceError(reason: .other, details: "Bad")))
        #expect(throws: DecodingError.self) { try read(#"{"news": 1}"#) }
    }

    @Test(arguments: [
        (Command.set(Changes(on: true, mode: .cool, target: 72)), #"{"set":{"mode":"Cool","on":true,"target":72}}"#),
        (.set(Changes(fan: .med)), #"{"set":{"fan":"Med"}}"#),
        (.set(Changes(sleep: true, swing: false)), #"{"set":{"sleep":true,"swing":false}}"#),
        (.login(email: "a", password: "b", region: "EU"), #"{"login":{"email":"a","password":"b","region":"EU"}}"#),
        (.loginCode("123"), #"{"loginCode":"123"}"#),
        (.cancelLogin, #"{"cancelLogin":true}"#),
        (.logout, #"{"logout":true}"#),
        (.reconnect, #"{"reconnect":true}"#),
    ])
    func writesCommands(command: Command, line: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(String(decoding: try encoder.encode(command), as: UTF8.self) == line)
    }
}
