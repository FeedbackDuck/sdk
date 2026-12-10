@preconcurrency import Flutter
import Foundation
import Observation
import os
import SwiftUI
import UIKit

/// Flutter plugin bridging Pigeon calls on the main thread to native `FeedbackDuck`.
public final class FeedbackDuckPlugin: NSObject, FlutterPlugin, FeedbackDuckHostApi, @unchecked Sendable {
    private let registrar: FlutterPluginRegistrar
    private var stateBridge: FeedbackDuckStateBridge?
    private var didAttachOverlay = false

    init(registrar: FlutterPluginRegistrar) {
        self.registrar = registrar
        super.init()
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        nonisolated(unsafe) let registrarRef = registrar
        MainActor.assumeIsolated {
            let instance = FeedbackDuckPlugin(registrar: registrarRef)
            FeedbackDuckHostApiSetup.setUp(binaryMessenger: registrarRef.messenger(), api: instance)
            let flutterApi = FeedbackDuckFlutterApi(binaryMessenger: registrarRef.messenger())
            let bridge = FeedbackDuckStateBridge(flutterApi: flutterApi)
            instance.stateBridge = bridge
            bridge.start()
        }
    }

    public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
        nonisolated(unsafe) let registrarRef = registrar
        onMainActor {
            stateBridge?.stop()
            stateBridge = nil
            if didAttachOverlay {
                FeedbackDuck.detachOverlay()
                didAttachOverlay = false
            }
            FeedbackDuckHostApiSetup.setUp(binaryMessenger: registrarRef.messenger(), api: nil)
        }
    }

    func configure(config: WireConfig, attachOverlay: Bool) throws -> WireState {
        onMainActor {
            let nativeConfig = mapConfig(config)
            FeedbackDuck.configure(nativeConfig)
            if attachOverlay {
                FeedbackDuck.attachOverlay()
                didAttachOverlay = true
            } else if didAttachOverlay {
                FeedbackDuck.detachOverlay()
                didAttachOverlay = false
            }
            let snapshot = FeedbackDuckStateBridge.snapshot()
            stateBridge?.publishCurrentState()
            return snapshot
        }
    }

    func present() throws {
        onMainActor {
            FeedbackDuck.present()
        }
    }

    func setBubbleEnabled(enabled: Bool) throws -> WireState {
        onMainActor {
            FeedbackDuck.setBubbleEnabled(enabled)
            let snapshot = FeedbackDuckStateBridge.snapshot()
            stateBridge?.publishCurrentState()
            return snapshot
        }
    }

    func setShakeEnabled(enabled: Bool) throws -> WireState {
        onMainActor {
            FeedbackDuck.setShakeEnabled(enabled)
            let snapshot = FeedbackDuckStateBridge.snapshot()
            stateBridge?.publishCurrentState()
            return snapshot
        }
    }

    func attachOverlay() throws {
        onMainActor {
            FeedbackDuck.attachOverlay()
            didAttachOverlay = true
        }
    }

    func detachOverlay() throws {
        onMainActor {
            FeedbackDuck.detachOverlay()
            didAttachOverlay = false
        }
    }

    func getState() throws -> WireState {
        onMainActor {
            FeedbackDuckStateBridge.snapshot()
        }
    }

    @MainActor
    private func mapConfig(_ config: WireConfig) -> FeedbackDuckConfig {
        let endpointURL = URL(string: config.endpoint) ?? URL(string: "about:blank")!
        let publicRepo = config.publicRepoSlug.map { FeedbackDuckPublicRepo(slug: $0) }
        return FeedbackDuckConfig(
            appId: config.appId,
            appName: config.appName,
            endpoint: endpointURL,
            publicRepo: publicRepo,
            bubble: mapTrigger(config.bubble),
            shake: mapTrigger(config.shake),
            bubbleBottomInset: CGFloat(config.bubbleBottomInset),
            fields: mapFields(config.fields),
            types: config.types.map(mapTypeOption),
            sounds: mapSounds(config.sounds),
            strings: config.strings,
            theme: mapTheme(config.theme),
            branding: config.branding,
            previewPlacement: mapPreviewPlacement(config.previewPlacement)
        )
    }

    private func mapTrigger(_ trigger: WireTrigger) -> FeedbackDuckTrigger {
        switch trigger {
        case .off: .off
        case .beta: .beta
        case .on: .on
        }
    }

    private func mapFieldMode(_ mode: WireFieldMode) -> FeedbackDuckFieldMode {
        switch mode {
        case .off: .off
        case .optional: .optional
        case .required: .required
        }
    }

    private func mapVoiceMode(_ mode: WireVoiceMode) -> FeedbackDuckVoiceMode {
        switch mode {
        case .off: .off
        case .optional: .optional
        }
    }

    private func mapVideoMode(_ mode: WireVideoMode) -> FeedbackDuckVideoMode {
        switch mode {
        case .off: .off
        case .optional: .optional
        }
    }

    private func mapFields(_ fields: WireFields) -> FeedbackDuckFields {
        FeedbackDuckFields(
            title: mapFieldMode(fields.title),
            email: mapFieldMode(fields.email),
            screenshot: mapFieldMode(fields.screenshot),
            markup: fields.markup,
            voice: mapVoiceMode(fields.voice),
            video: mapVideoMode(fields.video),
            videoAudio: fields.videoAudio
        )
    }

    private func mapTypeKind(_ kind: WireTypeKind) -> FeedbackDuckTypeKind {
        switch kind {
        case .bug: .bug
        case .idea: .idea
        case .other: .other
        }
    }

    private func mapTypeOption(_ option: WireTypeOption) -> FeedbackDuckTypeOption {
        FeedbackDuckTypeOption(
            kind: mapTypeKind(option.kind),
            label: option.label,
            icon: option.iosIcon
        )
    }

    private func mapPreviewPlacement(_ placement: WirePreviewPlacement) -> FeedbackDuckPreviewPlacement {
        switch placement {
        case .inline: .inline
        case .topBar: .topBar
        }
    }

    @MainActor
    private func mapSounds(_ sounds: WireSounds) -> FeedbackDuckSounds {
        FeedbackDuckSounds(
            enabled: sounds.enabled,
            open: mapSoundSource(sounds.open),
            sent: mapSoundSource(sounds.sent)
        )
    }

    @MainActor
    private func mapSoundSource(_ source: WireSoundSource) -> FeedbackDuckSoundSource? {
        switch source.kind {
        case .none:
            return nil
        case .bundled:
            return .bundled
        case .asset:
            guard let assetPath = source.assetPath, !assetPath.isEmpty else {
                return nil
            }
            if let directURL = URL(string: assetPath), directURL.isFileURL {
                return .file(directURL)
            }
            let key = registrar.lookupKey(forAsset: assetPath)
            if let assetURL = Bundle.main.url(forResource: key, withExtension: nil) {
                return .file(assetURL)
            }
            return .file(URL(fileURLWithPath: "/nonexistent/feedback-duck/\(assetPath)"))
        }
    }

    private func mapTheme(_ theme: WireTheme) -> FeedbackDuckTheme {
        let titleFont: Font = if let family = theme.titleFontFamily, !family.isEmpty {
            .custom(family, size: 30, relativeTo: .title).weight(.bold)
        } else {
            .title.weight(.bold)
        }
        return FeedbackDuckTheme(
            light: mapPalette(theme.light),
            dark: mapPalette(theme.dark),
            cardRadius: CGFloat(theme.cardRadius),
            controlRadius: CGFloat(theme.controlRadius),
            titleFont: titleFont,
            bodyFontFamily: theme.bodyFontFamily
        )
    }

    private func mapPalette(_ palette: WirePalette) -> FeedbackDuckPalette {
        FeedbackDuckPalette(
            background: color(fromARGB: palette.background),
            surface: color(fromARGB: palette.surface),
            inset: color(fromARGB: palette.inset),
            ink: color(fromARGB: palette.ink),
            muted: color(fromARGB: palette.muted),
            line: color(fromARGB: palette.line),
            accent: color(fromARGB: palette.accent),
            onAccent: color(fromARGB: palette.onAccent),
            danger: color(fromARGB: palette.danger)
        )
    }

    private func color(fromARGB argb: Int64) -> Color {
        let value = UInt64(bitPattern: argb)
        let alpha = Double((value >> 24) & 0xFF) / 255.0
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        return Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

private func onMainActor<T: Sendable>(_ work: @MainActor () -> T) -> T {
    if Thread.isMainThread {
        return MainActor.assumeIsolated(work)
    }
    return DispatchQueue.main.sync {
        MainActor.assumeIsolated(work)
    }
}

@MainActor
private final class FeedbackDuckStateBridge {
    private let flutterApi: FeedbackDuckFlutterApi
    private let activeLock = OSAllocatedUnfairLock(initialState: true)
    private var isActive = true
    private var lastSentState: WireState?
    private var publishTask: Task<Void, Never>?

    init(flutterApi: FeedbackDuckFlutterApi) {
        self.flutterApi = flutterApi
    }

    func start() {
        observeNext()
    }

    func stop() {
        activeLock.withLock { $0 = false }
        isActive = false
        publishTask?.cancel()
        publishTask = nil
    }

    func publishCurrentState() {
        guard isActive else { return }
        let current = Self.snapshot()
        guard current != lastSentState else { return }
        lastSentState = current
        publishTask?.cancel()
        publishTask = Task { @MainActor [weak self] in
            guard let self, isActive, !Task.isCancelled else { return }
            try? await flutterApi.onStateChanged(state: current)
        }
    }

    private func observeNext() {
        guard isActive, activeLock.withLock({ $0 }) else { return }
        withObservationTracking {
            _ = FeedbackDuck.state.bubbleEnabled
            _ = FeedbackDuck.state.shakeEnabled
            _ = FeedbackDuck.state.hasWaitingDraft
            _ = FeedbackDuck.state.isPresented
        } onChange: { [weak self, activeLock] in
            guard activeLock.withLock({ $0 }) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isActive else { return }
                self.publishCurrentState()
                self.observeNext()
            }
        }
    }

    static func snapshot() -> WireState {
        let current = FeedbackDuck.state
        return WireState(
            bubbleEnabled: current.bubbleEnabled,
            shakeEnabled: current.shakeEnabled,
            hasWaitingDraft: current.hasWaitingDraft,
            isPresented: current.isPresented
        )
    }
}
