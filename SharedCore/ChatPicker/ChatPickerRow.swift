import SwiftUI

struct ChatPickerRow: View {
    let picker: ChatPickerModel
    let chat: PickerChat
    let isSelected: Bool

    var body: some View {
        HStack {
            ChatPickerAvatar(picker: picker, chat: chat)
            Text(chat.displayTitle)
                .lineLimit(1)
            Spacer()
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
