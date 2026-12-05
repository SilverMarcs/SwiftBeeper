import Foundation

struct ManageState: Decodable {
    private let clientState: ClientState?

    var isLoggedIn: Bool { clientState?.isLoggedIn == true }
    /// Whether the session can decrypt; until then sign-in asks for the recovery key.
    var isVerified: Bool { clientState?.isVerified == true }

    private enum CodingKeys: String, CodingKey {
        case clientState = "client_state"
    }

    private struct ClientState: Decodable {
        let isLoggedIn: Bool
        let isVerified: Bool

        enum CodingKeys: String, CodingKey {
            case isLoggedIn = "is_logged_in"
            case isVerified = "is_verified"
        }
    }
}

struct SessionOutput: Decodable, Equatable {
    let user: ChatParticipant
    let accounts: [Account]
}

/// One login: the Matrix account itself, or one network login on a bridge.
/// A bridge with several logins, such as two Slack workspaces, has one
/// account for each, and each chat names its login's `accountID`.
struct Account: Decodable, Identifiable, Equatable {
    let accountID: String
    /// The bridge, such as "slackgo". Its logins share it.
    let bridgeID: String
    let user: ChatParticipant
    /// The network's name, such as "WhatsApp".
    let network: String
    /// How the bridge names the login, such as a phone number.
    let loginName: String?
    /// The network's logo as its bridge publishes it; nil when it doesn't.
    let networkImgURL: String?
    /// The login's workspace, on networks like Slack where each login is one.
    let workspace: AccountWorkspace?
    let capabilities: AccountCapabilities

    var id: String { accountID }
}

struct AccountCapabilities: Decodable, Equatable {
    /// Replies go into threads, as on Slack and ChatGPT Dots.
    let threads: Bool?
    let threadBroadcasts: Bool?
}

struct ListChatsOutput: Decodable {
    let items: [Chat]
    let hasMore: Bool
    let pinned: [Chat]?
}

struct SearchChatsOutput: Decodable {
    let items: [Chat]
}

/// One page of messages matching a search across chats, newest first.
struct SearchMessagesOutput: Decodable {
    let items: [Message]
    /// Each result's chat once, without preview or read state.
    let chats: [Chat]
    let hasMore: Bool
    let cursor: String?
}

struct ListMessagesOutput: Decodable {
    let items: [Message]
    let hasMore: Bool
    let oldestCursor: String?
    /// How far each other participant has read. Only the newest page has them.
    let readReceipts: [ReadReceipt]?
    /// False once the server has returned the start of the chat. Until then,
    /// older history may exist beyond the local database.
    let hasServerHistory: Bool
    /// For a page read around a message or after a cursor: where the next
    /// newer page starts, and whether there is one. A page without newer
    /// messages beyond it reaches the newest message.
    let newestCursor: String?
    let hasMoreNewer: Bool?
}

struct GetMessagesOutput: Decodable {
    let items: [Message]
}

/// A chat's bookmarked messages, most recently bookmarked first. `available`
/// is false for accounts without Beeper's Bookmarks. `items` holds the
/// messages when asked for, without any that couldn't be read.
struct ListMessageBookmarksOutput: Decodable {
    let available: Bool
    let messageIDs: [String]
    let items: [Message]?
}

/// A thread from the local database: its root and replies, oldest first.
struct ListThreadOutput: Decodable {
    let root: Message?
    let items: [Message]
    /// The earliest reply someone else sent since you last read an unread
    /// thread, where the thread opens.
    let firstUnreadID: String?
}

struct LoadServerHistoryOutput: Decodable {
    /// False once the server has returned the start of the chat.
    let hasMore: Bool
}

struct SendMessageOutput: Decodable {
    let chatID: String
    let pendingMessageID: String
    /// The network takes no media captions, so the media went without its
    /// text; send the text on its own after the remaining media.
    let captionRejected: Bool?
}

/// What a chat's info screen shows below its header, from the local database.
struct ChatInfoOutput: Decodable, Equatable {
    let mediaCount: Int
    let fileCount: Int
    let linkCount: Int
    /// Whether the chat's network deletes the chat itself; otherwise deleting
    /// only leaves it here.
    let canDeleteChat: Bool

    func count(of kind: ChatMediaKind) -> Int {
        switch kind {
        case .media: mediaCount
        case .files: fileCount
        case .links: linkCount
        }
    }
}

/// One page of a chat's media, files or links, newest first.
struct ChatMessagePage: Decodable {
    let items: [Message]
    let hasMore: Bool
    /// Continues after this page's oldest row, even on the last page, for
    /// history fetched from the server later. Nil when the page is empty.
    let cursor: String?
    /// Whether older history can still be fetched from the server, where
    /// later pages can find it.
    let hasServerHistory: Bool
}
