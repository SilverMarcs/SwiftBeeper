import Foundation

/// A poll's options with everyone's current votes, as the core counts them:
/// each voter's latest vote from before the poll ended. Its question is the
/// message's text.
struct Poll: Codable, Equatable, Sendable {
    /// The SF Symbol that marks a poll in previews.
    static let symbol = "chart.bar.fill"

    /// How many options one voter may pick; 1 for a single-choice poll.
    let maxSelections: Int
    let answers: [PollAnswer]
    /// The results stay hidden until the poll ends.
    let isUndisclosed: Bool?
    let isEnded: Bool?
    /// The answer IDs of the user's own vote; empty before voting.
    let mySelections: [String]
    /// How many people have voted.
    let voterCount: Int

    var allowsMultipleChoices: Bool { maxSelections > 1 }
    var hasEnded: Bool { isEnded == true }

    /// Whether the counts and voters show: always, like Messages, except on
    /// an undisclosed poll before it ends.
    var showsResults: Bool {
        isUndisclosed != true || hasEnded
    }

    /// The answers with the most votes, once anyone voted.
    var leadingAnswerIDs: Set<String> {
        let top = answers.map(\.voteCount).max() ?? 0
        guard top > 0 else { return [] }
        return Set(answers.filter { $0.voteCount == top }.map(\.id))
    }

    /// The vote that tapping `answerID` casts: a single-choice poll switches
    /// to it, or clears it when it's already the pick; a multiple-choice poll
    /// toggles it, ignoring additions past the limit.
    func selections(toggling answerID: String, from current: [String]) -> [String] {
        if current.contains(answerID) {
            return current.filter { $0 != answerID }
        }
        guard allowsMultipleChoices else { return [answerID] }
        guard current.count < maxSelections else { return current }
        return current + [answerID]
    }

    /// A copy showing `selections` as the user's vote, for the moment between
    /// casting it and the core counting it.
    func withMySelections(_ selections: [String]) -> Poll {
        let previous = Set(mySelections)
        let next = Set(selections)
        let adjusted = answers.map { answer in
            var count = answer.voteCount
            if previous.contains(answer.id) { count -= 1 }
            if next.contains(answer.id) { count += 1 }
            return PollAnswer(id: answer.id, text: answer.text, voteCount: max(count, 0), voters: answer.voters)
        }
        let voters = voterCount + (next.isEmpty ? 0 : 1) - (previous.isEmpty ? 0 : 1)
        return Poll(
            maxSelections: maxSelections, answers: adjusted,
            isUndisclosed: isUndisclosed, isEnded: isEnded, mySelections: selections, voterCount: max(voters, 0)
        )
    }
}

/// One option with the people who currently pick it.
struct PollAnswer: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let text: String
    let voteCount: Int
    /// The most recent voters first, at most a few.
    let voters: [ChatParticipant]?
}
