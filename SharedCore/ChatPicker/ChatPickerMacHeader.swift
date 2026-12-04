#if os(macOS)
import SwiftUI

/// The title, Cancel, and search field. A share sheet on macOS has no window
/// toolbar for `searchable` and toolbar items to use, and the app's sheets
/// match it.
struct ChatPickerMacHeader: View {
    let title: String
    @Binding var query: String
    let cancel: () -> Void

    var body: some View {
        VStack {
            HStack {
                Text(title)
                    .font(.headline)
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
            }
            TextField("Search", text: $query)
                .textFieldStyle(.roundedBorder)
        }
        .padding()
    }
}
#endif
