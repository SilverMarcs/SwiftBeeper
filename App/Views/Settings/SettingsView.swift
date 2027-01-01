import SwiftUI
import SwiftDictationUI
import SwiftMediaViewer

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SessionStore.self) private var sessionStore
    @AppStorage("autoplay") private var autoplay = true
    @AppStorage("muteOnPlay") private var muteOnPlay = false
    @AppStorage(ChatNetworkIcons.storageKey, store: ChatNetworkIcons.store) private var showsNetworkIcons = true

    var body: some View {
        NavigationStack {
            Form {
                AccountSection()

                if sessionStore.isSignedIn {
                    NotificationSettingsSection()
                }

                Section {
                    Toggle(isOn: $showsNetworkIcons) {
                        Label("Show Network Icons", systemImage: "app.badge")
                    }
                } header: {
                    Text("Chat List")
                }

                Section("Playback") {
                    Toggle(isOn: $autoplay) {
                        Label("Autoplay Videos", systemImage: "play.fill")
                    }
                    Toggle(isOn: $muteOnPlay) {
                        Label("Mute on Play", systemImage: "speaker.slash.fill")
                    }
                }

                DictationSettingsSection(usage: "Enables dictation in the composer")

                Section("Cache") {
                    Button {
                        Task { await MatrixMedia.clearCaches() }
                    } label: {
                        Label("Delete File Cache", systemImage: "trash")
                    }
                    CacheManagerView()
                }
            }
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inline)
            .formStyle(.grouped)
            .contentMargins(.top, 10)
            #if os(macOS)
            .frame(width: 520)
            #else
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(role: .close) { dismiss() }
                }
            }
            #endif
        }
    }
}

#Preview {
    SettingsView()
        .environment(DictationSettings(keyStore: RelayDictationKeyStore()))
        .environment(SessionStore())
        .environment(ChatStore())
        .environment(NotificationService())
}
