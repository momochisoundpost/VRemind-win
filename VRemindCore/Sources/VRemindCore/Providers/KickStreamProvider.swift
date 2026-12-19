import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct KickCredentials: Equatable, Hashable, Sendable {
    public let clientId: String
    public let clientSecret: String

    public init(clientId: String, clientSecret: String) {
        self.clientId = clientId
        self.clientSecret = clientSecret
    }

    fileprivate var normalized: KickCredentials? {
        let trimmedId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty, !trimmedSecret.isEmpty else {
            return nil
        }
        return KickCredentials(clientId: trimmedId, clientSecret: trimmedSecret)
    }
}

private actor KickTokenCache {
    private struct CachedToken: Sendable {
        let credentials: KickCredentials
        let token: String
        let expiresAt: Date
    }

    private var cached: CachedToken?
    private var inFlightCredentials: Set<KickCredentials> = []
    private var waiters: [KickCredentials: [CheckedContinuation<String?, Error>]] = [:]

    func token(
        for credentials: KickCredentials,
        fetcher: HTTPFetcher
    ) async throws -> String? {
        if let cached = cached,
           cached.credentials == credentials,
           Date().addingTimeInterval(60) < cached.expiresAt {
            return cached.token
        }

        if inFlightCredentials.contains(credentials) {
            return try await withCheckedThrowingContinuation { continuation in
                waiters[credentials, default: []].append(continuation)
            }
        }

        inFlightCredentials.insert(credentials)

        do {
            let result = try await Self.requestToken(credentials: credentials, fetcher: fetcher)
            if let result = result {
                cached = CachedToken(
                    credentials: credentials,
                    token: result.token,
                    expiresAt: result.expiresAt
                )
            }
            let pendingWaiters = waiters.removeValue(forKey: credentials) ?? []
            inFlightCredentials.remove(credentials)
            for waiter in pendingWaiters {
                waiter.resume(returning: result?.token)
            }
            return result?.token
        } catch {
            let pendingWaiters = waiters.removeValue(forKey: credentials) ?? []
            inFlightCredentials.remove(credentials)
            for waiter in pendingWaiters {
                waiter.resume(throwing: error)
            }
            throw error
        }
    }

    func invalidate(matching token: String) {
        if cached?.token == token {
            cached = nil
        }
    }

    private struct TokenResult: Sendable {
        let token: String
        let expiresAt: Date
    }

    private static func requestToken(
        credentials: KickCredentials,
        fetcher: HTTPFetcher
    ) async throws -> TokenResult? {
        var request = URLRequest(url: KickStreamProvider.oauthTokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let encodedId = formEncode(credentials.clientId)
        let encodedSecret = formEncode(credentials.clientSecret)
        let body = "grant_type=client_credentials&client_id=\(encodedId)&client_secret=\(encodedSecret)"
        request.httpBody = body.data(using: .utf8)

        let (data, response) = try await fetcher(request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = (json["access_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !accessToken.isEmpty else {
            return nil
        }

        let expiresIn: TimeInterval
        if let seconds = json["expires_in"] as? Double, seconds > 0 {
            expiresIn = seconds
        } else if let seconds = json["expires_in"] as? Int, seconds > 0 {
            expiresIn = TimeInterval(seconds)
        } else {
            expiresIn = 3600
        }

        return TokenResult(
            token: accessToken,
            expiresAt: Date().addingTimeInterval(expiresIn)
        )
    }

    private static let unreservedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private static func formEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreservedCharacters) ?? value
    }
}

public struct KickStreamProvider: StreamProvider {
    public static let oauthTokenEndpoint = URL(string: "https://id.kick.com/oauth/token")!
    public static let officialChannelsEndpoint = URL(string: "https://api.kick.com/public/v1/channels")!

    private static let browserUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    public let platform: StreamPlatform = .kick
    private let credentialsProvider: (@Sendable () async -> KickCredentials?)?
    private let tokenCache = KickTokenCache()

    public init(credentialsProvider: (@Sendable () async -> KickCredentials?)? = nil) {
        self.credentialsProvider = credentialsProvider
    }

    public init(credentials: KickCredentials?) {
        if let credentials = credentials {
            self.credentialsProvider = { credentials }
        } else {
            self.credentialsProvider = nil
        }
    }

    public func normalizeHandle(_ input: String) -> String? {
        WatchedChannel.normalizeHandle(input, for: .kick)
    }

    public func channelURL(for handle: String) -> URL? {
        guard let slug = normalizeHandle(handle) else { return nil }
        return URL(string: "https://kick.com/\(slug)")
    }

    public func watchURL(for channel: WatchedChannel, status: StreamStatus) -> URL? {
        channelURL(for: channel.handle)
    }

    public func fetchChannelState(
        for channel: WatchedChannel,
        fetcher: HTTPFetcher
    ) async throws -> ChannelFetchResult {
        guard let cleanSlug = normalizeHandle(channel.handle) else {
            return ChannelFetchResult(pageResult: .unrecognized)
        }

        if let rawCreds = await credentialsProvider?(),
           let creds = rawCreds.normalized {
            return try await fetchOfficialV1(
                slug: cleanSlug,
                credentials: creds,
                fetcher: fetcher
            )
        }

        return try await fetchPublicV2(slug: cleanSlug, fetcher: fetcher)
    }

    // MARK: - Private Fetchers

    private func fetchOfficialV1(
        slug: String,
        credentials: KickCredentials,
        fetcher: HTTPFetcher
    ) async throws -> ChannelFetchResult {
        guard let firstToken = try await tokenCache.token(for: credentials, fetcher: fetcher) else {
            return ChannelFetchResult(pageResult: .unrecognized)
        }

        let firstResult = try await sendOfficialChannelsRequest(slug: slug, token: firstToken, fetcher: fetcher)
        if firstResult.statusCode == 401 {
            await tokenCache.invalidate(matching: firstToken)
            guard let refreshedToken = try await tokenCache.token(for: credentials, fetcher: fetcher) else {
                return ChannelFetchResult(pageResult: .unrecognized)
            }
            let retryResult = try await sendOfficialChannelsRequest(slug: slug, token: refreshedToken, fetcher: fetcher)
            guard (200...299).contains(retryResult.statusCode) else {
                return ChannelFetchResult(pageResult: .unrecognized)
            }
            return KickResponseParser.parseOfficialV1(data: retryResult.data, fallbackSlug: slug)
        }

        guard (200...299).contains(firstResult.statusCode) else {
            return ChannelFetchResult(pageResult: .unrecognized)
        }
        return KickResponseParser.parseOfficialV1(data: firstResult.data, fallbackSlug: slug)
    }

    private func sendOfficialChannelsRequest(
        slug: String,
        token: String,
        fetcher: HTTPFetcher
    ) async throws -> (statusCode: Int, data: Data) {
        var components = URLComponents(url: Self.officialChannelsEndpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "slug", value: slug)]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await fetcher(request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (statusCode, data)
    }

    private func fetchPublicV2(
        slug: String,
        fetcher: HTTPFetcher
    ) async throws -> ChannelFetchResult {
        guard let encodedSlug = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://kick.com/api/v2/channels/\(encodedSlug)") else {
            return ChannelFetchResult(pageResult: .unrecognized)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("https://kick.com/\(encodedSlug)", forHTTPHeaderField: "Referer")

        let (data, response) = try await fetcher(request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return ChannelFetchResult(pageResult: .unrecognized)
        }

        return KickResponseParser.parsePublicV2(data: data)
    }
}
