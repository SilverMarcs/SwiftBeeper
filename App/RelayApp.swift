import SwiftDictationUI
import SwiftUI
#if os(macOS)
import RelayUpdates
#endif

@main
struct RelayApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appUpdater = AppUpdater()
    #else
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @State private var sessionStore: SessionStore
    @State private var chatStore: ChatStore
    @State private var inputManager: InputManager
    @State private var notificationService: NotificationService
    @State private var dictationSettings = DictationSettings(keyStore: RelayDictationKeyStore())
    @State private var audioPlayerService: AudioPlayerService

    init() {
        URLProtocol.registerClass(MatrixURLProtocol.self)
        MatrixMedia.registerImageSource()
        PendingAttachmentImageSource.register()
        #if os(iOS)
        // Message menus fit their previews above the keyboard, which can be
        // up before the first menu opens.
        _ = KeyboardFrameTracker.shared
        #endif
        let notificationService = NotificationService()
        let chatStore = ChatStore(realtimeService: RealtimeService(), notificationService: notificationService)
        let inputManager = InputManager(chatStore: chatStore)
        let audioPlayerService = AudioPlayerService()
        #if os(iOS)
        // Dictation would record a playing voice message from the speaker.
        DictationMicrophone.shared.willRecord = { audioPlayerService.pause() }
        #endif
        AppDelegate.notificationService = notificationService
        AppDelegate.chatStore = chatStore
        AppDelegate.inputManager = inputManager
        _sessionStore = State(initialValue: SessionStore())
        _notificationService = State(initialValue: notificationService)
        _chatStore = State(initialValue: chatStore)
        _inputManager = State(initialValue: inputManager)
        _audioPlayerService = State(initialValue: audioPlayerService)
        Task { await chatStore.observeShareExtension() }
    }

    var body: some Scene {
        #if os(macOS)
        Window("Relay", id: "main") {
            withAppEnvironment(AppStartupView().mainWindowMinimumSize())
        }
        .defaultSize(width: 1100, height: 750)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { appUpdater.checkForUpdates() }
                    .disabled(!appUpdater.canCheckForUpdates)
            }
            SearchChatsCommands()
            ComposerFormatCommands()
            ChatTextSizeCommands()
        }

        Settings {
            withAppEnvironment(SettingsView())
        }
        #else
        WindowGroup {
            #if DEBUG
            if TimelineLabController.isEnabled {
                withAppEnvironment(TimelineLabRootView())
            } else {
                withAppEnvironment(AppStartupView())
            }
            #else
            withAppEnvironment(AppStartupView())
            #endif
        }
        .commands {
            SearchChatsCommands()
        }
        #endif
    }

    /// Every scene gets the same app-wide stores.
    private func withAppEnvironment(_ content: some View) -> some View {
        content
            .environment(sessionStore)
            .environment(chatStore)
            .environment(inputManager)
            .environment(notificationService)
            .environment(audioPlayerService)
            .environment(dictationSettings)
    }
}
