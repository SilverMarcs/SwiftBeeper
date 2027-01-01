import SwiftDictationUI
import SwiftUI

/// Keeps a recording tied to the composer that started it and its reply or
/// edit, and plays its haptics and explains its failures there.
struct ComposerDictationLifecycle: ViewModifier {
    @Environment(InputManager.self) private var input
    @Environment(DictationSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase

    let composer: Composer

    func body(content: Content) -> some View {
        let ownsDictation = input.dictationTarget == composer.target
        content
            .dictationHaptics(
                ownsDictation ? input.dictationFeedback : nil,
                error: ownsDictation ? input.dictation.error : nil
            )
            #if os(iOS)
            // Send while recording: one tap for the whole transcribe-and-send.
            .sensoryFeedback(.impact(weight: .medium, intensity: 0.7), trigger: input.isSubmittingDictation) { _, isSubmitting in
                isSubmitting && ownsDictation
            }
            #endif
            .onChange(of: composer.target) { oldTarget, _ in input.cancelDictation(for: oldTarget) }
            .onChange(of: composer.activeMessage?.id) { input.cancelDictation(for: composer.target) }
            .onChange(of: settings.isEnabled) {
                if !settings.isEnabled { input.dictation.cancel() }
            }
            .onChange(of: scenePhase) {
                if scenePhase == .background { input.cancelDictation(for: composer.target) }
            }
            .onDisappear { input.cancelDictation(for: composer.target) }
            // A chat and its thread can both be on screen; only the composer
            // that dictated shows the alert.
            .background {
                if ownsDictation {
                    Color.clear.dictationErrorAlert(input.dictation) {
                        input.toggleDictation(in: composer, using: settings)
                    }
                }
            }
    }
}
