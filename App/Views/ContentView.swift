import SwiftUI

struct ContentView: View {
    @Environment(SessionStore.self) private var sessionStore
    @Environment(ChatStore.self) private var chatStore
    @State private var isDetailVisible = false
    @State private var usesThreadDetailColumn = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var preferredCompactColumn: NavigationSplitViewColumn = .sidebar
    @State private var searchFocusRequest = 0

    var body: some View {
        Group {
            if !sessionStore.isSignedIn {
                OnboardingView()
            } else {
                NavigationSplitView(
                    columnVisibility: $columnVisibility,
                    preferredCompactColumn: $preferredCompactColumn
                ) {
                    ChatSidebarView(searchFocusRequest: searchFocusRequest)
                        .navigationSplitViewColumnWidth(min: 280, ideal: 340)
                } detail: {
                    NavigationStack {
                        // Keep the chat's viewport alive while a portrait
                        // thread occupies the detail column.
                        ChatDetailView(chatID: chatStore.selectedChatID)
                            #if os(iOS)
                            .navigationDestination(isPresented: Binding(
                                get: { usesThreadDetailColumn && chatStore.isThreadPresented },
                                set: { if usesThreadDetailColumn { chatStore.isThreadPresented = $0 } }
                            )) {
                                if let thread = chatStore.activeThread {
                                    ThreadDetailView(thread: thread)
                                        .navigationBarBackButtonHidden()
                                }
                            }
                            #endif
                    }
                    .onAppear {
                        isDetailVisible = true
                        chatStore.visibleChatID = chatStore.selectedChatID
                    }
                    .onDisappear {
                        isDetailVisible = false
                        chatStore.visibleChatID = nil
                    }
                    .onChange(of: chatStore.selectedChatID) { _, chatID in
                        if isDetailVisible { chatStore.visibleChatID = chatID }
                    }
                }
                #if os(iOS)
                .navigationSplitViewStyle(.balanced)
                #endif
                .presentsThreads(usesDetailColumn: usesThreadDetailColumn)
                #if os(iOS)
                .background {
                    // Measure the whole split view, independent of the keyboard
                    // and the widths its columns receive from the inspector.
                    GeometryReader { geometry in
                        Color.clear
                            .onGeometryChange(for: Bool.self) { _ in
                                UIDevice.current.userInterfaceIdiom == .pad
                                    && geometry.size.width < geometry.size.height
                            } action: { usesThreadDetailColumn = $0 }
                    }
                    .ignoresSafeArea(.keyboard)
                }
                #endif
                .onChange(of: chatStore.chatNavigationID) {
                    preferredCompactColumn = .detail
                }
                .focusedSceneValue(\.searchChats) {
                    columnVisibility = .all
                    preferredCompactColumn = .sidebar
                    searchFocusRequest += 1
                }
            }
        }
        .alert("Could Not Update Notifications", isPresented: Binding(
            get: { chatStore.muteError != nil },
            set: { if !$0 { chatStore.muteError = nil } }
        )) {
            Button("OK") { chatStore.muteError = nil }
        } message: {
            Text(chatStore.muteError ?? "")
        }
    }
}

#Preview {
    ContentView()
        .environment(SessionStore())
        .environment(ChatStore())
}
