import SwiftUI

/// Controls how a trigger toggle behaves by default.
public enum FeedbackDuckTrigger: String, Sendable, Equatable, CaseIterable {
    /// Forced off. User toggle has no effect and state reads false.
    case off
    /// User toggle, defaulting ON in TestFlight sandbox builds and OFF otherwise.
    case beta
    /// User toggle, defaulting ON.
    case on // swiftlint:disable:this identifier_name
}

/// Color tokens for light or dark appearance.
public struct FeedbackDuckPalette: Sendable, Equatable {
    public var background: Color
    public var surface: Color
    public var inset: Color
    public var ink: Color
    public var muted: Color
    public var line: Color
    public var accent: Color
    public var onAccent: Color
    public var danger: Color

    public init(
        background: Color,
        surface: Color,
        inset: Color,
        ink: Color,
        muted: Color,
        line: Color,
        accent: Color,
        onAccent: Color,
        danger: Color
    ) {
        self.background = background
        self.surface = surface
        self.inset = inset
        self.ink = ink
        self.muted = muted
        self.line = line
        self.accent = accent
        self.onAccent = onAccent
        self.danger = danger
    }

    public static let defaultLight = FeedbackDuckPalette(
        background: Color(red: 0xFF / 255, green: 0xFF / 255, blue: 0xFF / 255),
        surface: Color(red: 0xFF / 255, green: 0xFF / 255, blue: 0xFF / 255),
        inset: Color(red: 0xF4 / 255, green: 0xF5 / 255, blue: 0xF7 / 255),
        ink: Color(red: 0x22 / 255, green: 0x27 / 255, blue: 0x2F / 255),
        muted: Color(red: 0x5F / 255, green: 0x68 / 255, blue: 0x77 / 255),
        line: Color(red: 0xE1 / 255, green: 0xE4 / 255, blue: 0xE8 / 255),
        accent: Color(red: 0x49 / 255, green: 0x54 / 255, blue: 0x64 / 255),
        onAccent: Color(red: 0xFF / 255, green: 0xFF / 255, blue: 0xFF / 255),
        danger: Color(red: 0xB3 / 255, green: 0x26 / 255, blue: 0x1E / 255)
    )

    public static let defaultDark = FeedbackDuckPalette(
        background: Color(red: 0x14 / 255, green: 0x17 / 255, blue: 0x1C / 255),
        surface: Color(red: 0x1E / 255, green: 0x22 / 255, blue: 0x2A / 255),
        inset: Color(red: 0x1A / 255, green: 0x1E / 255, blue: 0x25 / 255),
        ink: Color(red: 0xF4 / 255, green: 0xF4 / 255, blue: 0xF2 / 255),
        muted: Color(red: 0xA9 / 255, green: 0xB0 / 255, blue: 0xBC / 255),
        line: Color(red: 0x2E / 255, green: 0x34 / 255, blue: 0x3E / 255),
        accent: Color(red: 0xE8 / 255, green: 0xE8 / 255, blue: 0xE8 / 255),
        onAccent: Color(red: 0x14 / 255, green: 0x17 / 255, blue: 0x1C / 255),
        danger: Color(red: 0xF2 / 255, green: 0xB8 / 255, blue: 0xB5 / 255)
    )
}

/// Visual theme tokens for Feedback Duck screens and bubble.
public struct FeedbackDuckTheme: Sendable, Equatable {
    public var light: FeedbackDuckPalette
    public var dark: FeedbackDuckPalette
    public var cardRadius: CGFloat
    public var controlRadius: CGFloat
    public var titleFont: Font
    public var bodyFont: Font
    public var bodyFontFamily: String?

    public init(
        light: FeedbackDuckPalette = .defaultLight,
        dark: FeedbackDuckPalette = .defaultDark,
        cardRadius: CGFloat = 14,
        controlRadius: CGFloat = 12,
        titleFont: Font = .title.weight(.bold),
        bodyFont: Font? = nil,
        bodyFontFamily: String? = nil
    ) {
        self.light = light
        self.dark = dark
        self.cardRadius = cardRadius
        self.controlRadius = controlRadius
        self.titleFont = titleFont
        self.bodyFontFamily = bodyFontFamily
        if let bodyFont {
            self.bodyFont = bodyFont
        } else if let bodyFontFamily {
            self.bodyFont = .custom(bodyFontFamily, size: 16, relativeTo: .callout)
        } else {
            self.bodyFont = .callout
        }
    }

    public static let `default` = FeedbackDuckTheme()

    func palette(for colorScheme: ColorScheme) -> FeedbackDuckPalette {
        colorScheme == .dark ? dark : light
    }
}

/// Configuration passed to `FeedbackDuck.configure(_:)`.
public struct FeedbackDuckConfig: Sendable, Equatable {
    public var appId: String
    public var appName: String
    public var endpoint: URL
    public var isPublicRepo: Bool
    public var bubble: FeedbackDuckTrigger
    public var shake: FeedbackDuckTrigger
    public var bubbleBottomInset: CGFloat
    public var screenshots: Bool
    public var branding: Bool
    public var theme: FeedbackDuckTheme
    public var strings: [String: String]

    public init(
        appId: String,
        appName: String,
        endpoint: URL,
        isPublicRepo: Bool = false,
        bubble: FeedbackDuckTrigger = .beta,
        shake: FeedbackDuckTrigger = .beta,
        bubbleBottomInset: CGFloat = 100,
        screenshots: Bool = true,
        branding: Bool = true,
        theme: FeedbackDuckTheme = .default,
        strings: [String: String] = [:]
    ) {
        self.appId = appId
        self.appName = appName
        self.endpoint = endpoint
        self.isPublicRepo = isPublicRepo
        self.bubble = bubble
        self.shake = shake
        self.bubbleBottomInset = bubbleBottomInset
        self.screenshots = screenshots
        self.branding = branding
        self.theme = theme
        self.strings = strings
    }
}

extension FeedbackDuckConfig {
    /// Returns true when the endpoint string is a clean https URL with a non-empty host.
    static func isValidEndpoint(_ raw: String) -> Bool {
        guard
            raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
            let url = URL(string: raw)
        else {
            return false
        }
        return isValidEndpoint(url)
    }

    /// Returns true when the endpoint is an https URL with a non-empty host,
    /// no user info, and no whitespace in its components.
    static func isValidEndpoint(_ url: URL) -> Bool {
        guard
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.scheme?.lowercased() == "https",
            let host = components.host,
            !host.isEmpty,
            components.user == nil,
            components.password == nil,
            hasNoWhitespace(components)
        else {
            return false
        }
        return true
    }

    private static func hasNoWhitespace(_ components: URLComponents) -> Bool {
        let fields = [components.scheme, components.host, components.path, components.query, components.fragment]
        return fields.allSatisfy { field in
            field?.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
        }
    }
}
