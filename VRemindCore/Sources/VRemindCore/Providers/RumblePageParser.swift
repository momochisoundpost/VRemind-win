import Foundation

public enum RumblePageParser {
    private static let cloudflareMarkers = [
        "cf-browser-verification",
        "challenge-platform",
        "_cf_chl_opt",
        "<title>just a moment...</title>"
    ]

    private static let rumblePageMarkers = [
        "og:site_name\" content=\"rumble\"",
        "og:site_name' content='rumble'",
        "channel-header",
        "videostream",
        "video-item",
        "rumble.com/"
    ]

    private static let cardOpenRegex = try! NSRegularExpression(
        pattern: #"<(li|article|div)\b[^>]*\bclass="[^"]*\b(?:videostream|video-item)\b[^"]*"[^>]*>"#,
        options: [.caseInsensitive]
    )

    private static let liveBadgeClassRegex = try! NSRegularExpression(
        pattern: #"\b(?:videostream__status--live|video-item--live|badge--live)\b"#,
        options: [.caseInsensitive]
    )

    private static let liveBadgeTextRegex = try! NSRegularExpression(
        pattern: #"class="[^"]*(?:status|badge)[^"]*"[^>]*>\s*LIVE\s*<"#,
        options: [.caseInsensitive]
    )

    private static let upcomingBadgeClassRegex = try! NSRegularExpression(
        pattern: #"\b(?:videostream__status--upcoming|video-item--upcoming)\b"#,
        options: [.caseInsensitive]
    )

    private static let upcomingBadgeTextRegex = try! NSRegularExpression(
        pattern: #"class="[^"]*(?:status|badge)[^"]*"[^>]*>\s*(?:UPCOMING|SCHEDULED)\s*<"#,
        options: [.caseInsensitive]
    )

    private static let videoLinkRegex = try! NSRegularExpression(
        pattern: ##"<a\b[^>]*\bhref="\s*/?(v[a-zA-Z0-9]+[^"#?\s]*)"[^>]*>"##,
        options: [.caseInsensitive]
    )

    private static let h3TitleRegex = try! NSRegularExpression(
        pattern: #"<h3\b[^>]*>(.*?)</h3>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let linkTitleAttrRegex = try! NSRegularExpression(
        pattern: #"<a\b[^>]*\btitle="([^"]+)""#,
        options: [.caseInsensitive]
    )

    private static let timeDatetimeRegex = try! NSRegularExpression(
        pattern: #"<time\b[^>]*\bdatetime="([^"]+)""#,
        options: [.caseInsensitive]
    )

    private static let htmlTagRegex = try! NSRegularExpression(
        pattern: #"<[^>]+>"#,
        options: []
    )

    private static let ogTitleRegex = try! NSRegularExpression(
        pattern: #"<meta\b[^>]*property="og:title"[^>]*content="([^"]+)""#,
        options: [.caseInsensitive]
    )

    private static let ogTitleReversedRegex = try! NSRegularExpression(
        pattern: #"<meta\b[^>]*content="([^"]+)"[^>]*property="og:title""#,
        options: [.caseInsensitive]
    )

    private static let headerH1Regex = try! NSRegularExpression(
        pattern: #"class="[^"]*channel-header[^"]*"[^>]*>.*?<h1\b[^>]*>(.*?)</h1>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let pageTitleRegex = try! NSRegularExpression(
        pattern: #"<title\b[^>]*>(.*?)</title>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let avatarImgRegex = try! NSRegularExpression(
        pattern: #"<img\b[^>]*class="[^"]*(?:channel-header--img|user-image)[^"]*"[^>]*src="([^"]+)""#,
        options: [.caseInsensitive]
    )

    private static let avatarImgReversedRegex = try! NSRegularExpression(
        pattern: #"<img\b[^>]*src="([^"]+)"[^>]*class="[^"]*(?:channel-header--img|user-image)[^"]*""#,
        options: [.caseInsensitive]
    )

    private static let ogImageRegex = try! NSRegularExpression(
        pattern: #"<meta\b[^>]*property="og:image"[^>]*content="([^"]+)""#,
        options: [.caseInsensitive]
    )

    private static let ogImageReversedRegex = try! NSRegularExpression(
        pattern: #"<meta\b[^>]*content="([^"]+)"[^>]*property="og:image""#,
        options: [.caseInsensitive]
    )

    public static func parse(html: String) -> LivePageResult {
        let lowerHTML = html.lowercased()

        // 1. Cloudflare / challenge interstitial guard
        for marker in cloudflareMarkers where lowerHTML.contains(marker) {
            return .unrecognized
        }

        // 2. Require recognizable Rumble page shell
        guard rumblePageMarkers.contains(where: { lowerHTML.contains($0) }) else {
            return .unrecognized
        }

        // 3. Scan balanced stream cards for live / upcoming badges
        let cards = extractCards(from: html)

        var firstUpcoming: LivePageResult?

        for cardHTML in cards {
            let cardNSRange = NSRange(cardHTML.startIndex..<cardHTML.endIndex, in: cardHTML)

            let isLive = liveBadgeClassRegex.firstMatch(in: cardHTML, range: cardNSRange) != nil ||
                liveBadgeTextRegex.firstMatch(in: cardHTML, range: cardNSRange) != nil

            let isUpcoming = !isLive && (
                upcomingBadgeClassRegex.firstMatch(in: cardHTML, range: cardNSRange) != nil ||
                upcomingBadgeTextRegex.firstMatch(in: cardHTML, range: cardNSRange) != nil
            )

            guard isLive || isUpcoming else {
                continue
            }

            guard let videoId = firstCaptureGroup(videoLinkRegex, in: cardHTML) else {
                continue
            }
            let rawTitle = firstCaptureGroup(h3TitleRegex, in: cardHTML)
                ?? firstCaptureGroup(linkTitleAttrRegex, in: cardHTML)
                ?? ""
            let title = decodeHTMLEntities(stripHTMLTags(rawTitle)).trimmingCharacters(in: .whitespacesAndNewlines)
            let timestamp = firstCaptureGroup(timeDatetimeRegex, in: cardHTML).flatMap(parseISO8601)

            if isLive {
                return .live(videoId: videoId, title: title, startedAt: timestamp)
            }
            if firstUpcoming == nil {
                firstUpcoming = .upcoming(videoId: videoId, title: title, scheduledStartTime: timestamp)
            }
        }

        if let upcoming = firstUpcoming {
            return upcoming
        }

        return .notLive(
            channelTitle: extractChannelTitle(from: html),
            avatarURL: extractAvatarURL(from: html)
        )
    }

    public static func extractChannelTitle(from html: String) -> String? {
        let candidates = [
            firstCaptureGroup(ogTitleRegex, in: html),
            firstCaptureGroup(ogTitleReversedRegex, in: html),
            firstCaptureGroup(headerH1Regex, in: html),
            firstCaptureGroup(pageTitleRegex, in: html)
        ]

        for candidate in candidates {
            guard let raw = candidate else { continue }
            var cleaned = decodeHTMLEntities(stripHTMLTags(raw))
                .trimmingCharacters(in: .whitespacesAndNewlines)

            for suffix in [" - Rumble", " on Rumble"] {
                if cleaned.lowercased().hasSuffix(suffix.lowercased()) {
                    cleaned = String(cleaned.dropLast(suffix.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }

            if !cleaned.isEmpty && cleaned.lowercased() != "rumble" {
                return cleaned
            }
        }

        return nil
    }

    public static func extractAvatarURL(from html: String) -> URL? {
        let candidates = [
            firstCaptureGroup(avatarImgRegex, in: html),
            firstCaptureGroup(avatarImgReversedRegex, in: html),
            firstCaptureGroup(ogImageRegex, in: html),
            firstCaptureGroup(ogImageReversedRegex, in: html)
        ]

        for candidate in candidates {
            guard let raw = candidate else { continue }
            let unescaped = decodeHTMLEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: unescaped),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else {
                continue
            }
            let lowerPath = url.path.lowercased()
            if lowerPath.contains("rumble-logo") || lowerPath.contains("/i/rumble") {
                continue
            }
            return url
        }

        return nil
    }

    // MARK: - Private Helpers

    private static func extractCards(from html: String) -> [String] {
        let fullRange = NSRange(html.startIndex..<html.endIndex, in: html)
        let openMatches = cardOpenRegex.matches(in: html, options: [], range: fullRange)
        var cards: [String] = []
        var lastEndIndex = html.startIndex

        for match in openMatches {
            guard match.numberOfRanges >= 2,
                  let openRange = Range(match.range(at: 0), in: html),
                  let tagNameRange = Range(match.range(at: 1), in: html),
                  openRange.lowerBound >= lastEndIndex else {
                continue
            }

            let tagName = html[tagNameRange].lowercased()
            let searchStart = openRange.upperBound
            let remainingRange = NSRange(searchStart..<html.endIndex, in: html)

            guard let tagRegex = try? NSRegularExpression(
                pattern: #"<(/?)\#(tagName)\b[^>]*>"#,
                options: [.caseInsensitive]
            ) else {
                continue
            }

            var depth = 1
            var cardEnd: String.Index?

            for tagMatch in tagRegex.matches(in: html, options: [], range: remainingRange) {
                guard tagMatch.numberOfRanges >= 2,
                      let fullTagRange = Range(tagMatch.range(at: 0), in: html),
                      let slashRange = Range(tagMatch.range(at: 1), in: html) else {
                    continue
                }
                let isClosing = !html[slashRange].isEmpty
                depth += isClosing ? -1 : 1
                if depth == 0 {
                    cardEnd = fullTagRange.upperBound
                    break
                }
            }

            if let end = cardEnd {
                cards.append(String(html[openRange.lowerBound..<end]))
                lastEndIndex = end
            }
        }

        return cards
    }

    private static func firstCaptureGroup(_ regex: NSRegularExpression, in text: String) -> String? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges >= 2,
              let groupRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[groupRange])
    }

    private static func stripHTMLTags(_ text: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return htmlTagRegex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }

    private static func decodeHTMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    private static func parseISO8601(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: trimmed) {
            return date
        }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: trimmed)
    }
}
