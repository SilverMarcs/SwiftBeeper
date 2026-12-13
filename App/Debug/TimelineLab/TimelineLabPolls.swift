#if DEBUG
import Foundation

/// The polls lab chat: the polls bridges send, in each state a poll can be in.
enum TimelineLabPolls {
    static func messages(chatID: String) -> [Message] {
        let ann = person("ann", "Ann Lee")
        let bo = person("bo", "Bo Park")
        let cy = person("cy", "Cy Diaz")
        let me = ChatParticipant(id: "@me:lab", username: nil, fullName: "Me", imgURL: nil, isSelf: true)
        return [
            text(1, chatID, isSender: true, "Can you build the next-question hint?"),
            text(2, chatID, isSender: false, "Draft PRs are open. For screenshots the task needs a headless Chromium in a scratch folder. Okay to install it?"),
            poll(3, chatID, isSender: false, "Suggested replies", Poll(
                maxSelections: 1,
                answers: [answer("0", "Install it"), answer("1", "Not yet")],
                isUndisclosed: nil, isEnded: nil, mySelections: [], voterCount: 0
            )),
            poll(4, chatID, isSender: false, "Where for dinner Friday?", Poll(
                maxSelections: 1,
                answers: [
                    answer("a", "Ramen place", 3, [me, ann, bo]),
                    answer("b", "Tacos", 1, [cy]),
                    answer("c", "Cook at mine", 0, []),
                ],
                isUndisclosed: nil, isEnded: nil, mySelections: ["a"], voterCount: 4
            )),
            poll(5, chatID, isSender: true, "Which days work for the offsite?", Poll(
                maxSelections: 3,
                answers: [
                    answer("mon", "Monday", 2, [ann, cy]),
                    answer("tue", "Tuesday", 3, [me, ann, bo]),
                    answer("wed", "Wednesday", 1, [me]),
                    answer("thu", "Thursday", 0, []),
                ],
                isUndisclosed: nil, isEnded: nil, mySelections: ["tue", "wed"], voterCount: 4
            )),
            poll(6, chatID, isSender: false, "Team name?", Poll(
                maxSelections: 1,
                answers: [answer("x", "Night Owls", 4, [ann, bo, cy]), answer("y", "Byte Club", 2, [me])],
                isUndisclosed: nil, isEnded: true, mySelections: ["y"], voterCount: 6
            )),
        ]
    }

    private static func person(_ name: String, _ fullName: String) -> ChatParticipant {
        ChatParticipant(id: "@\(name):lab", username: nil, fullName: fullName, imgURL: nil, isSelf: false)
    }

    private static func answer(_ id: String, _ text: String, _ count: Int = 0, _ voters: [ChatParticipant] = []) -> PollAnswer {
        PollAnswer(id: id, text: text, voteCount: count, voters: voters)
    }

    private static func text(_ index: Int, _ chatID: String, isSender: Bool, _ body: String) -> Message {
        TimelineLabFixture.message(index: index, chatID: chatID, isSender: isSender, text: body)
    }

    private static func poll(_ index: Int, _ chatID: String, isSender: Bool, _ question: String, _ poll: Poll) -> Message {
        var message = TimelineLabFixture.message(index: index, chatID: chatID, isSender: isSender, text: question)
        message.poll = poll
        return message
    }
}
#endif
