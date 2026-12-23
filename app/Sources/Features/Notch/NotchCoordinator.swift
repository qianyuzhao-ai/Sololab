import Foundation

/// Coordinates exclusive ownership of the top notch area between QuotaNotch and VoiceNotch.
/// - Quota panel responds only to menu bar clicks and top-notch hover pendant.
/// - Voice panel responds only to its keyboard shortcut.
@MainActor final class NotchCoordinator {
    var dismissQuotaIfVisible: (() -> Void)?
    var isVoiceActive: (() -> Bool)?
    var isVoiceRecordingOrFinalizing: (() -> Bool)?
    var dismissVoiceIfStatic: (() -> Bool)?
    var isScreenshotActive: (() -> Bool)?

    /// Suppresses hover pendant probing while the voice panel or screenshot overlay occupies the screen.
    var isQuotaHoverSuppressed: Bool {
        isVoiceActive?() == true || isScreenshotActive?() == true
    }

    /// Called before expanding the voice notch panel: smoothly dismisses quota/pendant first.
    func prepareForVoicePresentation() {
        dismissQuotaIfVisible?()
    }

    /// Called before freezing displays for a screenshot: dismisses quota/pendant so it is not captured.
    func prepareForScreenshotPresentation() {
        dismissQuotaIfVisible?()
    }

    /// Called when the user clicks the menu bar quota icon.
    /// Returns `true` if quota details are allowed to open; `false` when an active recording,
    /// finalizing voice session, or screenshot capture should be protected from interruption.
    func canOpenQuotaDetailsFromMenu() -> Bool {
        if isScreenshotActive?() == true {
            return false
        }
        if isVoiceRecordingOrFinalizing?() == true {
            return false
        }
        if isVoiceActive?() == true {
            _ = dismissVoiceIfStatic?()
        }
        return true
    }
}
