import Foundation
import Testing
@testable import VRemindCore

@Suite struct PlatformAndChannelTests {
    @Test func testLegacyWatchedChannelDecodesAsYouTubeAndMigratesID() throws {
        let json = """
        {
            "id": "@bukancaitlyn",
            "name": "Caitlyn Momochi",
            "handle": "@bukancaitlyn",
            "lastNotifiedVideoId": "vid1"
        }
        """.data(using: .utf8)!

        let channel = try JSONDecoder().decode(WatchedChannel.self, from: json)
        #expect(channel.platform == .youtube)
        #expect(channel.id == "youtube:@bukancaitlyn")
        #expect(channel.handle == "@bukancaitlyn")
        #expect(channel.name == "Caitlyn Momochi")
        #expect(channel.lastNotifiedVideoId == "vid1")
    }

    @Test func testWatchedChannelCodableRoundTripWithPlatform() throws {
        let channel = WatchedChannel(
            id: "twitch:ironmouse",
            platform: .twitch,
            name: "ironmouse",
            handle: "ironmouse",
            avatarURL: URL(string: "https://example.com/ironmouse.jpg"),
            lastNotifiedVideoId: "stream123",
            lastNotifiedUpcomingId: nil,
            lastStreamedAt: Date(timeIntervalSince1970: 1700000000)
        )

        let data = try JSONEncoder().encode(channel)
        let decoded = try JSONDecoder().decode(WatchedChannel.self, from: data)

        #expect(decoded == channel)
        #expect(decoded.id == "twitch:ironmouse")
        #expect(decoded.platform == .twitch)
        #expect(decoded.handle == "ironmouse")
        #expect(decoded.name == "ironmouse")
        #expect(decoded.avatarURL == URL(string: "https://example.com/ironmouse.jpg"))
        #expect(decoded.lastNotifiedVideoId == "stream123")
        #expect(decoded.lastStreamedAt == Date(timeIntervalSince1970: 1700000000))
    }

    @Test func testMakeIDSeparatesSameHandleAcrossPlatforms() {
        let ytID = WatchedChannel.makeID(platform: .youtube, handle: "@ironmouse")
        let twitchID = WatchedChannel.makeID(platform: .twitch, handle: "ironmouse")
        #expect(ytID != twitchID)
        #expect(ytID == "youtube:@ironmouse")
        #expect(twitchID == "twitch:ironmouse")
        #expect(WatchedChannel.makeID(platform: .twitch, handle: "IronMouse") == "twitch:ironmouse")
    }

    @Test func testTwitchHandleNormalization() {
        #expect(WatchedChannel.normalizeHandle("ironmouse", for: .twitch) == "ironmouse")
        #expect(WatchedChannel.normalizeHandle("@IronMouse", for: .twitch) == "ironmouse")
        #expect(WatchedChannel.normalizeHandle("https://www.twitch.tv/IronMouse", for: .twitch) == "ironmouse")
        #expect(WatchedChannel.normalizeHandle("twitch.tv/ironmouse/schedule?foo=1", for: .twitch) == "ironmouse")

        // Rejections
        #expect(WatchedChannel.normalizeHandle("", for: .twitch) == nil)
        #expect(WatchedChannel.normalizeHandle("bad-dash", for: .twitch) == nil)
        #expect(WatchedChannel.normalizeHandle("user name", for: .twitch) == nil)
        #expect(WatchedChannel.normalizeHandle("https://twitch.tv/", for: .twitch) == nil)
        #expect(WatchedChannel.normalizeHandle("https://twitch.tv/directory/following", for: .twitch) == nil)
        let twentySixChars = String(repeating: "a", count: 26)
        #expect(WatchedChannel.normalizeHandle(twentySixChars, for: .twitch) == nil)
    }

    @Test func testDetectPlatformAndHandleFromURL() {
        let twitchResult = WatchedChannel.detectPlatformAndHandle(from: "https://twitch.tv/ironmouse")
        #expect(twitchResult?.platform == .twitch)
        #expect(twitchResult?.handle == "ironmouse")

        let ytResult = WatchedChannel.detectPlatformAndHandle(from: "https://youtube.com/@bukancaitlyn")
        #expect(ytResult?.platform == .youtube)
        #expect(ytResult?.handle == "@bukancaitlyn")

        let bareResult = WatchedChannel.detectPlatformAndHandle(from: "ironmouse")
        #expect(bareResult == nil)
    }

    @Test func testStreamPlatformProperties() {
        #expect(StreamPlatform.youtube.displayName == "YouTube")
        #expect(StreamPlatform.twitch.displayName == "Twitch")
        #expect(StreamPlatform.kick.displayName == "Kick")
        #expect(StreamPlatform.rumble.displayName == "Rumble")
        #expect(StreamPlatform.allCases == [.youtube, .twitch, .kick, .rumble])
    }

    @Test func testKickHandleNormalization() {
        #expect(WatchedChannel.normalizeHandle("xQc", for: .kick) == "xqc")
        #expect(WatchedChannel.normalizeHandle("@xQc_123-a", for: .kick) == "xqc_123-a")
        #expect(WatchedChannel.normalizeHandle("https://kick.com/xQc", for: .kick) == "xqc")
        #expect(WatchedChannel.normalizeHandle("https://www.kick.com/xQc/videos?sort=date", for: .kick) == "xqc")
        #expect(WatchedChannel.normalizeHandle("m.kick.com/xQc", for: .kick) == "xqc")

        // Rejections
        #expect(WatchedChannel.normalizeHandle("", for: .kick) == nil)
        #expect(WatchedChannel.normalizeHandle("bad space", for: .kick) == nil)
        #expect(WatchedChannel.normalizeHandle("bad.dot", for: .kick) == nil)
        #expect(WatchedChannel.normalizeHandle("https://kick.com/", for: .kick) == nil)
        #expect(WatchedChannel.normalizeHandle("https://kick.com/categories", for: .kick) == nil)
        #expect(WatchedChannel.normalizeHandle("https://kick.com/api/v2/channels/xqc", for: .kick) == nil)
        #expect(WatchedChannel.normalizeHandle("https://kick.com/video/12345", for: .kick) == nil)
        #expect(WatchedChannel.normalizeHandle(String(repeating: "a", count: 51), for: .kick) == nil)
    }

    @Test func testRumbleHandleNormalization() {
        #expect(WatchedChannel.normalizeHandle("SomeCreator", for: .rumble) == "c/somecreator")
        #expect(WatchedChannel.normalizeHandle("@SomeCreator", for: .rumble) == "c/somecreator")
        #expect(WatchedChannel.normalizeHandle("c/SomeCreator", for: .rumble) == "c/somecreator")
        #expect(WatchedChannel.normalizeHandle("user/SomeUser_1.2-a", for: .rumble) == "user/someuser_1.2-a")
        #expect(WatchedChannel.normalizeHandle("https://rumble.com/c/SomeCreator", for: .rumble) == "c/somecreator")
        #expect(WatchedChannel.normalizeHandle("https://www.rumble.com/c/SomeCreator/livestreams", for: .rumble) == "c/somecreator")
        #expect(WatchedChannel.normalizeHandle("rumble.com/user/SomeUser?page=2", for: .rumble) == "user/someuser")

        // Rejections (including Review Focus #4: single-video watch and embed URLs)
        #expect(WatchedChannel.normalizeHandle("", for: .rumble) == nil)
        #expect(WatchedChannel.normalizeHandle("c/", for: .rumble) == nil)
        #expect(WatchedChannel.normalizeHandle("user/", for: .rumble) == nil)
        #expect(WatchedChannel.normalizeHandle("bad space", for: .rumble) == nil)
        #expect(WatchedChannel.normalizeHandle("https://rumble.com/", for: .rumble) == nil)
        #expect(WatchedChannel.normalizeHandle("https://rumble.com/browse", for: .rumble) == nil)
        #expect(WatchedChannel.normalizeHandle("https://rumble.com/v5abc12-chill-stream.html", for: .rumble) == nil)
        #expect(WatchedChannel.normalizeHandle("https://rumble.com/v5abc12", for: .rumble) == nil)
        #expect(WatchedChannel.normalizeHandle("https://rumble.com/embed/v5abc12/", for: .rumble) == nil)
    }

    @Test func testDetectKickAndRumbleFromURL() {
        let kick = WatchedChannel.detectPlatformAndHandle(from: "https://kick.com/SomeStreamer")
        #expect(kick?.platform == .kick)
        #expect(kick?.handle == "somestreamer")
        #expect(WatchedChannel.makeID(platform: .kick, handle: "SomeStreamer") == "kick:somestreamer")

        let rumbleC = WatchedChannel.detectPlatformAndHandle(from: "https://rumble.com/c/SomeCreator")
        #expect(rumbleC?.platform == .rumble)
        #expect(rumbleC?.handle == "c/somecreator")
        #expect(WatchedChannel.makeID(platform: .rumble, handle: "c/SomeCreator") == "rumble:c/somecreator")

        let rumbleUser = WatchedChannel.detectPlatformAndHandle(from: "https://www.rumble.com/user/SomeUser")
        #expect(rumbleUser?.platform == .rumble)
        #expect(rumbleUser?.handle == "user/someuser")

        #expect(WatchedChannel.detectPlatformAndHandle(from: "https://rumble.com/v5abc12-stream.html") == nil)
    }
}
