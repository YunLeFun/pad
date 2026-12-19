import Foundation
import Observation

/// Tracks draft text revisions and in-flight host submissions so edits, disconnects,
/// host switches, and host-side rejections never silently discard user text.
@MainActor
@Observable
public final class PadDraftSubmissionController {
    public struct ActiveSubmission: Equatable, Sendable {
        public let requestID: String
        public let sessionID: UUID
        public let submittedRevision: UInt64?

        public init(requestID: String, sessionID: UUID, submittedRevision: UInt64?) {
            self.requestID = requestID
            self.sessionID = sessionID
            self.submittedRevision = submittedRevision
        }
    }

    public var draftText: String = "" {
        didSet {
            guard draftText != oldValue else { return }
            draftRevision &+= 1
            if !suppressFeedbackClearOnEdit {
                errorMessage = nil
                warningMessage = nil
            }
        }
    }

    public private(set) var draftRevision: UInt64 = 0
    public private(set) var isSending = false
    public private(set) var errorMessage: String?
    public private(set) var warningMessage: String?
    public private(set) var activeSubmission: ActiveSubmission?

    @ObservationIgnored private var suppressFeedbackClearOnEdit = false

    public init(initialDraft: String = "") {
        self.draftText = initialDraft
    }

    public var hasSendableDraft: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func beginSubmission(
        sessionID: UUID,
        requestID: String = UUID().uuidString,
        clipboardText: String? = nil
    ) -> (requestID: String, text: String)? {
        guard !isSending else { return nil }
        let text = clipboardText ?? draftText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if clipboardText != nil {
                warningMessage = nil
                errorMessage = "剪贴板没有可发送的文字"
            }
            return nil
        }
        activeSubmission = ActiveSubmission(
            requestID: requestID,
            sessionID: sessionID,
            submittedRevision: clipboardText == nil ? draftRevision : nil
        )
        isSending = true
        errorMessage = nil
        warningMessage = nil
        // Preserve leading indentation, trailing spaces, and newlines verbatim.
        return (requestID: requestID, text: text)
    }

    /// Completes a submission only when both request and session match the active submission.
    /// Clears `draftText` strictly if the draft revision has not changed since submission started.
    @discardableResult
    public func completeSubmission(
        requestID: String,
        sessionID: UUID,
        ok: Bool,
        message: String?
    ) -> Bool {
        guard let submission = activeSubmission,
              submission.requestID == requestID,
              submission.sessionID == sessionID else {
            return false
        }

        activeSubmission = nil
        isSending = false

        if ok {
            if draftRevision == submission.submittedRevision {
                suppressFeedbackClearOnEdit = true
                draftText = ""
                suppressFeedbackClearOnEdit = false
            }
            warningMessage = message
        } else {
            errorMessage = message ?? "发送失败，草稿已保留"
        }
        return true
    }

    public func cancelIfSessionChanged(activeSessionID: UUID?) {
        guard let submission = activeSubmission, submission.sessionID != activeSessionID else {
            return
        }
        activeSubmission = nil
        isSending = false
        errorMessage = "连接已切换或断开，草稿已保留"
    }

    public func clearDraft() {
        draftText = ""
        errorMessage = nil
        warningMessage = nil
    }
}
