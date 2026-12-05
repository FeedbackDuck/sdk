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

/// Controls whether one optional form field is hidden, optional, or required.
public enum FeedbackDuckFieldMode: String, Sendable, Equatable, CaseIterable {
    /// The field is hidden. The value is not sent.
    case off
    /// The field is shown and can stay empty.
    case optional
    /// The field is shown and must be filled before Preview.
    case required
}

/// Visibility rules for the optional form fields. The message is always required.
public struct FeedbackDuckFields: Sendable, Equatable {
    public var title: FeedbackDuckFieldMode
    public var email: FeedbackDuckFieldMode
    public var screenshot: FeedbackDuckFieldMode
    /// When false, the screenshot row has no Mark up button.
    public var markup: Bool

    public init(
        title: FeedbackDuckFieldMode = .optional,
        email: FeedbackDuckFieldMode = .optional,
        screenshot: FeedbackDuckFieldMode = .optional,
        markup: Bool = true
    ) {
        self.title = title
        self.email = email
        self.screenshot = screenshot
        self.markup = markup
    }

    public static let `default` = FeedbackDuckFields()
}

/// The wire feedback kinds. The server still receives `bug`, `idea`, or `other`.
public enum FeedbackDuckTypeKind: String, Sendable, Equatable, CaseIterable {
    case bug
    case idea
    case other
}

/// One entry in the ordered type picker. The app can rename, reorder, hide, or set an icon.
public struct FeedbackDuckTypeOption: Sendable, Equatable {
    public var kind: FeedbackDuckTypeKind
    /// Replaces the SDK label when set.
    public var label: String?
    /// An SF Symbol name on iOS, or an `ImageVector` on Android.
    public var icon: String?

    public init(kind: FeedbackDuckTypeKind, label: String? = nil, icon: String? = nil) {
        self.kind = kind
        self.label = label
        self.icon = icon
    }

    public static let defaultTypes: [FeedbackDuckTypeOption] = [
        FeedbackDuckTypeOption(kind: .bug),
        FeedbackDuckTypeOption(kind: .idea),
        // swiftlint:disable:next trailing_comma
        FeedbackDuckTypeOption(kind: .other),
    ]

    /// Drops duplicate kinds. An empty result falls back to the default list.
    static func normalized(_ options: [FeedbackDuckTypeOption]) -> [FeedbackDuckTypeOption] {
        var seen = Set<FeedbackDuckTypeKind>()
        let unique = options.filter { seen.insert($0.kind).inserted }
        return unique.isEmpty ? defaultTypes : unique
    }

    private static let fallbackLock = NSLock()
    private nonisolated(unsafe) static var didLogEmptyFallback = false

    /// Logs the empty-list fallback one time per process.
    static func logEmptyFallbackOnce() {
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        guard !didLogEmptyFallback else { return }
        didLogEmptyFallback = true
        NSLog("FeedbackDuck: types is empty. Using the default Bug, Idea, Other list.")
    }
}

/// One sound source. `nil` on a sound turns that sound off.
public enum FeedbackDuckSoundSource: Sendable, Equatable {
    /// The quack file inside the SDK bundle.
    case bundled
    /// An audio file supplied by the host app.
    case file(URL)
}

/// Quack sound options.
public struct FeedbackDuckSounds: Sendable, Equatable {
    public var enabled: Bool
    public var open: FeedbackDuckSoundSource?
    public var sent: FeedbackDuckSoundSource?

    public init(
        enabled: Bool = true,
        open: FeedbackDuckSoundSource? = .bundled,
        sent: FeedbackDuckSoundSource? = .bundled
    ) {
        self.enabled = enabled
        self.open = open
        self.sent = sent
    }

    public static let `default` = FeedbackDuckSounds()
}

/// A public GitHub repository target. The slug is `owner/name`.
public struct FeedbackDuckPublicRepo: Sendable, Equatable {
    public var slug: String

    public init(slug: String) {
        self.slug = slug
    }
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
    public var publicRepo: FeedbackDuckPublicRepo?
    public var bubble: FeedbackDuckTrigger
    public var shake: FeedbackDuckTrigger
    public var bubbleBottomInset: CGFloat
    public var fields: FeedbackDuckFields
    public var types: [FeedbackDuckTypeOption]
    public var sounds: FeedbackDuckSounds
    public var branding: Bool
    public var theme: FeedbackDuckTheme
    public var strings: [String: String]
    private var legacyIsPublicRepo: Bool

    /// Preferred initializer. Public repos use `publicRepo`. The email field is forced off.
    public init(
        appId: String,
        appName: String,
        endpoint: URL,
        publicRepo: FeedbackDuckPublicRepo? = nil,
        bubble: FeedbackDuckTrigger = .beta,
        shake: FeedbackDuckTrigger = .beta,
        bubbleBottomInset: CGFloat = 100,
        fields: FeedbackDuckFields = .default,
        types: [FeedbackDuckTypeOption] = FeedbackDuckTypeOption.defaultTypes,
        sounds: FeedbackDuckSounds = .default,
        branding: Bool = true,
        theme: FeedbackDuckTheme = .default,
        strings: [String: String] = [:]
    ) {
        self.appId = appId
        self.appName = appName
        self.endpoint = endpoint
        self.publicRepo = publicRepo
        self.bubble = bubble
        self.shake = shake
        self.bubbleBottomInset = bubbleBottomInset
        self.fields = fields
        self.types = types
        self.sounds = sounds
        self.branding = branding
        self.theme = theme
        self.strings = strings
        legacyIsPublicRepo = false
    }

    /// Deprecated initializer with flat flags. It maps to the grouped fields.
    @available(
        *,
        deprecated,
        message: "Use the initializer with publicRepo, fields, types, sounds, strings, and theme."
    )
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
        publicRepo = nil
        self.bubble = bubble
        self.shake = shake
        self.bubbleBottomInset = bubbleBottomInset
        fields = FeedbackDuckFields(screenshot: screenshots ? .optional : .off)
        types = FeedbackDuckTypeOption.defaultTypes
        sounds = .default
        self.branding = branding
        self.theme = theme
        self.strings = strings
        legacyIsPublicRepo = isPublicRepo
    }

    /// Deprecated alias. Prefer `publicRepo`. A true value still means a public repo with no slug.
    @available(*, deprecated, message: "Use publicRepo. Set isPublicRepo only for a public repo with no slug.")
    public var isPublicRepo: Bool {
        get { legacyIsPublicRepo || publicRepo != nil }
        set { legacyIsPublicRepo = newValue }
    }

    /// Deprecated alias for `fields.screenshot`. False maps to `.off`, true maps to `.optional`.
    @available(*, deprecated, message: "Use fields.screenshot.")
    public var screenshots: Bool {
        get { fields.screenshot != .off }
        set { fields.screenshot = newValue ? .optional : .off }
    }
}

extension FeedbackDuckConfig {
    /// True when the target repository is public, with or without a slug.
    var isPublic: Bool {
        legacyIsPublicRepo || publicRepo != nil
    }

    /// The field modes after the public-repo policy. Public repos hide email and screenshots.
    var effectiveFields: FeedbackDuckFields {
        var result = fields
        if isPublic {
            result.email = .off
            result.screenshot = .off
            result.markup = false
        }
        return result
    }

    /// The normalized type list. An empty list falls back to all three kinds.
    var resolvedTypes: [FeedbackDuckTypeOption] {
        FeedbackDuckTypeOption.normalized(types)
    }

    /// True when a public repo slug is present for the own-account link.
    var hasPublicRepoSlug: Bool {
        guard let slug = publicRepo?.slug else { return false }
        return !slug.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
