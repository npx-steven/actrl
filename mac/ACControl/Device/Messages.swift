import Foundation

// The messages the helper and the app exchange. `src/ge_ac/service.py` lists them with examples.

/// What the AC does with the air.
///
/// The raw values are the helper's names, and also the labels in the app. The order is the one on
/// screen.
enum Mode: String, Codable, CaseIterable, Sendable {
    case cool = "Cool", heat = "Heat", dry = "Dry", fan = "Fan"

    /// Whether the set temperature matters.
    ///
    /// It does nothing in Dry and Fan.
    var usesTarget: Bool { self == .cool || self == .heat }
}

/// How fast the fan runs.
///
/// The raw values are the helper's names, and also the labels in the app.
enum FanSpeed: String, Codable, CaseIterable, Sendable {
    case auto = "Auto", low = "Low", med = "Med", high = "High"
}

/// The extras the helper can control.
///
/// Others that an AC may have, such as Timer, are ignored.
enum Feature: String, Codable, CaseIterable, Sendable {
    case sleep, swing
}

/// What the AC can do, which decides the controls the app shows.
///
/// The helper sends this after it connects. The defaults describe a plain AC that can only cool.
struct Capabilities: Equatable, Sendable {
    /// GE's ID for this AC.
    var applianceID: String

    /// The kind of AC, such as "portable", "window" or "split".
    ///
    /// It picks the picture.
    var applianceType = "window"

    /// The name of the model, such as "GE Profile Portable AC".
    var modelName = "GE air conditioner"
    /// The number of the model, such as "PPHV10WWF", if the AC says it.
    var modelNumber: String?
    /// The modes to show, in the design's order.
    var modes: [Mode] = [.cool]

    /// The fan speeds to show, in the design's order.
    ///
    /// If empty, that section is hidden.
    var fanSpeeds: [FanSpeed] = []

    /// The features to show, in the design's order.
    ///
    /// If empty, that section is hidden.
    var features: [Feature] = []

    /// The lowest and highest temperature that can be set, in °F.
    var setRange = 61...86
    /// Whether the AC measures the room's temperature.
    var roomTemperature = false
    /// Whether the AC can say that its filter needs cleaning.
    var filterAlert = false
}

extension Capabilities: Decodable {
    /// The names in the helper's message.
    private enum Key: String, CodingKey {
        case applianceId, applianceType, modelName, modelNumber, modes, fanSpeeds, features
        case setRange, roomTemperature, filterAlert
    }

    /// The temperature limits as the helper sends them.
    private struct Range: Decodable { var min: Int, max: Int }

    /// Reads the helper's message.
    ///
    /// - Parameter decoder: Holds the contents of `capabilities`.
    /// - Throws: `DecodingError` if a value is missing or has the wrong type.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        self.init(applianceID: try values.decode(String.self, forKey: .applianceId))
        applianceType = try values.decode(String.self, forKey: .applianceType)
        modelName = try values.decode(String.self, forKey: .modelName)
        modelNumber = try values.decodeIfPresent(String.self, forKey: .modelNumber)
        // Keep the design's order, and skip names this version doesn't know.
        let modeNames = try values.decode([String].self, forKey: .modes)
        modes = Mode.allCases.filter { modeNames.contains($0.rawValue) }
        let fanNames = try values.decode([String].self, forKey: .fanSpeeds)
        fanSpeeds = FanSpeed.allCases.filter { fanNames.contains($0.rawValue) }
        let featureNames = try values.decode([String].self, forKey: .features)
        features = Feature.allCases.filter { featureNames.contains($0.rawValue) }
        let range = try values.decode(Range.self, forKey: .setRange)
        // A range that makes no sense would crash the app, so keep the default instead.
        if range.min < range.max { setRange = range.min...range.max }
        roomTemperature = try values.decode(Bool.self, forKey: .roomTemperature)
        filterAlert = try values.decode(Bool.self, forKey: .filterAlert)
    }
}

/// What the AC is doing.
///
/// Nil means it hasn't said.
struct ACState: Codable, Equatable, Sendable {
    /// Whether the AC runs.
    var on: Bool?
    /// What it does with the air.
    var mode: Mode?
    /// How fast its fan runs.
    var fan: FanSpeed?
    /// The set temperature in °F.
    var target: Int?
    /// The temperature the AC measures in the room, in °F.
    var roomTemperature: Double?
    /// Whether Sleep is on.
    var sleep: Bool?
    /// Whether Swing is on.
    var swing: Bool?
    /// Whether the filter needs cleaning.
    var filterDue: Bool?
}

/// Settings to change on the AC.
///
/// Nil ones stay as they are.
///
/// The names mean the same as in ``ACState``.
struct Changes: Codable, Equatable, Sendable {
    var on: Bool?
    var mode: Mode?
    var fan: FanSpeed?
    var target: Int?
    var sleep: Bool?
    var swing: Bool?
}

/// Whether the app can reach the AC.
///
/// - `connecting`: On the way. A short interruption counts as this too.
/// - `connected`: The controls work.
/// - `offline`: GE can't be reached.
/// - `acOffline`: GE answers, but it can't reach the AC.
/// - `stopped`: The helper doesn't run.
/// - `noAppliance`: The account has no air conditioner.
/// - `loggedOut`: Nobody is logged in, or GE no longer accepts the saved login.
enum Connection: Equatable, Sendable {
    case connecting, connected, offline, acOffline, stopped, noAppliance, loggedOut

    /// The connection in words.
    var text: String {
        switch self {
        case .connecting: "Reconnecting…"
        case .connected: "Connected"
        case .offline, .acOffline, .stopped: "Offline"
        case .noAppliance: "No air conditioner found"
        case .loggedOut: "Logged out"
        }
    }
}

/// Who is logged in to SmartHQ.
///
/// The password is never kept here.
struct Account: Codable, Equatable, Sendable {
    /// The email address of the account.
    var email: String
    /// Where the account is: "US" or "EU".
    var region: String
}

/// What the app can ask the helper to do.
enum Command: Encodable, Equatable, Sendable {
    /// Change settings on the AC.
    case set(Changes)

    /// Log in to SmartHQ.
    ///
    /// The answer comes when the whole login is done, so after the code.
    case login(email: String, password: String, region: String)

    /// Pass on the verification code that the user typed.
    case loginCode(String)
    /// Stop the login.
    case cancelLogin
    /// Forget the account.
    case logout
    /// Connect again now.
    case reconnect

    /// Whether the helper answers this without waiting for the user.
    ///
    /// The others can wait for a code from GE, or for the user to answer a question from the
    /// Keychain, so they can take any time.
    var isAnsweredSoon: Bool {
        switch self {
        case .set, .cancelLogin, .reconnect: true
        case .login, .loginCode, .logout: false
        }
    }

    /// The names in the message to the helper.
    private enum Key: String, CodingKey {
        case set, login, loginCode, cancelLogin, logout, reconnect
    }

    /// Writes the command as the helper expects it, such as `{"loginCode": "123456"}`.
    ///
    /// - Parameter encoder: Where the command goes.
    /// - Throws: `EncodingError` if it can't be written.
    func encode(to encoder: any Encoder) throws {
        var message = encoder.container(keyedBy: Key.self)
        switch self {
        case .set(let changes): try message.encode(changes, forKey: .set)
        case .login(let email, let password, let region):
            try message.encode(["email": email, "password": password, "region": region], forKey: .login)
        case .loginCode(let code): try message.encode(code, forKey: .loginCode)
        // These three have nothing to add, so their value is just `true`.
        case .cancelLogin: try message.encode(true, forKey: .cancelLogin)
        case .logout: try message.encode(true, forKey: .logout)
        case .reconnect: try message.encode(true, forKey: .reconnect)
        }
    }
}

/// An update from the helper.
enum DeviceEvent: Equatable, Sendable {
    /// What the AC can do.
    case capabilities(Capabilities)

    /// What the AC is doing now.
    ///
    /// It always holds everything, not only what changed.
    case state(ACState)

    /// Whether the AC can be reached.
    case connection(Connection)
    /// Who is logged in, or nil.
    case account(Account?)

    /// GE sent the user a verification code.
    ///
    /// This comes again after a wrong one.
    case needsCode
}

/// One line from the helper.
enum HelperMessage: Decodable, Equatable, Sendable {
    /// The answer to the command with this number.
    ///
    /// The error is nil if it worked.
    case reply(id: Int?, error: DeviceError?)

    /// An update.
    case event(DeviceEvent)

    /// The names in the helper's messages.
    private enum Key: String, CodingKey {
        case id, ok, code, error, capabilities, state, connection, reason, account, needsCode
    }

    /// Finds out what kind of message this is, and reads it.
    ///
    /// - Parameter decoder: Holds one line from the helper.
    /// - Throws: `DecodingError` for a message this version doesn't know.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        // Only an answer has "ok".
        if let ok = try values.decodeIfPresent(Bool.self, forKey: .ok) {
            // A code that this version doesn't know is no reason to lose the answer.
            let code = try values.decodeIfPresent(String.self, forKey: .code)
            let error = DeviceError(
                reason: code.flatMap(DeviceError.Reason.init) ?? .other,
                details: try values.decodeIfPresent(String.self, forKey: .error) ?? ""
            )
            self = .reply(
                id: try values.decodeIfPresent(Int.self, forKey: .id),
                error: ok ? nil : error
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
                self = switch reason {
                case "acOffline": .event(.connection(.acOffline))
                case "noAppliance": .event(.connection(.noAppliance))
                default: .event(.connection(.offline))
                }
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
