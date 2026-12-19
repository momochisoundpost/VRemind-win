import Foundation

public enum KickResponseParser {
    private static let unrecognized = ChannelFetchResult(pageResult: .unrecognized)

    public static func parseOfficialV1(data: Data, fallbackSlug: String) -> ChannelFetchResult {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["data"] as? [[String: Any]],
              !entries.isEmpty else {
            return unrecognized
        }

        let targetSlug = fallbackSlug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let entry = entries.first {
            ($0["slug"] as? String)?.lowercased() == targetSlug
        } ?? entries[0]

        let rawSlug = nonEmptyString(entry["slug"])?.lowercased() ?? targetSlug
        let channelTitle = nonEmptyString(entry["name"]) ?? nonEmptyString(entry["slug"])
        let avatarURL = extractURL(from: entry["profile_picture"]) ?? extractURL(from: entry["avatar"])

        if let stream = entry["stream"] as? [String: Any],
           (stream["is_live"] as? Bool) == true {
            let title = (entry["stream_title"] as? String) ?? (stream["stream_title"] as? String) ?? ""
            let rawStart = nonEmptyString(stream["start_time"])
            let startedAt = rawStart.flatMap(parseDate)

            let explicitId = stringIdentifier(from: stream["id"])
            let videoId = explicitId ?? "kick:\(rawSlug):\(rawStart ?? title)"

            return ChannelFetchResult(
                pageResult: .live(videoId: videoId, title: title, startedAt: startedAt),
                channelTitle: channelTitle,
                avatarURL: avatarURL
            )
        }

        return ChannelFetchResult(
            pageResult: .notLive(channelTitle: channelTitle, avatarURL: avatarURL),
            channelTitle: channelTitle,
            avatarURL: avatarURL
        )
    }

    public static func parsePublicV2(data: Data) -> ChannelFetchResult {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["slug"] != nil || root["id"] != nil else {
            return unrecognized
        }

        let user = root["user"] as? [String: Any]
        let username = nonEmptyString(user?["username"])
        let avatarURL = extractURL(from: user?["profile_pic"])

        if let livestream = root["livestream"] as? [String: Any],
           (livestream["is_live"] as? Bool) != false {
            let videoId = stringIdentifier(from: livestream["id"]) ?? nonEmptyString(livestream["slug"])
            guard let resolvedVideoId = videoId else {
                return ChannelFetchResult(
                    pageResult: .notLive(channelTitle: username, avatarURL: avatarURL),
                    channelTitle: username,
                    avatarURL: avatarURL
                )
            }

            let title = (livestream["session_title"] as? String) ?? ""
            let rawStart = nonEmptyString(livestream["start_time"]) ?? nonEmptyString(livestream["created_at"])
            let startedAt = rawStart.flatMap(parseDate)

            return ChannelFetchResult(
                pageResult: .live(videoId: resolvedVideoId, title: title, startedAt: startedAt),
                channelTitle: username,
                avatarURL: avatarURL
            )
        }

        return ChannelFetchResult(
            pageResult: .notLive(channelTitle: username, avatarURL: avatarURL),
            channelTitle: username,
            avatarURL: avatarURL
        )
    }

    // MARK: - Private Helpers

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func stringIdentifier(from value: Any?) -> String? {
        if let str = nonEmptyString(value) {
            return str
        }
        if value is Bool {
            return nil
        }
        if let intVal = value as? Int {
            return String(intVal)
        }
        if let int64Val = value as? Int64 {
            return String(int64Val)
        }
        if let uint64Val = value as? UInt64 {
            return String(uint64Val)
        }
        return nil
    }

    private static func extractURL(from value: Any?) -> URL? {
        guard let text = nonEmptyString(value),
              let url = URL(string: text),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return nil
        }
        return url
    }

    private static func parseDate(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let fractionalISO = ISO8601DateFormatter()
        fractionalISO.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractionalISO.date(from: trimmed) {
            return date
        }

        let standardISO = ISO8601DateFormatter()
        standardISO.formatOptions = [.withInternetDateTime]
        if let date = standardISO.date(from: trimmed) {
            return date
        }

        let spaceFormatter = DateFormatter()
        spaceFormatter.locale = Locale(identifier: "en_US_POSIX")
        spaceFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        spaceFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return spaceFormatter.date(from: trimmed)
    }
}
