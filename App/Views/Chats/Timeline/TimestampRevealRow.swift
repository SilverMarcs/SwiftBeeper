import SwiftUI

/// A row's part in the timeline's drag to show times: as in Messages, the
/// user's own bubbles slide aside and every message's time comes in at the
/// trailing edge. Only this modifier follows the drag, not the row itself.
struct TimestampRevealRow: ViewModifier {
    /// Nil for rows that slide without a time of their own.
    let timestamp: Date?
    let isOutgoing: Bool
    @Environment(\.timelineTimestampReveal) private var reveal

    func body(content: Content) -> some View {
        let shift = reveal?.distance ?? 0
        content
            .offset(x: isOutgoing ? -shift : 0)
            .overlay(alignment: .trailing) {
                if let reveal, shift > 0, let timestamp {
                    Text(timestamp.formatted(date: .omitted, time: .shortened))
                        .chatFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .offset(x: reveal.width - shift)
                        .accessibilityHidden(true)
                }
            }
    }
}

extension View {
    /// Joins the timeline's drag to show times.
    func timestampReveal(_ timestamp: Date?, isOutgoing: Bool) -> some View {
        modifier(TimestampRevealRow(timestamp: timestamp, isOutgoing: isOutgoing))
    }
}
