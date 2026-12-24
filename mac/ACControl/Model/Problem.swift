/// Something that is wrong, in words that help the user fix it.
///
/// All texts about errors are in this file. Each one says what happened and what to do about it,
/// without technical words and without blaming anyone. The details for developers go to the log.
///
/// "Wi‑Fi" has a hyphen here that never ends a line.
///
/// The popover shows a problem in a ``ProblemCard``. Settings and notifications use the same words.
struct Problem: Equatable {
    /// What the button of a problem does.
    enum Action {
        /// Opens the login.
        case logIn
        /// Connects again, or sends the change again.
        case tryAgain
        /// Opens the network part of System Settings.
        case openNetworkSettings

        /// The text of the button.
        var title: String {
            switch self {
            case .logIn: "Log In…"
            case .tryAgain: "Try Again"
            case .openNetworkSettings: "Network Settings…"
            }
        }
    }

    /// What happened, in a few words.
    var title: String
    /// What the user can do about it.
    var advice: String
    /// The name of the system icon that goes with it.
    var symbol = "exclamationmark.triangle.fill"
    /// The quickest way to solve it.
    var action = Action.tryAgain
    /// Whether the user can close it without solving it.
    var canBeClosed = false

    /// The whole problem in one text, for VoiceOver.
    var spoken: String { "\(title). \(advice)" }
}

extension Problem {
    /// Describes why the AC can't be controlled now.
    ///
    /// The result is nil if the AC can be reached or the app is still trying.
    ///
    /// - Parameters:
    ///   - connection: The state of the connection.
    ///   - account: Who is logged in, which tells an expired login from none.
    ///   - isMacOnline: Whether this Mac has a network at all.
    init?(_ connection: Connection, account: Account?, isMacOnline: Bool) {
        switch connection {
        case .connected, .connecting: return nil
        case .offline where !isMacOnline, .acOffline where !isMacOnline: self = .noInternet
        case .offline:
            self.init(
                title: "Can’t reach SmartHQ",
                advice: "Check your internet connection. If it works, GE’s service may be down.",
                symbol: "exclamationmark.icloud.fill"
            )
        case .acOffline:
            self.init(
                title: "The AC is offline",
                advice: "Check its power and your Wi‑Fi. It can take a minute to come back."
            )
        case .stopped:
            self.init(
                title: "ACtrl isn’t working",
                advice: "The part that talks to the AC stopped. If trying again doesn’t help, quit and reopen ACtrl."
            )
        case .noAppliance:
            self.init(
                title: "No air conditioner found",
                advice: "Add your AC in the SmartHQ app, or log in with the account that has it."
            )
        case .loggedOut where account != nil:
            self.init(
                title: "Log in to SmartHQ again",
                advice: "SmartHQ no longer accepts your saved login.",
                symbol: "person.crop.circle.badge.exclamationmark", action: .logIn
            )
        case .loggedOut:
            self.init(
                title: "Log in to control your AC",
                advice: "Use the email and password from the SmartHQ app.",
                symbol: "person.crop.circle", action: .logIn
            )
        }
    }

    /// This Mac has no network.
    private static let noInternet = Problem(
        title: "Your Mac is offline",
        advice: "Connect to the internet to control your AC. ACtrl then reconnects by itself.",
        symbol: "wifi.slash", action: .openNetworkSettings
    )

    /// Describes why a change didn't reach the AC.
    ///
    /// - Parameters:
    ///   - changes: What the user wanted to change.
    ///   - reason: Why it failed.
    ///   - unit: The user's unit, for the temperature.
    ///   - isMacOnline: Whether this Mac has a network at all.
    init(_ changes: Changes, failedBecause reason: DeviceError.Reason, unit: TemperatureUnit, isMacOnline: Bool) {
        let advice = switch reason {
        case _ where !isMacOnline: "Your Mac isn’t connected to the internet. Connect, then try again."
        case .noAnswer: "The AC didn’t answer. Check that it has power, then try again."
        case .acOffline: "The AC is offline. Check that it’s plugged in and that your Wi‑Fi works."
        case .refused: "SmartHQ didn’t accept the change. Wait a moment, then try again."
        case .unreachable, .stopped: "The connection was interrupted. Try again."
        default: "Something went wrong. Try again in a moment."
        }
        self.init(title: "Couldn’t \(changes.goal(in: unit))", advice: advice, canBeClosed: true)
    }

    /// Describes why logging out didn't work.
    ///
    /// - Parameter reason: Why it failed.
    init(logOutFailedBecause reason: DeviceError.Reason) {
        let advice = switch reason {
        case .keychain:
            "ACtrl wasn’t allowed to delete your login from the Keychain. Try again, and choose Allow if your Mac asks."
        case .stopped: "The part that talks to the AC stopped. Quit and reopen ACtrl, then try again."
        default: "Something went wrong. Try again in a moment."
        }
        self.init(title: "You’re still logged in", advice: advice)
    }
}

extension DeviceError {
    /// What the login says about this error.
    var loginAdvice: String {
        switch reason {
        case .loginRefused:
            "SmartHQ didn’t accept this login. Check the email, the password and the region."
        case .wrongCode:
            "That code didn’t work. Enter the newest one, or cancel and log in again to get another."
        case .codeNotSent:
            "SmartHQ couldn’t send you a code. Check the verification settings in the SmartHQ app, then try again."
        case .termsRequired:
            "SmartHQ has new terms. Accept them in the SmartHQ app, then log in here again."
        case .unreachable:
            "Can’t reach SmartHQ. Check your internet connection, then try again."
        case .keychain:
            "ACtrl wasn’t allowed to save the login in your Keychain. Try again, and choose Allow if your Mac asks."
        case .stopped:
            "The login was interrupted. Try again."
        case .noAnswer, .acOffline, .refused, .other:
            "The login didn’t work. Try again in a moment."
        }
    }
}

private extension Changes {
    /// What the user wanted, to put after "Couldn’t".
    ///
    /// Turning the AC on is only mentioned if there is nothing else, because using any other control
    /// does that too.
    ///
    /// - Parameter unit: The user's unit.
    /// - Returns: For example "switch to Dry mode".
    func goal(in unit: TemperatureUnit) -> String {
        var goals: [String] = []
        if let mode { goals.append("switch to \(mode.rawValue) mode") }
        if let fan { goals.append("set the fan to \(fan.rawValue)") }
        if let target { goals.append("set \(unit.shown(Double(target)))\(unit.symbol)") }
        if let sleep { goals.append("turn \(sleep ? "on" : "off") Sleep") }
        if let swing { goals.append("turn \(swing ? "on" : "off") Swing") }
        if goals.isEmpty, let on { goals.append("turn \(on ? "on" : "off") the AC") }
        return goals.count == 1 ? goals[0] : "update the AC"
    }
}
