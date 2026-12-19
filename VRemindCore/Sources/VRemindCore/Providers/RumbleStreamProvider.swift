import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(ObjectiveC)
import ObjectiveC
#endif

public struct RumbleStreamProvider: StreamProvider {
    private static let browserUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    public let platform: StreamPlatform = .rumble

    public init() {}

    public func normalizeHandle(_ input: String) -> String? {
        WatchedChannel.normalizeHandle(input, for: .rumble)
    }

    public func channelURL(for handle: String) -> URL? {
        guard let normalized = normalizeHandle(handle) else { return nil }
        let parts = normalized.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let encodedNamespace = parts[0].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? parts[0]
        let encodedName = parts[1].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? parts[1]
        return URL(string: "https://rumble.com/\(encodedNamespace)/\(encodedName)")
    }

    public func watchURL(for channel: WatchedChannel, status: StreamStatus) -> URL? {
        let candidateVideoId: String?
        switch status {
        case .live(let videoId, _, _):
            candidateVideoId = videoId
        case .upcoming(let videoId, _, _):
            candidateVideoId = videoId
        case .offline, .unknown:
            candidateVideoId = nil
        }

        if let videoId = candidateVideoId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !videoId.isEmpty {
            if videoId.lowercased().hasPrefix("https://") || videoId.lowercased().hasPrefix("http://") {
                return URL(string: videoId)
            }
            let cleanId = videoId.hasPrefix("/") ? String(videoId.dropFirst()) : videoId
            if let url = URL(string: "https://rumble.com/\(cleanId)") {
                return url
            }
        }

        return channelURL(for: channel.handle)
    }

    public func fetchChannelState(
        for channel: WatchedChannel,
        fetcher: HTTPFetcher
    ) async throws -> ChannelFetchResult {
        guard let baseURL = channelURL(for: channel.handle) else {
            return ChannelFetchResult(pageResult: .unrecognized)
        }

        let livestreamsURL = baseURL.appendingPathComponent("livestreams")
        let (primaryData, primaryStatus) = try await fetchHTML(from: livestreamsURL, fetcher: fetcher)

        if primaryStatus == 404 {
            let (fallbackData, fallbackStatus) = try await fetchHTML(from: baseURL, fetcher: fetcher)
            guard (200...299).contains(fallbackStatus) else {
                return ChannelFetchResult(pageResult: .unrecognized)
            }
            return parseHTMLData(fallbackData)
        }

        guard (200...299).contains(primaryStatus) else {
            return ChannelFetchResult(pageResult: .unrecognized)
        }

        return parseHTMLData(primaryData)
    }

    // MARK: - Private Helpers

    private func fetchHTML(from url: URL, fetcher: HTTPFetcher) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await fetcher(request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, statusCode)
    }

    private func parseHTMLData(_ data: Data) -> ChannelFetchResult {
        #if canImport(ObjectiveC)
        return autoreleasepool {
            decodeAndParse(data)
        }
        #else
        return decodeAndParse(data)
        #endif
    }

    private func decodeAndParse(_ data: Data) -> ChannelFetchResult {
        guard let html = String(data: data, encoding: .utf8) else {
            return ChannelFetchResult(pageResult: .unrecognized)
        }

        let pageResult = RumblePageParser.parse(html: html)
        switch pageResult {
        case .notLive(let title, let avatarURL):
            return ChannelFetchResult(pageResult: pageResult, channelTitle: title, avatarURL: avatarURL)
        case .live, .upcoming:
            return ChannelFetchResult(
                pageResult: pageResult,
                channelTitle: RumblePageParser.extractChannelTitle(from: html),
                avatarURL: RumblePageParser.extractAvatarURL(from: html)
            )
        case .unrecognized:
            return ChannelFetchResult(pageResult: .unrecognized)
        }
    }
}
