import SwiftUI

/// Pick chats, then send from the composer below the list: the share sheet
/// and Forward both. Loading the chats is up to the owner, which may need to
/// open the store first.
struct ChatPickerView<Composer: View>: View {
    @Bindable var picker: ChatPickerModel
    let title: String
    /// What a loading error is titled, such as "Can’t Share".
    let failureTitle: String
    let cancel: () -> Void
    @ViewBuilder let composer: () -> Composer

    var body: some View {
        Group {
            #if os(macOS)
            VStack(spacing: 0) {
                ChatPickerMacHeader(title: title, query: $picker.query, cancel: cancel)
                Divider()
                list
            }
            #else
            NavigationStack {
                list
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .searchable(text: $picker.query, placement: .navigationBarDrawer(displayMode: .always))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(role: .close, action: cancel)
                        }
                    }
            }
            #endif
        }
        .task(id: picker.searchTrigger) { await picker.search() }
    }

    private var list: some View {
        ChatPickerList(picker: picker, failureTitle: failureTitle, composer: composer)
    }
}
