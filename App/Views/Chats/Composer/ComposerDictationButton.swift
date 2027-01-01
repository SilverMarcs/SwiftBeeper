import SwiftDictationUI
import SwiftUI

/// Dictates into the composer once a key is saved in Settings.
struct ComposerDictationButton: View {
    let composer: Composer
    @Environment(DictationSettings.self) private var settings
    @Environment(InputManager.self) private var input

    var body: some View {
        if settings.isEnabled {
            // Dictation is shared; only the composer it writes into shows it.
            let isOwner = input.dictationTarget == composer.target
            let state = isOwner ? DictationButtonState(dictation: input.dictation) : .ready
            Button {
                input.toggleDictation(in: composer, using: settings)
            } label: {
                // Use the field's natural line height so this control cannot
                // make the single-line composer taller, including while busy.
                Text("M")
                    .hidden()
                    .accessibilityHidden(true)
                    .overlay {
                        // Keep the inline mic size when the keyboard opens.
                        DictationSymbol(state: state, scale: DictationButtonMetrics.inlineScale)
                    }
                    .frame(width: DictationButtonMetrics.width)
                    .padding(.vertical, 8)
                    .contentShape(.rect)
            }
            // One dictation at a time, in the composer that started it.
            .dictationControl(
                state,
                isEnabled: !input.isSubmittingDictation && (isOwner || !input.dictation.isActive)
            ) {
                input.dictation.cancel()
            }
        }
    }
}
