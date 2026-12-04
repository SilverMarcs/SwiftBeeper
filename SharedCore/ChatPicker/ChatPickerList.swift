import SwiftUI

/// Recent chats, or search results while searching, with the selection marked.
/// Selecting a chat shows the composer below.
struct ChatPickerList<Composer: View>: View {
    let picker: ChatPickerModel
    /// What the loading error is titled, such as "Can’t Share".
    let failureTitle: String
    @ViewBuilder let composer: () -> Composer

    var body: some View {
        Group {
            switch picker.phase {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView(failureTitle, systemImage: "exclamationmark.bubble", description: Text(message))
            case .ready:
                List(picker.visibleChats) { chat in
                    Button {
                        picker.toggle(chat)
                    } label: {
                        ChatPickerRow(picker: picker, chat: chat, isSelected: picker.isSelected(chat))
                    }
                    .buttonStyle(.plain)
                }
                #if os(iOS)
                .contentMargins(.top, 10, for: .scrollContent)
                #endif
                .overlay {
                    if picker.searchResults?.isEmpty == true {
                        ContentUnavailableView.search(text: picker.query)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !picker.selectedChats.isEmpty {
                composer()
                    .padding()
                    .background(.bar)
            }
        }
    }
}
