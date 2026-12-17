import Foundation

/// The core's chat type, keeping values this app doesn't know.
enum ChatKind: RawRepresentable, Codable, Equatable, Sendable {
    case single
    case group
    case unknown(String)

    init(rawValue: String) {
        switch rawValue {
        case "single": self = .single
        case "group": self = .group
        default: self = .unknown(rawValue)
        }
    }

    var rawValue: String {
        switch self {
        case .single: "single"
        case .group: "group"
        case .unknown(let value): value
        }
    }

    init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
