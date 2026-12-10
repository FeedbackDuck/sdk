// Expo bridge: record field names (r, g, b, a) are the public JS API keys, and the
// Expo `definition()` DSL keeps every export in one function and one file.
// swiftlint:disable file_length
import ExpoModulesCore
import Foundation
import Observation
import os
import SwiftUI

private struct StateSnapshot: Sendable, Equatable {
    var bubbleEnabled: Bool = false
    var shakeEnabled: Bool = false
    var hasWaitingDraft: Bool = false
    var isPresented: Bool = false

    func toDictionary() -> [String: Any] {
        [
            "bubbleEnabled": bubbleEnabled,
            "shakeEnabled": shakeEnabled,
            "hasWaitingDraft": hasWaitingDraft,
            "isPresented": isPresented
        ]
    }
}

// swiftlint:disable identifier_name
private struct RgbaColorRecord: Record {
    @Field var r: Double = 0
    @Field var g: Double = 0
    @Field var b: Double = 0
    @Field var a: Double = 1
}

// swiftlint:enable identifier_name

private struct PaletteRecord: Record {
    @Field var background: RgbaColorRecord?
    @Field var surface: RgbaColorRecord?
    @Field var inset: RgbaColorRecord?
    @Field var ink: RgbaColorRecord?
    @Field var muted: RgbaColorRecord?
    @Field var line: RgbaColorRecord?
    @Field var accent: RgbaColorRecord?
    @Field var onAccent: RgbaColorRecord?
    @Field var danger: RgbaColorRecord?
}

private struct ThemeRecord: Record {
    @Field var light: PaletteRecord?
    @Field var dark: PaletteRecord?
    @Field var cardRadius: Double?
    @Field var controlRadius: Double?
    @Field var bodyFontFamily: String?
    @Field var titleFontFamily: String?
}

private struct FieldsRecord: Record {
    @Field var title: String = "optional"
    @Field var email: String = "optional"
    @Field var screenshot: String = "optional"
    @Field var markup: Bool = true
    @Field var voice: String = "off"
    @Field var video: String = "off"
    @Field var videoAudio: Bool = false
}

private struct TypeOptionRecord: Record {
    @Field var kind: String = "bug"
    @Field var label: String?
    @Field var iosIcon: String?
}

private struct SoundSourceRecord: Record {
    @Field var kind: String = "bundled"
    @Field var uri: String?
}

private struct SoundsRecord: Record {
    @Field var enabled: Bool = true
    @Field var open: SoundSourceRecord?
    @Field var sent: SoundSourceRecord?
}

private struct ConfigRecord: Record {
    @Field var appId: String = ""
    @Field var appName: String = ""
    @Field var endpoint: String = ""
    @Field var publicRepoSlug: String?
    @Field var bubble: String = "beta"
    @Field var shake: String = "beta"
    @Field var bubbleBottomInset: Double = 100
    @Field var fields: FieldsRecord?
    @Field var types: [TypeOptionRecord]?
    @Field var sounds: SoundsRecord?
    @Field var strings: [String: String]?
    @Field var theme: ThemeRecord?
    @Field var branding: Bool = true
    @Field var previewPlacement: String = "inline"
    @Field var attachOverlay: Bool = true
}

// swiftlint:disable identifier_name
private struct SendableRgba: Sendable {
    let r: Double
    let g: Double
    let b: Double
    let a: Double

    init(_ record: RgbaColorRecord) {
        r = min(max(record.r, 0), 255) / 255.0
        g = min(max(record.g, 0), 255) / 255.0
        b = min(max(record.b, 0), 255) / 255.0
        a = min(max(record.a, 0), 1)
    }

    var color: Color {
        Color(red: r, green: g, blue: b, opacity: a)
    }
}
// swiftlint:enable identifier_name

private struct SendablePalette: Sendable {
    let background: SendableRgba?
    let surface: SendableRgba?
    let inset: SendableRgba?
    let ink: SendableRgba?
    let muted: SendableRgba?
    let line: SendableRgba?
    let accent: SendableRgba?
    let onAccent: SendableRgba?
    let danger: SendableRgba?

    init(_ record: PaletteRecord) {
        background = record.background.map(SendableRgba.init)
        surface = record.surface.map(SendableRgba.init)
        inset = record.inset.map(SendableRgba.init)
        ink = record.ink.map(SendableRgba.init)
        muted = record.muted.map(SendableRgba.init)
        line = record.line.map(SendableRgba.init)
        accent = record.accent.map(SendableRgba.init)
        onAccent = record.onAccent.map(SendableRgba.init)
        danger = record.danger.map(SendableRgba.init)
    }

    func merged(with base: FeedbackDuckPalette) -> FeedbackDuckPalette {
        FeedbackDuckPalette(
            background: background?.color ?? base.background,
            surface: surface?.color ?? base.surface,
            inset: inset?.color ?? base.inset,
            ink: ink?.color ?? base.ink,
            muted: muted?.color ?? base.muted,
            line: line?.color ?? base.line,
            accent: accent?.color ?? base.accent,
            onAccent: onAccent?.color ?? base.onAccent,
            danger: danger?.color ?? base.danger
        )
    }
}

private struct SendableTheme: Sendable {
    let light: SendablePalette?
    let dark: SendablePalette?
    let cardRadius: Double?
    let controlRadius: Double?
    let bodyFontFamily: String?
    let titleFontFamily: String?

    init(_ record: ThemeRecord) {
        light = record.light.map(SendablePalette.init)
        dark = record.dark.map(SendablePalette.init)
        cardRadius = record.cardRadius
        controlRadius = record.controlRadius
        bodyFontFamily = record.bodyFontFamily
        titleFontFamily = record.titleFontFamily
    }

    func toNative() -> FeedbackDuckTheme {
        let lightPalette = light?.merged(with: .defaultLight) ?? .defaultLight
        let darkPalette = dark?.merged(with: .defaultDark) ?? .defaultDark
        let titleFont: Font = if let titleFontFamily {
            .custom(titleFontFamily, size: 28, relativeTo: .title).weight(.bold)
        } else {
            .title.weight(.bold)
        }
        return FeedbackDuckTheme(
            light: lightPalette,
            dark: darkPalette,
            cardRadius: cardRadius.map { CGFloat($0) } ?? 14,
            controlRadius: controlRadius.map { CGFloat($0) } ?? 12,
            titleFont: titleFont,
            bodyFontFamily: bodyFontFamily
        )
    }
}

private enum SendableSoundSource: Sendable {
    case bundled
    case uri(String)
    case none

    init(_ record: SoundSourceRecord?) {
        guard let record else {
            self = .bundled
            return
        }
        switch record.kind {
        case "none":
            self = .none
        case "uri":
            if let uri = record.uri, !uri.isEmpty {
                self = .uri(uri)
            } else {
                self = .none
            }
        default:
            self = .bundled
        }
    }

    func toNative() -> FeedbackDuckSoundSource? {
        switch self {
        case .bundled:
            return .bundled
        case .none:
            return nil
        case let .uri(raw):
            if raw.hasPrefix("file://"), let url = URL(string: raw) {
                return .file(url)
            }
            if raw.hasPrefix("/") {
                return .file(URL(fileURLWithPath: raw))
            }
            if let url = URL(string: raw), url.scheme == nil {
                let nsName = raw as NSString
                let ext = nsName.pathExtension
                let base = nsName.deletingPathExtension
                if !base.isEmpty,
                   let bundleURL = Bundle.main.url(
                       forResource: base,
                       withExtension: ext.isEmpty ? nil : ext
                   ) {
                    return .file(bundleURL)
                }
            }
            return URL(string: raw).map(FeedbackDuckSoundSource.file)
        }
    }
}

private struct SendableTypeOption: Sendable {
    let kind: FeedbackDuckTypeKind
    let label: String?
    let iosIcon: String?

    init?(_ record: TypeOptionRecord) {
        guard let parsedKind = FeedbackDuckTypeKind(rawValue: record.kind) else {
            return nil
        }
        kind = parsedKind
        label = record.label
        iosIcon = record.iosIcon
    }

    func toNative() -> FeedbackDuckTypeOption {
        FeedbackDuckTypeOption(kind: kind, label: label, icon: iosIcon)
    }
}

private struct SendableConfig: Sendable {
    let appId: String
    let appName: String
    let endpointRaw: String
    let publicRepoSlug: String?
    let bubble: FeedbackDuckTrigger
    let shake: FeedbackDuckTrigger
    let bubbleBottomInset: Double
    let titleMode: FeedbackDuckFieldMode
    let emailMode: FeedbackDuckFieldMode
    let screenshotMode: FeedbackDuckFieldMode
    let markup: Bool
    let voiceMode: FeedbackDuckVoiceMode
    let videoMode: FeedbackDuckVideoMode
    let videoAudio: Bool
    let types: [SendableTypeOption]?
    let soundsEnabled: Bool
    let openSound: SendableSoundSource
    let sentSound: SendableSoundSource
    let strings: [String: String]
    let theme: SendableTheme?
    let branding: Bool
    let previewPlacement: FeedbackDuckPreviewPlacement
    let attachOverlay: Bool

    init(_ record: ConfigRecord) {
        appId = record.appId
        appName = record.appName
        endpointRaw = record.endpoint
        publicRepoSlug = record.publicRepoSlug
        bubble = FeedbackDuckTrigger(rawValue: record.bubble) ?? .beta
        shake = FeedbackDuckTrigger(rawValue: record.shake) ?? .beta
        bubbleBottomInset = record.bubbleBottomInset
        let fields = record.fields ?? FieldsRecord()
        titleMode = FeedbackDuckFieldMode(rawValue: fields.title) ?? .optional
        emailMode = FeedbackDuckFieldMode(rawValue: fields.email) ?? .optional
        screenshotMode = FeedbackDuckFieldMode(rawValue: fields.screenshot) ?? .optional
        markup = fields.markup
        voiceMode = FeedbackDuckVoiceMode(rawValue: fields.voice) ?? .off
        videoMode = FeedbackDuckVideoMode(rawValue: fields.video) ?? .off
        videoAudio = fields.videoAudio
        types = record.types?.compactMap(SendableTypeOption.init)
        let sounds = record.sounds ?? SoundsRecord()
        soundsEnabled = sounds.enabled
        openSound = SendableSoundSource(sounds.open)
        sentSound = SendableSoundSource(sounds.sent)
        strings = record.strings ?? [:]
        theme = record.theme.map(SendableTheme.init)
        branding = record.branding
        previewPlacement = FeedbackDuckPreviewPlacement(rawValue: record.previewPlacement) ?? .inline
        attachOverlay = record.attachOverlay
    }

    @MainActor
    func toNativeConfig() -> FeedbackDuckConfig? {
        guard FeedbackDuckConfig.isValidEndpoint(endpointRaw),
              let url = URL(string: endpointRaw) else {
            return nil
        }
        return FeedbackDuckConfig(
            appId: appId,
            appName: appName,
            endpoint: url,
            publicRepo: publicRepoSlug.map(FeedbackDuckPublicRepo.init(slug:)),
            bubble: bubble,
            shake: shake,
            bubbleBottomInset: CGFloat(bubbleBottomInset),
            fields: FeedbackDuckFields(
                title: titleMode,
                email: emailMode,
                screenshot: screenshotMode,
                markup: markup,
                voice: voiceMode,
                video: videoMode,
                videoAudio: videoAudio
            ),
            types: types?.map { $0.toNative() } ?? FeedbackDuckTypeOption.defaultTypes,
            sounds: FeedbackDuckSounds(
                enabled: soundsEnabled,
                open: openSound.toNative(),
                sent: sentSound.toNative()
            ),
            strings: strings,
            theme: theme?.toNative() ?? .default,
            branding: branding,
            previewPlacement: previewPlacement
        )
    }
}

private final class StateCache: Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: StateSnapshot())

    func current() -> StateSnapshot {
        lock.withLock { $0 }
    }

    @discardableResult
    func update(_ snapshot: StateSnapshot) -> Bool {
        lock.withLock { current in
            if current == snapshot {
                return false
            }
            current = snapshot
            return true
        }
    }
}

@MainActor
private final class FeedbackDuckRNBridge {
    nonisolated(unsafe) weak var module: FeedbackDuckModule?
    nonisolated let stateCache = StateCache()
    private var shouldAttachOverlay = true
    private var isConfigured = false
    private var isObserving = false
    // Tracks native state for the `getState` cache even with no JS listener.
    private var isTracking = false

    nonisolated init() {}

    func configure(_ parsed: SendableConfig) {
        shouldAttachOverlay = parsed.attachOverlay
        guard let nativeConfig = parsed.toNativeConfig() else {
            disable()
            return
        }
        isConfigured = true
        FeedbackDuck.configure(nativeConfig)
        if parsed.attachOverlay {
            FeedbackDuck.attachOverlay()
        } else {
            FeedbackDuck.detachOverlay()
        }
        syncSnapshotAndEmit()
        startTracking()
    }

    func disable() {
        shouldAttachOverlay = false
        isConfigured = false
        let invalidURL = URL(string: "invalid://disabled")!
        FeedbackDuck.configure(
            FeedbackDuckConfig(appId: "disabled", appName: "", endpoint: invalidURL)
        )
        FeedbackDuck.detachOverlay()
        syncSnapshotAndEmit()
    }

    func present() {
        FeedbackDuck.present()
        syncSnapshotAndEmit()
    }

    func setBubbleEnabled(_ enabled: Bool) {
        FeedbackDuck.setBubbleEnabled(enabled)
        syncSnapshotAndEmit()
    }

    func setShakeEnabled(_ enabled: Bool) {
        FeedbackDuck.setShakeEnabled(enabled)
        syncSnapshotAndEmit()
    }

    func attachOverlay() {
        shouldAttachOverlay = true
        FeedbackDuck.attachOverlay()
    }

    func detachOverlay() {
        shouldAttachOverlay = false
        FeedbackDuck.detachOverlay()
    }

    func onAppEntersForeground() {
        if isConfigured && shouldAttachOverlay {
            FeedbackDuck.attachOverlay()
        }
    }

    func startObserving() {
        guard !isObserving else { return }
        isObserving = true
        syncSnapshotAndEmit()
        startTracking()
    }

    func stopObserving() {
        isObserving = false
    }

    private func startTracking() {
        guard !isTracking else { return }
        isTracking = true
        trackStateChanges()
    }

    private func trackStateChanges() {
        guard isTracking else { return }
        withObservationTracking {
            let state = FeedbackDuck.state
            _ = state.bubbleEnabled
            _ = state.shakeEnabled
            _ = state.hasWaitingDraft
            _ = state.isPresented
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isTracking else { return }
                self.syncSnapshotAndEmit()
                self.trackStateChanges()
            }
        }
    }

    private func syncSnapshotAndEmit() {
        let state = FeedbackDuck.state
        let snapshot = StateSnapshot(
            bubbleEnabled: state.bubbleEnabled,
            shakeEnabled: state.shakeEnabled,
            hasWaitingDraft: state.hasWaitingDraft,
            isPresented: state.isPresented
        )
        let changed = stateCache.update(snapshot)
        if changed, isObserving {
            module?.sendEvent("onStateChange", snapshot.toDictionary())
        }
    }
}

public final class FeedbackDuckModule: Module {
    private let bridge = FeedbackDuckRNBridge()

    public override func didCreate() {
        super.didCreate()
        bridge.module = self
    }

    // swiftlint:disable:next function_body_length
    public func definition() -> ModuleDefinition {
        let bridge = self.bridge

        Name("FeedbackDuckReactNative")

        Events("onStateChange")

        Function("configure") { (record: ConfigRecord) in
            let sendable = SendableConfig(record)
            Task { @MainActor in
                bridge.configure(sendable)
            }
        }

        Function("disable") {
            Task { @MainActor in
                bridge.disable()
            }
        }

        Function("present") {
            Task { @MainActor in
                bridge.present()
            }
        }

        Function("setBubbleEnabled") { (enabled: Bool) in
            Task { @MainActor in
                bridge.setBubbleEnabled(enabled)
            }
        }

        Function("setShakeEnabled") { (enabled: Bool) in
            Task { @MainActor in
                bridge.setShakeEnabled(enabled)
            }
        }

        Function("attachOverlay") {
            Task { @MainActor in
                bridge.attachOverlay()
            }
        }

        Function("detachOverlay") {
            Task { @MainActor in
                bridge.detachOverlay()
            }
        }

        Function("getState") {
            bridge.stateCache.current().toDictionary()
        }

        OnStartObserving("onStateChange") {
            Task { @MainActor in
                bridge.startObserving()
            }
        }

        OnStopObserving("onStateChange") {
            Task { @MainActor in
                bridge.stopObserving()
            }
        }

        OnAppEntersForeground {
            Task { @MainActor in
                bridge.onAppEntersForeground()
            }
        }
    }
}
