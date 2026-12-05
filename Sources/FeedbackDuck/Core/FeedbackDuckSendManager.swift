import Foundation
import Observation

/// Result and save status returned by a runtime-owned send task.
struct FeedbackDuckSendOutcome: Sendable, Equatable {
    let outgoing: FeedbackReport
    let result: FeedbackDuckResult
    let draftSaved: Bool
}

/// Guards and executes report sends in runtime-owned unstructured tasks so UI dismissal never cancels them.
@MainActor
@Observable
final class FeedbackDuckSendManager {
    private(set) var inFlightReportIds: Set<String> = []
    private var activeTasks: [String: Task<FeedbackDuckSendOutcome, Never>] = [:]

    func isInFlight(_ reportId: String) -> Bool {
        inFlightReportIds.contains(reportId)
    }

    /// Starts sending `report` unless `report.reportId` is already in flight.
    func startSend(
        report: FeedbackReport,
        saveDraftFirst: Bool,
        isPublicRepo: Bool,
        store: FeedbackDuckDraftStore,
        client: FeedbackDuckClient,
        onDraftPresenceChanged: (@MainActor (Bool) -> Void)? = nil
    ) -> Task<FeedbackDuckSendOutcome, Never>? {
        let reportId = report.reportId
        guard !inFlightReportIds.contains(reportId) else {
            return nil
        }
        inFlightReportIds.insert(reportId)

        let outgoing = isPublicRepo ? report.withoutEmail().withoutScreenshot() : report
        let task = Task<FeedbackDuckSendOutcome, Never> { @MainActor [weak self] in
            defer {
                self?.inFlightReportIds.remove(reportId)
                self?.activeTasks.removeValue(forKey: reportId)
            }

            var draftSaved = true
            if saveDraftFirst {
                do {
                    try await store.saveDraft(outgoing)
                } catch {
                    draftSaved = false
                }
            }

            let result = await client.send(outgoing)
            if result.isDelivered {
                try? await store.clearDraft(reportId: outgoing.reportId)
            } else {
                try? await store.recordResult(result, reportId: outgoing.reportId)
            }

            let hasDraft = await store.pendingDraft() != nil
            onDraftPresenceChanged?(hasDraft)

            return FeedbackDuckSendOutcome(
                outgoing: outgoing,
                result: result,
                draftSaved: draftSaved
            )
        }
        activeTasks[reportId] = task
        return task
    }
}
