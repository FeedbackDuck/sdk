import Foundation
import Observation
import SwiftUI
import UIKit

/// Public entrypoint for Feedback Duck SDK.
@MainActor
public enum FeedbackDuck {
    public static let state = FeedbackDuckState()

    static var runtime: FeedbackDuckRuntime?
    static let overlayCoordinator = FeedbackDuckOverlayCoordinator()

    /// Configures the SDK once at launch and runs a single background auto-retry if needed.
    public static func configure(_ config: FeedbackDuckConfig) {
        if !FeedbackReport.isAppIdValid(config.appId) {
            assertionFailure("FeedbackDuckConfig.appId must match ^[a-z0-9-]+$ and be <= 64 characters.")
        }
        configure(
            config,
            store: FeedbackDuckDraftStore(fileURL: FeedbackDuckFile.defaultURL()),
            transport: URLSessionFeedbackDuckTransport(),
            defaults: .standard,
            diagnostics: FeedbackDuckDiagnosticsBuilder.make(),
            betaCheck: { await FeedbackDuckBetaGate.isTestFlight() }
        )
    }

    /// Presents the feedback UI if not already open. The programmatic trigger is silent.
    public static func present() {
        present(trigger: .programmatic)
    }

    /// Presents the UI for a user trigger. Bubble and shake play the open quack.
    static func present(trigger: FeedbackDuckOpenTrigger) {
        guard let runtime else {
            assertionFailure("FeedbackDuck.present() called before FeedbackDuck.configure(_:).")
            return
        }
        runtime.present(trigger: trigger)
    }

    /// Updates and persists the user's bubble toggle choice (no-op when trigger is `.off`).
    public static func setBubbleEnabled(_ enabled: Bool) {
        guard let runtime else {
            assertionFailure("FeedbackDuck.setBubbleEnabled(_:) called before FeedbackDuck.configure(_:).")
            return
        }
        runtime.setBubbleEnabled(enabled)
    }

    /// Updates and persists the user's shake toggle choice (no-op when trigger is `.off`).
    public static func setShakeEnabled(_ enabled: Bool) {
        guard let runtime else {
            assertionFailure("FeedbackDuck.setShakeEnabled(_:) called before FeedbackDuck.configure(_:).")
            return
        }
        runtime.setShakeEnabled(enabled)
    }

    /// Installs the floating bubble and shake trigger as a passthrough overlay on the active window scene.
    public static func attachOverlay() {
        overlayCoordinator.attach()
    }

    /// Removes the overlay window and shake trigger installed by `attachOverlay()`.
    public static func detachOverlay() {
        overlayCoordinator.detach()
    }

    static func syncOverlayState() {
        overlayCoordinator.syncState()
    }

    // swiftlint:disable:next function_parameter_count
    static func configure(
        _ config: FeedbackDuckConfig,
        store: FeedbackDuckDraftStore,
        transport: any FeedbackDuckTransport,
        defaults: UserDefaults,
        diagnostics: FeedbackDiagnostics,
        betaCheck: @escaping @Sendable () async -> Bool,
        presenter: (any FeedbackDuckPresenting)? = nil,
        screenshotCapturer: (any FeedbackDuckScreenshotCapturing)? = nil,
        soundPlayer: (any FeedbackDuckSoundPlaying)? = nil
    ) {
        guard FeedbackDuckConfig.isValidEndpoint(config.endpoint) else {
            let message = "FeedbackDuckConfig.endpoint must be an https URL with a host."
            NSLog("FeedbackDuck: %@", message)
            runtime?.cancelStartupTask()
            runtime = nil
            state.isPresented = false
            state.isCapturingScreenshot = false
            state.bubbleEnabled = false
            state.shakeEnabled = false
            state.configVersion &+= 1
            syncOverlayState()
            return
        }
        runtime?.cancelStartupTask()
        state.isPresented = false
        state.isCapturingScreenshot = false
        state.configVersion &+= 1
        let preferences = FeedbackDuckPreferences(defaults: defaults)
        let client = FeedbackDuckClient(transport: transport, endpoint: config.endpoint)
        let resolvedPresenter = presenter ?? UIKitFeedbackDuckPresenter()
        let resolvedCapturer = screenshotCapturer ?? UIKitScreenshotCapturer()
        let newRuntime = FeedbackDuckRuntime(
            config: config,
            state: state,
            store: store,
            client: client,
            preferences: preferences,
            diagnostics: diagnostics,
            betaCheck: betaCheck,
            presenter: resolvedPresenter,
            screenshotCapturer: resolvedCapturer,
            soundPlayer: soundPlayer ?? FeedbackDuckSoundPlayer()
        )
        runtime = newRuntime
        newRuntime.start()
        syncOverlayState()
    }
}

/// Internal runtime coordinator holding dependencies for the configured SDK instance.
@MainActor
final class FeedbackDuckRuntime {
    let config: FeedbackDuckConfig
    let state: FeedbackDuckState
    let store: FeedbackDuckDraftStore
    let client: FeedbackDuckClient
    let preferences: FeedbackDuckPreferences
    let diagnostics: FeedbackDiagnostics
    let strings: FeedbackDuckStrings
    let types: [FeedbackDuckTypeOption]
    let soundPlayer: any FeedbackDuckSoundPlaying
    let sendManager = FeedbackDuckSendManager()
    var capturedScreenshot: UIImage?
    private let betaCheck: @Sendable () async -> Bool
    private let presenter: any FeedbackDuckPresenting
    private let screenshotCapturer: any FeedbackDuckScreenshotCapturing
    private var startupTask: Task<Void, Never>?
    private var presentationTask: Task<Void, Never>?
    private var activeCaptureGate: CaptureContinuationGate?
    private weak var activeFormModel: FeedbackDuckFormModel?
    private var isPresenting = false
    private var presentationGeneration: UInt64 = 0

    init(
        config: FeedbackDuckConfig,
        state: FeedbackDuckState,
        store: FeedbackDuckDraftStore,
        client: FeedbackDuckClient,
        preferences: FeedbackDuckPreferences,
        diagnostics: FeedbackDiagnostics,
        betaCheck: @escaping @Sendable () async -> Bool,
        presenter: any FeedbackDuckPresenting = UIKitFeedbackDuckPresenter(),
        screenshotCapturer: any FeedbackDuckScreenshotCapturing = UIKitScreenshotCapturer(),
        soundPlayer: any FeedbackDuckSoundPlaying = FeedbackDuckSoundPlayer()
    ) {
        self.config = config
        self.state = state
        self.store = store
        self.client = client
        self.preferences = preferences
        self.diagnostics = diagnostics
        strings = FeedbackDuckStrings(appName: config.appName, overrides: config.strings)
        types = config.resolvedTypes
        if config.types.isEmpty {
            FeedbackDuckTypeOption.logEmptyFallbackOnce()
        }
        self.betaCheck = betaCheck
        self.presenter = presenter
        self.screenshotCapturer = screenshotCapturer
        self.soundPlayer = soundPlayer
    }

    func start() {
        applyResolvedTriggers(isBeta: false)
        startupTask = Task { [weak self] in
            await self?.runStartup()
        }
    }

    func cancelStartupTask() {
        presentationGeneration &+= 1
        startupTask?.cancel()
        startupTask = nil
        presentationTask?.cancel()
        presentationTask = nil
        activeCaptureGate?.cancel()
        activeCaptureGate = nil
        cancelActiveVoiceWork()
        isPresenting = false
        state.isCapturingScreenshot = false
        capturedScreenshot = nil
    }

    func present(trigger: FeedbackDuckOpenTrigger) {
        guard !state.isPresented, !isPresenting else { return }
        isPresenting = true
        presentationGeneration &+= 1
        let generation = presentationGeneration
        let shouldCapture = config.effectiveFields.screenshot != .off
        if !shouldCapture {
            capturedScreenshot = nil
            presentUI(generation: generation, trigger: trigger)
            return
        }
        if !state.bubbleEnabled {
            capturedScreenshot = captureSynchronouslyWithinBudget()
            presentUI(generation: generation, trigger: trigger)
            return
        }

        state.isCapturingScreenshot = true
        FeedbackDuck.syncOverlayState()
        presentationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let cgImage = await captureAfterHidingBubble()
            guard generation == presentationGeneration else { return }
            state.isCapturingScreenshot = false
            FeedbackDuck.syncOverlayState()
            presentationTask = nil
            guard !Task.isCancelled, !state.isPresented else {
                isPresenting = false
                return
            }
            capturedScreenshot = cgImage.map { UIImage(cgImage: $0, scale: 1.0, orientation: .up) }
            presentUI(generation: generation, trigger: trigger)
        }
    }

    func dismiss() {
        presentationGeneration &+= 1
        presentationTask?.cancel()
        presentationTask = nil
        activeCaptureGate?.cancel()
        activeCaptureGate = nil
        cancelActiveVoiceWork()
        isPresenting = false
        state.isCapturingScreenshot = false
        capturedScreenshot = nil
        FeedbackDuck.syncOverlayState()
        presenter.dismiss { [weak self] in
            self?.isPresenting = false
            self?.state.isPresented = false
            self?.capturedScreenshot = nil
            FeedbackDuck.syncOverlayState()
        }
    }

    func registerActiveFormModel(_ formModel: FeedbackDuckFormModel) {
        activeFormModel = formModel
    }

    private func cancelActiveVoiceWork() {
        activeFormModel?.cancelVoiceRecording()
        activeFormModel?.stopVoicePlayback()
        activeFormModel = nil
    }

    func clearCapturedScreenshot() {
        capturedScreenshot = nil
    }

    func playSentSound() {
        soundPlayer.playSent(config.sounds)
    }

    private func presentUI(generation: UInt64, trigger: FeedbackDuckOpenTrigger) {
        let rootView = FeedbackDuckRootView(runtime: self)
        let didStart = presenter.present(
            rootView: rootView,
            onPresented: { [weak self] in
                guard let self, presentationGeneration == generation else { return }
                isPresenting = false
                state.isPresented = true
                FeedbackDuck.syncOverlayState()
            },
            onDismissed: { [weak self] in
                guard let self, presentationGeneration == generation else { return }
                cancelActiveVoiceWork()
                isPresenting = false
                state.isPresented = false
                capturedScreenshot = nil
                FeedbackDuck.syncOverlayState()
            }
        )
        if !didStart, presentationGeneration == generation {
            isPresenting = false
            capturedScreenshot = nil
        }
        // A user trigger plays the quack only after the UI actually opens.
        if didStart, presentationGeneration == generation, trigger.playsOpenSound {
            soundPlayer.playOpen(config.sounds)
        }
    }

    private func captureSynchronouslyWithinBudget() -> UIImage? {
        let clock = ContinuousClock()
        let start = clock.now
        let cgImage = screenshotCapturer.captureKeyWindowNow()
        let elapsed = start.duration(to: clock.now)
        guard elapsed <= screenshotCapturer.captureBudgetDuration, let cgImage else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: 1.0, orientation: .up)
    }

    private func captureAfterHidingBubble() async -> CGImage? {
        let capturer = screenshotCapturer
        let gate = CaptureContinuationGate()
        activeCaptureGate = gate
        defer {
            if activeCaptureGate === gate {
                activeCaptureGate = nil
            }
        }
        let clock = ContinuousClock()
        let start = clock.now
        let image = await withCheckedContinuation { continuation in
            gate.start(capturer: capturer, continuation: continuation, clock: clock, start: start)
        }
        let elapsed = start.duration(to: clock.now)
        return elapsed > capturer.captureBudgetDuration ? nil : image
    }

    func setBubbleEnabled(_ enabled: Bool) {
        guard config.bubble != .off else {
            state.bubbleEnabled = false
            FeedbackDuck.syncOverlayState()
            return
        }
        preferences.setBubbleUserChoice(enabled)
        state.bubbleEnabled = enabled
        FeedbackDuck.syncOverlayState()
    }

    func setShakeEnabled(_ enabled: Bool) {
        guard config.shake != .off else {
            state.shakeEnabled = false
            FeedbackDuck.syncOverlayState()
            return
        }
        preferences.setShakeUserChoice(enabled)
        state.shakeEnabled = enabled
        FeedbackDuck.syncOverlayState()
    }

    func refreshWaitingDraftFlag() async {
        let hasDraft = await store.pendingDraft() != nil
        state.hasWaitingDraft = hasDraft
    }

    private func applyResolvedTriggers(isBeta: Bool) {
        state.bubbleEnabled = FeedbackDuckTriggerResolver.resolve(
            trigger: config.bubble,
            userChoice: preferences.bubbleUserChoice(),
            isBeta: isBeta
        )
        state.shakeEnabled = FeedbackDuckTriggerResolver.resolve(
            trigger: config.shake,
            userChoice: preferences.shakeUserChoice(),
            isBeta: isBeta
        )
        FeedbackDuck.syncOverlayState()
    }

    private func runStartup() async {
        let needsBetaCheck = (config.bubble == .beta && preferences.bubbleUserChoice() == nil)
            || (config.shake == .beta && preferences.shakeUserChoice() == nil)

        if needsBetaCheck {
            let isBeta = await betaCheck()
            if !Task.isCancelled {
                applyResolvedTriggers(isBeta: isBeta)
            }
        }

        guard !Task.isCancelled else { return }
        await refreshWaitingDraftFlag()

        guard !Task.isCancelled else { return }
        if await store.shouldAutoRetryOnLaunch(), let draft = await store.pendingDraft() {
            let task = sendManager.startSend(
                report: draft,
                saveDraftFirst: false,
                isPublicRepo: config.isPublic,
                store: store,
                client: client,
                onDraftPresenceChanged: { [weak self] hasDraft in
                    self?.state.hasWaitingDraft = hasDraft
                }
            )
            _ = await task?.value
        }
    }
}
