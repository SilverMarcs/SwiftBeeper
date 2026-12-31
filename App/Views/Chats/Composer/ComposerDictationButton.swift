import SwiftUI

struct ComposerDictationButton: View {
    let composer: Composer
    #if os(iOS)
    let isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #endif
    @ScaledMetric(relativeTo: .body) private var symbolSize = 20
    @Environment(DictationSettings.self) private var settings
    @Environment(InputManager.self) private var input

    /// Dictation is shared; only the composer it writes into shows it.
    private var isRecording: Bool {
        input.dictationTarget == composer.target && input.dictation.isRecording
    }

    private var isBusy: Bool {
        input.dictationTarget == composer.target && input.dictation.isBusy
    }

    var body: some View {
        if settings.isEnabled {
            Button {
                input.toggleDictation(in: composer, using: settings)
            } label: {
                // Use the field's natural line height so this control cannot
                // make the single-line composer taller, including while busy.
                Text("M")
                    .hidden()
                    .accessibilityHidden(true)
                    .overlay {
                        Group {
                            if isBusy {
                                ProgressView()
                                    .progressViewStyle(.circular)
                                    #if os(macOS)
                                    .controlSize(.mini)
                                    #endif
                            } else {
                                #if os(iOS)
                                Image(systemName: isRecording ? "mic.fill" : "mic")
                                    .font(.body.weight(.medium))
                                    .imageScale(.large)
                                    .symbolEffect(.pulse, isActive: isRecording && !reduceMotion)
                                    // Scale with the keyboard animation without changing layout.
                                    .scaleEffect(isExpanded ? 1 : 18.0 / 23)
                                #else
                                Label(isRecording ? "Finish Dictation" : "Dictate", systemImage: "waveform")
                                    .labelStyle(.iconOnly)
                                    .imageScale(.small)
                                    .symbolEffect(.variableColor.iterative.dimInactiveLayers.reversing, options: .repeat(.continuous), isActive: isRecording)
                                #endif
                            }
                        }
                        #if os(iOS)
                        .frame(width: symbolSize, height: symbolSize)
                        #endif
                    }
                    #if os(macOS)
                    .frame(width: symbolSize)
                    #endif
                .foregroundStyle(isRecording ? Color.accentColor : .secondary)
                #if os(macOS)
                .frame(width: 36)
                #else
                .frame(width: 44)
                #endif
                .padding(.vertical, 8)
                .contentShape(.rect)
            }
            .tint(isRecording ? Color.accentColor : .secondary)
            // One dictation at a time, in the composer that started it.
            .disabled(isBusy || input.isSubmittingDictation
                || (input.dictation.isActive && input.dictationTarget != composer.target))
            .accessibilityLabel(isBusy ? "Transcribing" : isRecording ? "Finish Dictation" : "Dictate")
            .accessibilityValue(isRecording ? "Recording" : isBusy ? "Processing" : "Ready")
            .help(isRecording ? "Finish dictation and transcribe" : "Dictate a message")
        }
    }
}
