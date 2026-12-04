import SwiftUI

/// Pick one chat, then send the shared item from the composer below the list.
struct ShareView: View {
    @State var model: ShareModel

    var body: some View {
        ChatPickerView(picker: model.picker, title: "Send To", failureTitle: "Can’t Share") {
            Task { await model.cancel() }
        } composer: {
            ShareComposer(model: model)
        }
        .task { await model.load() }
        // Covers the sheet closing some other way; a no-op after Send or Cancel.
        .onDisappear {
            Task { await model.cancel() }
        }
    }
}
