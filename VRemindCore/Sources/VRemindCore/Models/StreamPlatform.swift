import Foundation

public enum StreamPlatform: String, Codable, CaseIterable, Sendable, Hashable {
    case youtube
    case twitch
    case kick
    case rumble

    public var displayName: String {
        switch self {
        case .youtube:
            return "YouTube"
        case .twitch:
            return "Twitch"
        case .kick:
            return "Kick"
        case .rumble:
            return "Rumble"
        }
    }
}
