import CoreMedia
@testable import FeedbackDuck
import Foundation
import ReplayKit
import Testing

/// Issue #14: ReplayKit and KVO call the recorder callbacks on background queues.
/// A callback that inherits main-actor isolation traps on entry there. Each test
/// calls one callback from a background queue. A regression crashes the test run.
@Suite("Screen Video Recorder Isolation", .serialized)
@MainActor
struct VideoRecorderIsolationTests {
    private typealias Recorder = FeedbackDuckReplayKitRecorder

    @Test("The sample handler runs on a background queue and reports 3 errors in a row")
    func sampleHandlerOffMain() async {
        let recorder = Recorder()
        var failures = 0
        recorder.onCaptureFailure = { failures += 1 }
        let handler = Recorder.makeSampleHandler(owner: recorder)

        await runInBackground {
            guard let buffer = try? CMSampleBuffer(
                dataBuffer: nil,
                formatDescription: nil,
                numSamples: 0,
                sampleTimings: [],
                sampleSizes: []
            ) else { return }
            handler(buffer, .video, nil)
            handler(buffer, .audioApp, nil)
            for _ in 0 ..< FeedbackDuckVideoRules.consecutiveCaptureErrorLimit {
                handler(buffer, .video, TestCaptureError())
            }
        }

        await waitUntil { failures == 1 }
        #expect(failures == 1)
    }

    @Test("The start completion runs on a background queue and maps each result")
    func startCompletionOffMain() async {
        let recorder = Recorder()
        let declined = NSError(domain: RPRecordingErrorDomain, code: RPRecordingErrorCode.userDeclined.rawValue)

        #expect(await startOutcome(recorder, error: nil) == .started)
        #expect(await startOutcome(recorder, error: declined) == .declined)
        #expect(await startOutcome(recorder, error: TestCaptureError()) == .failed)
    }

    @Test("The availability KVO handler runs on a background queue")
    func availabilityHandlerOffMain() async {
        let recorder = Recorder()
        var values: [Bool] = []
        recorder.onAvailabilityChange = { values.append($0) }
        let handler = Recorder.makeAvailabilityHandler(owner: recorder)

        await runInBackground {
            handler(false)
            handler(true)
        }

        await waitUntil { values.suffix(2) == [false, true] }
        #expect(values.suffix(2) == [false, true])
    }

    @Test("The recording KVO handler runs on a background queue")
    func recordingHandlerOffMain() async {
        let recorder = Recorder()
        var stops = 0
        recorder.onAutoStop = { _ in stops += 1 }
        let handler = Recorder.makeRecordingHandler(owner: recorder)

        await runInBackground {
            handler(true)
            handler(false)
        }
        await Task.yield()

        // Not capturing, so a system stop is ignored.
        #expect(stops == 0)
    }

    @Test("The stop completion runs on a background queue")
    func stopCompletionOffMain() async {
        await withCheckedContinuation { continuation in
            let handler = Recorder.makeStopCompletion(continuation: continuation)
            DispatchQueue.global(qos: .userInitiated).async {
                handler(nil)
            }
        }
    }

    // MARK: - Helpers

    private func startOutcome(_ recorder: Recorder, error: (any Error)?) async -> FeedbackDuckVideoStartOutcome {
        let box = ErrorBox(error)
        return await withCheckedContinuation { continuation in
            let handler = Recorder.makeStartCompletion(owner: recorder, continuation: continuation)
            DispatchQueue.global(qos: .userInitiated).async {
                handler(box.error)
            }
        }
    }

    private func runInBackground(_ work: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                work()
                continuation.resume()
            }
        }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 200 {
            if condition() {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

private struct TestCaptureError: Error {}

private final class ErrorBox: @unchecked Sendable {
    let error: (any Error)?

    init(_ error: (any Error)?) {
        self.error = error
    }
}
