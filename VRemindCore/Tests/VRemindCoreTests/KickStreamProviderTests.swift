import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import VRemindCore

@Suite struct KickStreamProviderTests {
    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    @Test func testParseOfficialV1LiveSynthesizesDeterministicVideoId() {
        let json = """
        {
          "data": [
            {
              "broadcaster_user_id": 123,
              "slug": "xqc",
              "stream_title": "Late Night Variety",
              "banner_picture": "https://files.kick.com/images/user/123/banner.webp",
              "stream": {
                "is_live": true,
                "viewer_count": 4200,
                "start_time": "2026-11-12T20:00:00Z"
              }
            }
          ],
          "message": "OK"
        }
        """.data(using: .utf8)!

        let expectedDate = Self.isoFormatter.date(from: "2026-11-12T20:00:00Z")
        let result = KickResponseParser.parseOfficialV1(data: json, fallbackSlug: "xqc")

        #expect(result.pageResult == .live(
            videoId: "kick:xqc:2026-11-12T20:00:00Z",
            title: "Late Night Variety",
            startedAt: expectedDate
        ))
        #expect(result.channelTitle == "xqc")
    }

    @Test func testParseOfficialV1OfflineAndEmptyData() {
        let offlineJSON = """
        {
          "data": [
            {
              "broadcaster_user_id": 123,
              "slug": "xqc",
              "stream_title": "Last Title",
              "stream": {
                "is_live": false,
                "start_time": null
              }
            }
          ]
        }
        """.data(using: .utf8)!

        let offlineResult = KickResponseParser.parseOfficialV1(data: offlineJSON, fallbackSlug: "xqc")
        #expect(offlineResult.pageResult == .notLive(channelTitle: "xqc", avatarURL: nil))
        #expect(offlineResult.channelTitle == "xqc")

        let emptyJSON = #"{"data": []}"#.data(using: .utf8)!
        #expect(KickResponseParser.parseOfficialV1(data: emptyJSON, fallbackSlug: "xqc").pageResult == .unrecognized)
    }

    @Test func testParsePublicV2LiveAndOffline() {
        let liveJSON = """
        {
          "id": 99,
          "slug": "xqc",
          "user": {
            "username": "xQc",
            "profile_pic": "https://files.kick.com/images/user/99/profile.webp"
          },
          "livestream": {
            "id": 777888,
            "is_live": true,
            "session_title": "Fallback Stream Live!",
            "start_time": "2026-11-12 20:00:00"
          }
        }
        """.data(using: .utf8)!

        let expectedDate = Self.isoFormatter.date(from: "2026-11-12T20:00:00Z")
        let liveResult = KickResponseParser.parsePublicV2(data: liveJSON)
        #expect(liveResult.pageResult == .live(
            videoId: "777888",
            title: "Fallback Stream Live!",
            startedAt: expectedDate
        ))
        #expect(liveResult.channelTitle == "xQc")
        #expect(liveResult.avatarURL == URL(string: "https://files.kick.com/images/user/99/profile.webp"))

        let offlineJSON = """
        {
          "id": 99,
          "slug": "xqc",
          "user": {
            "username": "xQc",
            "profile_pic": "https://files.kick.com/images/user/99/profile.webp"
          },
          "livestream": null
        }
        """.data(using: .utf8)!

        let expectedAvatar = URL(string: "https://files.kick.com/images/user/99/profile.webp")
        let offlineResult = KickResponseParser.parsePublicV2(data: offlineJSON)
        #expect(offlineResult.pageResult == .notLive(channelTitle: "xQc", avatarURL: expectedAvatar))
        #expect(offlineResult.channelTitle == "xQc")
        #expect(offlineResult.avatarURL == expectedAvatar)
    }

    @Test func testParsePublicV2CloudflareHTMLReturnsUnrecognized() {
        // Review Focus #1: Cloudflare challenge HTML (even if returned with 200) must be .unrecognized
        let cfHTML = """
        <!DOCTYPE html>
        <html><head><title>Just a moment...</title></head>
        <body><div id="cf-browser-verification">Checking your browser</div></body></html>
        """.data(using: .utf8)!

        #expect(KickResponseParser.parsePublicV2(data: cfHTML).pageResult == .unrecognized)
        #expect(KickResponseParser.parseOfficialV1(data: cfHTML, fallbackSlug: "xqc").pageResult == .unrecognized)
    }

    @Test func testKickStreamProviderOfficialOAuthFormEncodingAndConcurrencyCoalescing() async throws {
        // Review Focus #2 (+, &, = in secret) & Review Focus #3 (single-flight token fetch)
        let creds = KickCredentials(clientId: "  id_123  ", clientSecret: "sec+ret&val=99")
        let provider = KickStreamProvider(credentials: creds)

        actor Counter {
            var tokenCalls = 0
            var capturedTokenBody: String?
            var channelCalls = 0
            func recordToken(body: String?) {
                tokenCalls += 1
                capturedTokenBody = body
            }
            func recordChannel() { channelCalls += 1 }
        }
        let counter = Counter()

        let fetcher: HTTPFetcher = { request in
            let url = request.url!
            if url == KickStreamProvider.oauthTokenEndpoint {
                let bodyStr = request.httpBody.flatMap { String(data: $0, encoding: .utf8) }
                await counter.recordToken(body: bodyStr)
                try await Task.sleep(nanoseconds: 30_000_000)
                let tokenJSON = #"{"access_token":"tok_abc","token_type":"Bearer","expires_in":3600}"#.data(using: .utf8)!
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (tokenJSON, resp)
            } else {
                await counter.recordChannel()
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok_abc")
                let slug = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "slug" })?.value ?? "unknown"
                let payload = """
                {"data":[{"broadcaster_user_id":1,"slug":"\(slug)","stream_title":"Live \(slug)","stream":{"is_live":true,"start_time":"2026-11-12T20:00:00Z"}}]}
                """.data(using: .utf8)!
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (payload, resp)
            }
        }

        let channels = ["alpha", "beta", "gamma"].map {
            WatchedChannel(id: "kick:\($0)", platform: .kick, name: $0, handle: $0)
        }

        try await withThrowingTaskGroup(of: ChannelFetchResult.self) { group in
            for ch in channels {
                group.addTask { try await provider.fetchChannelState(for: ch, fetcher: fetcher) }
            }
            for try await res in group {
                if case .live = res.pageResult {} else {
                    #expect(Bool(false), "Expected live result")
                }
            }
        }

        #expect(await counter.tokenCalls == 1)
        #expect(await counter.channelCalls == 3)
        let body = await counter.capturedTokenBody ?? ""
        #expect(body.contains("client_id=id_123"))
        #expect(body.contains("client_secret=sec%2Bret%26val%3D99"))
    }

    @Test func testKickStreamProvider401RefreshesTokenOnce() async throws {
        let provider = KickStreamProvider(credentials: KickCredentials(clientId: "cid", clientSecret: "csec"))

        actor State {
            var tokenCount = 0
            var apiAttempts = 0
            func nextToken() -> String {
                tokenCount += 1
                return "token_\(tokenCount)"
            }
            func nextAttempt() -> Int {
                apiAttempts += 1
                return apiAttempts
            }
        }
        let state = State()

        let fetcher: HTTPFetcher = { request in
            if request.url == KickStreamProvider.oauthTokenEndpoint {
                let tok = await state.nextToken()
                let data = #"{"access_token":"\#(tok)","expires_in":3600}"#.data(using: .utf8)!
                return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            let attempt = await state.nextAttempt()
            if attempt == 1 {
                return (Data(), HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!)
            }
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token_2")
            let data = #"{"data":[{"slug":"xqc","stream":{"is_live":false}}]}"#.data(using: .utf8)!
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let ch = WatchedChannel(id: "kick:xqc", platform: .kick, name: "xqc", handle: "xqc")
        let result = try await provider.fetchChannelState(for: ch, fetcher: fetcher)
        #expect(result.pageResult == .notLive(channelTitle: "xqc", avatarURL: nil))
        #expect(await state.tokenCount == 2)
    }

    @Test func testKickStreamProviderKeylessFallbackAnd403Unrecognized() async throws {
        // Whitespace-only credentials must behave as keyless fallback (Review Focus #2)
        let provider = KickStreamProvider(credentials: KickCredentials(clientId: "   ", clientSecret: "\n"))
        let ch = WatchedChannel(id: "kick:xqc", platform: .kick, name: "xqc", handle: "xqc")

        let fetcher403: HTTPFetcher = { request in
            #expect(request.url == URL(string: "https://kick.com/api/v2/channels/xqc"))
            let resp = HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!
            return ("Forbidden".data(using: .utf8)!, resp)
        }

        let blocked = try await provider.fetchChannelState(for: ch, fetcher: fetcher403)
        #expect(blocked.pageResult == .unrecognized)

        #expect(provider.channelURL(for: "@xQc") == URL(string: "https://kick.com/xqc"))
        #expect(provider.watchURL(for: ch, status: .live(videoId: "1", title: "T", startedAt: nil)) == URL(string: "https://kick.com/xqc"))
    }

    @Test func testKickTokenCacheIsolatesConcurrentCredentialRotation() async throws {
        let credsA = KickCredentials(clientId: "client_a", clientSecret: "secret_a")
        let credsB = KickCredentials(clientId: "client_b", clientSecret: "secret_b")

        actor RotationState {
            var tokenCallsByClient: [String: Int] = [:]
            var authHeadersBySlug: [String: String] = [:]

            func recordToken(clientId: String) {
                tokenCallsByClient[clientId, default: 0] += 1
            }

            func recordAuth(slug: String, header: String?) {
                authHeadersBySlug[slug] = header ?? ""
            }
        }
        let state = RotationState()

        actor CredentialBox {
            var current: KickCredentials = KickCredentials(clientId: "client_a", clientSecret: "secret_a")
            func next(for callIndex: Int) -> KickCredentials {
                callIndex == 0 ? current : KickCredentials(clientId: "client_b", clientSecret: "secret_b")
            }
        }
        let credBox = CredentialBox()

        actor CallIndex {
            var count = 0
            func next() -> Int {
                defer { count += 1 }
                return count
            }
        }
        let callIndex = CallIndex()

        let provider = KickStreamProvider(credentialsProvider: {
            let idx = await callIndex.next()
            return await credBox.next(for: idx)
        })

        let fetcher: HTTPFetcher = { request in
            let url = request.url!
            if url == KickStreamProvider.oauthTokenEndpoint {
                let body = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                if body.contains("client_id=client_a") {
                    await state.recordToken(clientId: "client_a")
                    try await Task.sleep(nanoseconds: 40_000_000)
                    let data = #"{"access_token":"tok_A","expires_in":3600}"#.data(using: .utf8)!
                    return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                } else {
                    await state.recordToken(clientId: "client_b")
                    try await Task.sleep(nanoseconds: 60_000_000)
                    let data = #"{"access_token":"tok_B","expires_in":3600}"#.data(using: .utf8)!
                    return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
            }

            let slug = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "slug" })?.value ?? ""
            await state.recordAuth(slug: slug, header: request.value(forHTTPHeaderField: "Authorization"))
            let data = """
            {"data":[{"slug":"\(slug)","stream":{"is_live":false}}]}
            """.data(using: .utf8)!
            return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let chA = WatchedChannel(id: "kick:ch_a", platform: .kick, name: "ch_a", handle: "ch_a")
        let chB1 = WatchedChannel(id: "kick:ch_b1", platform: .kick, name: "ch_b1", handle: "ch_b1")
        let chB2 = WatchedChannel(id: "kick:ch_b2", platform: .kick, name: "ch_b2", handle: "ch_b2")

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { _ = try await provider.fetchChannelState(for: chA, fetcher: fetcher) }
            group.addTask {
                try await Task.sleep(nanoseconds: 10_000_000)
                _ = try await provider.fetchChannelState(for: chB1, fetcher: fetcher)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 20_000_000)
                _ = try await provider.fetchChannelState(for: chB2, fetcher: fetcher)
            }
            try await group.waitForAll()
        }

        #expect(await state.tokenCallsByClient[credsA.clientId] == 1)
        #expect(await state.tokenCallsByClient[credsB.clientId] == 1)
        #expect(await state.authHeadersBySlug["ch_a"] == "Bearer tok_A")
        #expect(await state.authHeadersBySlug["ch_b1"] == "Bearer tok_B")
        #expect(await state.authHeadersBySlug["ch_b2"] == "Bearer tok_B")
    }
}
