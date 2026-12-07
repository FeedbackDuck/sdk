@testable import FeedbackDuck
import Foundation
import SwiftUI
import Testing
import UIKit

@Suite("Host-less Overlay Attach", .serialized)
@MainActor
struct OverlayAttachTests {
    @Test("Overlay window uses real hosting root, never becomes key, and passes through outside bubble")
    func overlayWindowKeyAndHitTest() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer {
            FeedbackDuck.detachOverlay()
            FeedbackDuck.overlayCoordinator.targetProvider = FeedbackDuckOverlayCoordinator.defaultTarget
            GlobalRuntimeTestLock.release()
        }

        let (hostWindow, hostRootVC) = OverlayAttachTestSupport.makeHostWindow()
        defer {
            hostWindow.isHidden = true
            hostWindow.rootViewController = nil
        }
        FeedbackDuck.overlayCoordinator.targetProvider = {
            OverlayAttachTestSupport.makeTarget(hostWindow: hostWindow, hostRootVC: hostRootVC)
        }
        OverlayAttachTestSupport.configureTestRuntime(name: "hit-test", bubble: .on, shake: .off)

        FeedbackDuck.attachOverlay()
        let overlayWindow = try #require(FeedbackDuck.overlayCoordinator.overlayWindow)
        #expect(!overlayWindow.canBecomeKey)
        #expect(overlayWindow.rootViewController is UIHostingController<FeedbackDuckOverlayRootView>)

        overlayWindow.layoutIfNeeded()
        for _ in 0 ..< 20 where !overlayWindow.isBubbleVisible || overlayWindow.bubbleFrame.isEmpty {
            try await Task.sleep(for: .milliseconds(25))
            overlayWindow.layoutIfNeeded()
        }

        #expect(overlayWindow.isBubbleVisible)
        let bubbleFrame = overlayWindow.bubbleFrame
        #expect(!bubbleFrame.isEmpty)

        let outsidePoint = CGPoint(x: 24, y: 24)
        #expect(!bubbleFrame.contains(outsidePoint))
        #expect(overlayWindow.hitTest(outsidePoint, with: nil) == nil)

        let insidePoint = CGPoint(x: bubbleFrame.midX, y: bubbleFrame.midY)
        #expect(overlayWindow.hitTest(insidePoint, with: nil) != nil)

        FeedbackDuck.setBubbleEnabled(false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!overlayWindow.isBubbleVisible)
        #expect(overlayWindow.hitTest(insidePoint, with: nil) == nil)
    }

    @Test("Attach is idempotent, handles early attach and late target activation, and detaches cleanly")
    func attachIdempotencyEarlyAttachAndDetach() async {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }

        let (hostWindow, hostRootVC) = OverlayAttachTestSupport.makeHostWindow()
        defer {
            hostWindow.isHidden = true
            hostWindow.rootViewController = nil
        }

        var activeTarget: FeedbackDuckOverlayCoordinator.AttachmentTarget?
        let coordinator = FeedbackDuckOverlayCoordinator()
        coordinator.targetProvider = { activeTarget }

        coordinator.attach()
        coordinator.attach()
        #expect(coordinator.isAttached)
        #expect(coordinator.overlayWindow == nil)

        OverlayAttachTestSupport.configureTestRuntime(name: "attach-early")
        activeTarget = OverlayAttachTestSupport.makeTarget(hostWindow: hostWindow, hostRootVC: hostRootVC)
        coordinator.syncState()

        let firstWindow = coordinator.overlayWindow
        let firstShake = coordinator.shakeController
        #expect(firstWindow != nil)
        #expect(firstShake != nil)
        #expect(firstWindow?.windowLevel == .normal + 1)
        #expect(firstWindow?.canBecomeKey == false)
        #expect(firstWindow?.isHidden == false)
        #expect(firstShake?.parent === hostRootVC)

        coordinator.attach()
        #expect(coordinator.overlayWindow === firstWindow)
        #expect(coordinator.shakeController === firstShake)

        coordinator.detach()
        coordinator.detach()
        #expect(!coordinator.isAttached)
        #expect(coordinator.overlayWindow == nil)
        #expect(coordinator.shakeController == nil)
        #expect(firstShake?.parent == nil)
    }

    @Test("Public attachOverlay respects bubble, shake, capture, and presentation gating")
    func gatingBubbleShakeCaptureAndPresentation() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer {
            FeedbackDuck.detachOverlay()
            FeedbackDuck.overlayCoordinator.targetProvider = FeedbackDuckOverlayCoordinator.defaultTarget
            GlobalRuntimeTestLock.release()
        }

        let (hostWindow, hostRootVC) = OverlayAttachTestSupport.makeHostWindow()
        defer {
            hostWindow.isHidden = true
            hostWindow.rootViewController = nil
        }
        FeedbackDuck.overlayCoordinator.targetProvider = {
            OverlayAttachTestSupport.makeTarget(hostWindow: hostWindow, hostRootVC: hostRootVC)
        }

        let mockPresenter = OverlayMockPresenter()
        OverlayAttachTestSupport.configureTestRuntime(name: "gating", presenter: mockPresenter)

        FeedbackDuck.attachOverlay()
        let overlayWindow = try #require(FeedbackDuck.overlayCoordinator.overlayWindow)
        let shakeVC = try #require(FeedbackDuck.overlayCoordinator.shakeController)
        #expect(!overlayWindow.isHidden)
        #expect(shakeVC.isActive)

        FeedbackDuck.setBubbleEnabled(false)
        #expect(overlayWindow.isHidden)
        FeedbackDuck.setBubbleEnabled(true)
        #expect(!overlayWindow.isHidden)

        FeedbackDuck.setShakeEnabled(false)
        #expect(!shakeVC.isActive)
        FeedbackDuck.setShakeEnabled(true)
        #expect(shakeVC.isActive)

        FeedbackDuck.state.isCapturingScreenshot = true
        FeedbackDuck.syncOverlayState()
        #expect(overlayWindow.isHidden)
        FeedbackDuck.state.isCapturingScreenshot = false
        FeedbackDuck.syncOverlayState()
        #expect(!overlayWindow.isHidden)

        FeedbackDuck.present()
        mockPresenter.completePresentation()
        #expect(overlayWindow.isHidden)
        #expect(!shakeVC.isActive)
        FeedbackDuck.runtime?.dismiss()
        #expect(!overlayWindow.isHidden)
        #expect(shakeVC.isActive)
    }

    @Test("Public attachOverlay hides on keyboard and obeys trigger off")
    func keyboardAndTriggerOffGating() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer {
            FeedbackDuck.detachOverlay()
            FeedbackDuck.overlayCoordinator.targetProvider = FeedbackDuckOverlayCoordinator.defaultTarget
            GlobalRuntimeTestLock.release()
        }

        let (hostWindow, hostRootVC) = OverlayAttachTestSupport.makeHostWindow()
        defer {
            hostWindow.isHidden = true
            hostWindow.rootViewController = nil
        }
        FeedbackDuck.overlayCoordinator.targetProvider = {
            OverlayAttachTestSupport.makeTarget(hostWindow: hostWindow, hostRootVC: hostRootVC)
        }
        OverlayAttachTestSupport.configureTestRuntime(name: "off-gating")

        FeedbackDuck.attachOverlay()
        let overlayWindow = try #require(FeedbackDuck.overlayCoordinator.overlayWindow)
        let shakeVC = try #require(FeedbackDuck.overlayCoordinator.shakeController)

        NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(overlayWindow.isHidden)
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!overlayWindow.isHidden)

        OverlayAttachTestSupport.configureTestRuntime(name: "off-gating-2", bubble: .off, shake: .off)
        FeedbackDuck.setBubbleEnabled(true)
        FeedbackDuck.setShakeEnabled(true)
        #expect(overlayWindow.isHidden)
        #expect(!shakeVC.isActive)
    }
}
