import SwiftUI

struct ChatPickerRow: View {
    let chat: PickerChat
    /// The logo badging the avatar; nil shows the plain avatar.
    let networkImageURL: String?
    let isSelected: Bool

    /// The avatar's diameter in points.
    private static let avatarDimension: CGFloat = 40

    var body: some View {
        HStack {
            NetworkBadgedAvatarView(chat: chat, dimension: Self.avatarDimension, networkImageURL: networkImageURL)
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
