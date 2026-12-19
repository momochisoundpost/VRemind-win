import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import VRemindCore

@Suite struct RumbleStreamProviderTests {
    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    @Test func testRumblePageParserLiveCard() {
        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
          <title>SomeCreator - Rumble</title>
          <meta property="og:site_name" content="Rumble">
          <meta property="og:title" content="SomeCreator">
          <meta property="og:image" content="https://1a-1791.com/video/s8/1/a/b/avatar.jpg">
        </head>
        <body>
          <div class="channel-header--title"><h1>SomeCreator</h1></div>
          <ol class="videostream__list">
            <li class="videostream thumbnail__grid--item">
              <div class="videostream__badge videostream__status videostream__status--live">LIVE</div>
              <a class="videostream__link link" href="/v5xyz99-chill-fallback-stream.html">
                <h3 class="thumbnail__title">Chill &amp; Late Stream</h3>
              </a>
              <time datetime="2026-11-12T21:00:00Z"></time>
            </li>
          </ol>
        </body>
        </html>
        """

        let expectedDate = Self.isoFormatter.date(from: "2026-11-12T21:00:00Z")
        #expect(RumblePageParser.parse(html: html) == .live(
            videoId: "v5xyz99-chill-fallback-stream.html",
            title: "Chill & Late Stream",
            startedAt: expectedDate
        ))
        #expect(RumblePageParser.extractChannelTitle(from: html) == "SomeCreator")
        #expect(RumblePageParser.extractAvatarURL(from: html) == URL(string: "https://1a-1791.com/video/s8/1/a/b/avatar.jpg"))
    }

    @Test func testRumblePageParserNestedDivCardDoesNotTruncateBeforeLink() {
        let html = """
        <!DOCTYPE html>
        <html>
        <head><meta property="og:site_name" content="Rumble"><title>SomeCreator - Rumble</title></head>
        <body>
          <div class="videostream thumbnail__grid--item">
            <div class="videostream__badge videostream__status--live">LIVE</div>
            <a class="videostream__link" href="/v5nested-stream.html">
              <h3 class="thumbnail__title">Nested Live Card</h3>
            </a>
            <time datetime="2026-11-12T22:00:00Z"></time>
          </div>
        </body>
        </html>
        """

        let expectedDate = Self.isoFormatter.date(from: "2026-11-12T22:00:00Z")
        #expect(RumblePageParser.parse(html: html) == .live(
            videoId: "v5nested-stream.html",
            title: "Nested Live Card",
            startedAt: expectedDate
        ))
    }

    @Test func testRumblePageParserUpcomingCard() {
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
          <meta property="og:site_name" content="Rumble">
          <meta property="og:title" content="SomeCreator on Rumble">
        </head>
        <body>
          <article class="videostream">
            <span class="videostream__status--upcoming">UPCOMING</span>
            <a href="/v5upc01-qna-waiting-room.html"><h3 class="thumbnail__title">Q&amp;A Waiting Room</h3></a>
            <time datetime="2026-11-13T18:00:00+00:00"></time>
          </article>
        </body>
        </html>
        """

        let expectedDate = Self.isoFormatter.date(from: "2026-11-13T18:00:00Z")
        #expect(RumblePageParser.parse(html: html) == .upcoming(
            videoId: "v5upc01-qna-waiting-room.html",
            title: "Q&A Waiting Room",
            scheduledStartTime: expectedDate
        ))
        #expect(RumblePageParser.extractChannelTitle(from: html) == "SomeCreator")
    }

    @Test func testRumblePageParserOfflineIgnoresLiveWordInVODTitle() {
        // Review Focus #5: VOD with "Live" in title must NOT trigger .live without a live badge
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
          <meta property="og:site_name" content="Rumble">
          <meta property="og:title" content="SomeCreator - Rumble">
          <meta property="og:image" content="https://rumble.com/i/rumble-logo-default.png">
        </head>
        <body>
          <div class="channel-header">
            <img class="channel-header--img" src="https://1a-1791.com/video/fwe2/creator-pic.jpeg" alt="SomeCreator">
            <h1>SomeCreator</h1>
          </div>
          <div class="videostream">
            <span class="videostream__status--duration">02:14:09</span>
            <a href="/v5old00-saturday-live-stream-archive.html">
              <h3 class="thumbnail__title">Saturday Live Stream Archive</h3>
            </a>
          </div>
        </body>
        </html>
        """

        let expectedAvatar = URL(string: "https://1a-1791.com/video/fwe2/creator-pic.jpeg")
        #expect(RumblePageParser.parse(html: html) == .notLive(channelTitle: "SomeCreator", avatarURL: expectedAvatar))
    }

    @Test func testRumblePageParserCloudflareAndUnrecognizedHTML() {
        // Review Focus #1: Cloudflare 200/403 challenge HTML -> .unrecognized
        let cfHTML = """
        <!DOCTYPE html>
        <html><head><title>Just a moment...</title></head>
        <body><div class="cf-browser-verification">Enable JavaScript and cookies to continue</div></body></html>
        """
        #expect(RumblePageParser.parse(html: cfHTML) == .unrecognized)
        #expect(RumblePageParser.parse(html: "<html><body>Hello World</body></html>") == .unrecognized)
    }

    @Test func testRumbleStreamProvider404FallbackAnd403Handling() async throws {
        let provider = RumbleStreamProvider()
        let channel = WatchedChannel(
            id: "rumble:c/somecreator",
            platform: .rumble,
            name: "SomeCreator",
            handle: "c/somecreator"
        )

        actor URLTracker {
            var urls: [URL] = []
            func append(_ url: URL) { urls.append(url) }
        }
        let tracker = URLTracker()

        let offlineHTML = """
        <html><head><meta property="og:site_name" content="Rumble"><title>SomeCreator - Rumble</title></head>
        <body><div class="channel-header"><h1>SomeCreator</h1></div></body></html>
        """.data(using: .utf8)!

        let fallbackFetcher: HTTPFetcher = { request in
            let url = request.url!
            await tracker.append(url)
            if url.path.hasSuffix("/livestreams") {
                return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
            }
            return (offlineHTML, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let result = try await provider.fetchChannelState(for: channel, fetcher: fallbackFetcher)
        #expect(result.pageResult == .notLive(channelTitle: "SomeCreator", avatarURL: nil))
        #expect(await tracker.urls == [
            URL(string: "https://rumble.com/c/somecreator/livestreams")!,
            URL(string: "https://rumble.com/c/somecreator")!
        ])

        let forbiddenFetcher: HTTPFetcher = { request in
            (Data(), HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!)
        }
        #expect(try await provider.fetchChannelState(for: channel, fetcher: forbiddenFetcher).pageResult == .unrecognized)

        // URL helpers
        #expect(provider.channelURL(for: "c/somecreator") == URL(string: "https://rumble.com/c/somecreator"))
        #expect(provider.channelURL(for: "user/someuser") == URL(string: "https://rumble.com/user/someuser"))
        #expect(provider.watchURL(
            for: channel,
            status: .live(videoId: "v5xyz99-chill-fallback-stream.html", title: "Live", startedAt: nil)
        ) == URL(string: "https://rumble.com/v5xyz99-chill-fallback-stream.html"))
        #expect(provider.watchURL(for: channel, status: .offline(lastStreamedAt: nil)) == URL(string: "https://rumble.com/c/somecreator"))
    }
}
