import Foundation

/// The messages the helper and the app exchange. See `src/ge_ac/service.py`.

enum Mode: String, Codable, CaseIterable, Sendable {
    case cool = "Cool", heat = "Heat", dry = "Dry", fan = "Fan"

    /// The set temperature does nothing in Dry and Fan.
    var usesTarget: Bool { self == .cool || self == .heat }
}

enum FanSpeed: String, Codable, CaseIterable, Sendable {
    case auto = "Auto", low = "Low", med = "Med", high = "High"
}

/// The extras the helper can control. Others, such as Timer, are ignored if reported.
enum Feature: String, Codable, CaseIterable, Sendable {
    case sleep, swing
}

struct Capabilities: Equatable, Sendable {
    var applianceID: String
    var applianceType = "window"
    var modelName = "GE air conditioner"
    var modelNumber: String?
    var modes: [Mode] = [.cool]
    var fanSpeeds: [FanSpeed] = []
    var features: [Feature] = []
    var setRange = 61...86
    var roomTemperature = false
    var filterAlert = false
}

extension Capabilities: Decodable {
    private enum Key: String, CodingKey {
        case applianceId, applianceType, modelName, modelNumber, modes, fanSpeeds, features
        case setRange, roomTemperature, filterAlert
    }

    private struct Range: Decodable { var min: Int, max: Int }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        self.init(applianceID: try values.decode(String.self, forKey: .applianceId))
        applianceType = try values.decode(String.self, forKey: .applianceType)
        modelName = try values.decode(String.self, forKey: .modelName)
        modelNumber = try values.decodeIfPresent(String.self, forKey: .modelNumber)
        // Keep the design's order, and skip names this version doesn't know
        let modeNames = try values.decode([String].self, forKey: .modes)
        modes = Mode.allCases.filter { modeNames.contains($0.rawValue) }
        let fanNames = try values.decode([String].self, forKey: .fanSpeeds)
        fanSpeeds = FanSpeed.allCases.filter { fanNames.contains($0.rawValue) }
        let featureNames = try values.decode([String].self, forKey: .features)
        features = Feature.allCases.filter { featureNames.contains($0.rawValue) }
        let range = try values.decode(Range.self, forKey: .setRange)
        if range.min < range.max { setRange = range.min...range.max }
        roomTemperature = try values.decode(Bool.self, forKey: .roomTemperature)
        filterAlert = try values.decode(Bool.self, forKey: .filterAlert)
    }
}

/// What the AC is doing. Nil means it hasn't said. Temperatures are °F.
struct ACState: Codable, Equatable, Sendable {
    var on: Bool?
    var mode: Mode?
    var fan: FanSpeed?
    var target: Int?
    var roomTemperature: Double?
    var sleep: Bool?
    var swing: Bool?
    var filterDue: Bool?
}

/// Settings to change. Nil ones stay as they are.
struct Changes: Codable, Equatable, Sendable {
    var on: Bool?
    var mode: Mode?
    var fan: FanSpeed?
    var target: Int?
    var sleep: Bool?
    var swing: Bool?
}

enum Connection: Equatable, Sendable {
    case connecting, connected, offline, noAppliance, loggedOut

    var text: String {
        switch self {
        case .connecting: "Reconnecting…"
        case .connected: "Connected"
        case .offline: "Offline"
        case .noAppliance: "No air conditioner found"
        case .loggedOut: "Logged out"
        }
    }
}

struct Account: Codable, Equatable, Sendable {
    var email: String
    var region: String
}

enum Command: Encodable, Equatable, Sendable {
    case set(Changes)
    case login(email: String, password: String, region: String)
    case loginCode(String)
    case cancelLogin
    case logout
    case reconnect

    private enum Key: String, CodingKey {
        case set, login, loginCode, cancelLogin, logout, reconnect
    }

    func encode(to encoder: any Encoder) throws {
        var message = encoder.container(keyedBy: Key.self)
        switch self {
        case .set(let changes): try message.encode(changes, forKey: .set)
        case .login(let email, let password, let region):
            try message.encode(["email": email, "password": password, "region": region], forKey: .login)
        case .loginCode(let code): try message.encode(code, forKey: .loginCode)
        case .cancelLogin: try message.encode(true, forKey: .cancelLogin)
        case .logout: try message.encode(true, forKey: .logout)
        case .reconnect: try message.encode(true, forKey: .reconnect)
        }
    }
}

enum DeviceEvent: Equatable, Sendable {
    case capabilities(Capabilities)
    case state(ACState)
    case connection(Connection)
    case account(Account?)
    case needsCode
}

/// One line from the helper: the answer to a command, or an update.
enum HelperMessage: Decodable, Equatable, Sendable {
    case reply(id: Int?, error: String?)
    case event(DeviceEvent)

    private enum Key: String, CodingKey {
        case id, ok, error, capabilities, state, connection, reason, account, needsCode
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        if let ok = try values.decodeIfPresent(Bool.self, forKey: .ok) {
            let error = try values.decodeIfPresent(String.self, forKey: .error)
            self = .reply(
                id: try values.decodeIfPresent(Int.self, forKey: .id),
                error: ok ? nil : error ?? "The change failed"
            )
        } else if values.contains(.capabilities) {
            self = .event(.capabilities(try values.decode(Capabilities.self, forKey: .capabilities)))
        } else if values.contains(.state) {
            self = .event(.state(try values.decode(ACState.self, forKey: .state)))
        } else if let connection = try values.decodeIfPresent(String.self, forKey: .connection) {
            switch connection {
            case "connected": self = .event(.connection(.connected))
            case "connecting": self = .event(.connection(.connecting))
            case "loggedOut": self = .event(.connection(.loggedOut))
            default:
                let reason = try values.decodeIfPresent(String.self, forKey: .reason)
                self = .event(.connection(reason == "noAppliance" ? .noAppliance : .offline))
            }
        } else if values.contains(.account) {
            self = .event(.account(try values.decodeIfPresent(Account.self, forKey: .account)))
        } else if values.contains(.needsCode) {
            self = .event(.needsCode)
        } else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: "Unknown message from the helper")
            )
        }
    }
}
