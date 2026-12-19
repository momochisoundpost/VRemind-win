# Kick & Rumble Stream Providers Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add zero-dependency Kick (Official OAuth 2.1 API v1 with keyless v2 fallback) and Rumble (keyless `/c/` and `/user/` HTML scraping) stream providers to `VRemindCore` while lowering the Darwin deployment floor to macOS 10.15+ alongside Windows 10 1809+.

**Architecture:** Extend `StreamPlatform` and `WatchedChannel` with canonical `.kick` (`kick:<slug>`) and `.rumble` (`rumble:c/<name>` / `rumble:user/<name>`) identity and URL detection, then implement pure-`Foundation` parsers (`KickResponseParser`, `RumblePageParser`) and `StreamProvider` conformers (`KickStreamProvider` backed by an internal single-flight `KickTokenCache` actor, and `RumbleStreamProvider` with `/livestreams` -> channel-root `404` fallback). Unify `StreamMonitorEngine.defaultFetcher` on continuation-wrapped `URLSession.dataTask` so `Package.swift` builds cleanly from macOS 10.15+ and Windows 10 1809+ without third-party dependencies.

**Tech Stack:** Swift 5.9+ / Swift 6 toolchain, `Foundation` (`FoundationNetworking` on Windows/Linux, `ObjectiveC` `autoreleasepool` on Darwin), Swift Testing (`import Testing`).

**Spec:** `docs/superpowers/specs/2026-12-18-kick-rumble-providers-design.md`

## Global Constraints

- Zero third-party dependencies: `Package.swift` must declare zero external `.package(...)` dependencies.
- Strict import boundary in `Sources/VRemindCore/`: only `Foundation`, `#if canImport(FoundationNetworking)`, and `#if canImport(ObjectiveC)` (`testVRemindCorePortabilityZeroForbiddenImports` must pass).
- OS floor: macOS 10.15+ (`.macOS(.v10_15)` in `Package.swift`) and Windows 10 1809+ (plus Linux). Do not use `URLSession.data(for:)` (macOS 12+) or Swift `Regex` literals / `RegexComponent` (macOS 13+); use `NSRegularExpression` or string scanning and `ISO8601DateFormatter` / `DateFormatter`. Do not add `unsafeFlags` to `Package.swift` (breaks semver SPM consumers); on Windows hosts with Swift 6.0.x + Windows SDK 10.0.26100.0, run `swift test -Xcc -D__MM_MALLOC_H` to avoid the SDK `ucrt`/`_Builtin_intrinsics` header module cycle.
- Swift 6 strict concurrency: all public types and stored closures must be `Sendable`; mutable OAuth token state must be isolated inside an `actor`.
- Anti-goal — never clobber cached stream history on blocks: HTTP `403`, `429`, `5xx`, or Cloudflare challenge HTML (even with HTTP `200`) must return `LivePageResult.unrecognized`, never `.notLive`.
- Anti-goal — never store OAuth secrets in `AppSettings`: `AppSettings.swift` must remain untouched; `KickCredentials` are injected into `KickStreamProvider`.
- Zero live network access in unit tests: inject mock `HTTPFetcher` closures and deterministic JSON/HTML fixtures.

## Review Focus

1. **Cloudflare challenge HTML returned with HTTP `200` or `403` on Kick `v2` or Rumble:** Both `KickResponseParser.parsePublicV2` and `RumblePageParser.parse` must classify `<!DOCTYPE html>...<title>Just a moment...</title>...cf-browser-verification` as `.unrecognized` (never `.notLive`).
2. **Kick OAuth credentials with surrounding whitespace or reserved form characters (`+`, `&`, `=`):** Whitespace-only `clientId`/`clientSecret` must fall back to keyless `v2` mode; real secrets containing `+`, `&`, or `=` must be strictly percent-encoded in the `application/x-www-form-urlencoded` token request body rather than corrupting form fields.
3. **Concurrent batch polling against `KickStreamProvider` with cold token cache:** When `StreamMonitorEngine` polls multiple Kick channels concurrently, simultaneous `fetchChannelState` calls must coalesce into one `POST https://id.kick.com/oauth/token` request via single-flight in `KickTokenCache`.
4. **Rumble video watch/embed URLs pasted as channel inputs:** `WatchedChannel.normalizeHandle(_:for: .rumble)` and `detectPlatformAndHandle(from:)` must reject single-video watch URLs (`https://rumble.com/v5abc12-stream-title.html`, `https://rumble.com/v5abc12`) and `/embed/...` paths instead of misclassifying them as `c/v5abc12...`.
5. **Rumble offline channel page containing VOD titles with the word `"Live"`:** An offline Rumble channel listing an archived VOD titled `"Saturday Live Stream Archive"` (without a live badge class/attribute) must return `.notLive`, not `.live`.

---

## File Map

- Modify: `Package.swift` — lower Darwin platform floor to `.macOS(.v10_15)`.
- Modify: `Sources/VRemindCore/Services/StreamMonitorEngine.swift` — use continuation-based `session.dataTask(with:)` in `defaultFetcher` on all platforms.
- Modify: `Sources/VRemindCore/Models/StreamPlatform.swift` — add `.kick` and `.rumble` cases.
- Modify: `Sources/VRemindCore/Models/WatchedChannel.swift` — add Kick and Rumble handle normalization and URL detection.
- Create: `Sources/VRemindCore/Providers/KickResponseParser.swift` — parse Official Kick v1 and Public Web v2 JSON payloads.
- Create: `Sources/VRemindCore/Providers/KickStreamProvider.swift` — `KickCredentials`, `KickTokenCache` actor, and `KickStreamProvider`.
- Create: `Sources/VRemindCore/Providers/RumblePageParser.swift` — parse Rumble `/livestreams` and channel HTML pages.
- Create: `Sources/VRemindCore/Providers/RumbleStreamProvider.swift` — `RumbleStreamProvider` with `/livestreams` -> channel URL `404` fallback.
- Modify: `Sources/VRemindCore/Providers/StreamProvider.swift` — register Kick and Rumble in `StreamProviderRegistry.default` and add `makeDefault(kickCredentialsProvider:)`.
- Modify: `Tests/VRemindCoreTests/StreamMonitorEngineTests.swift` — add missing `#if canImport(FoundationNetworking)` import so tests compile on Windows and Linux.
- Modify: `Tests/VRemindCoreTests/PlatformAndChannelTests.swift` — unit tests for `.kick` and `.rumble` platform identity, normalization, and URL detection.
- Create: `Tests/VRemindCoreTests/KickStreamProviderTests.swift` — unit tests for `KickResponseParser` and `KickStreamProvider`.
- Create: `Tests/VRemindCoreTests/RumbleStreamProviderTests.swift` — unit tests for `RumblePageParser` and `RumbleStreamProvider`.
- Modify: `Tests/VRemindCoreTests/StreamProviderRegistryTests.swift` — registry lookup and watch/channel URL tests for all four platforms.
- Modify: `docs/PROVIDERS.md` and `README.md` — document Kick, Rumble, and macOS 10.15+ / Windows 10 1809+ portability.

---

### Task 1: Platform Floor (`macOS 10.15+`) & Kick/Rumble Identity (`StreamPlatform` + `WatchedChannel`)

**Files:**
- Modify: `Package.swift`
- Modify: `Sources/VRemindCore/Services/StreamMonitorEngine.swift:48-67`
- Modify: `Sources/VRemindCore/Models/StreamPlatform.swift`
- Modify: `Sources/VRemindCore/Models/WatchedChannel.swift:91-227`
- Modify: `Tests/VRemindCoreTests/StreamMonitorEngineTests.swift:1-4`
- Test: `Tests/VRemindCoreTests/PlatformAndChannelTests.swift`

**Interfaces:**
- Consumes: existing `WatchedChannel.makeID(platform:handle:)`
- Produces:
  - `StreamPlatform.kick` (`rawValue == "kick"`, `displayName == "Kick"`)
  - `StreamPlatform.rumble` (`rawValue == "rumble"`, `displayName == "Rumble"`)
  - `WatchedChannel.normalizeHandle(_ input: String, for platform: StreamPlatform) -> String?` supporting `.kick` and `.rumble`
  - `WatchedChannel.detectPlatformAndHandle(from input: String) -> (platform: StreamPlatform, handle: String)?` recognizing Kick and Rumble URLs

- [ ] **Step 1: Fix Windows/Linux `FoundationNetworking` import in `StreamMonitorEngineTests.swift` and write failing tests in `Tests/VRemindCoreTests/PlatformAndChannelTests.swift`**

In `Tests/VRemindCoreTests/StreamMonitorEngineTests.swift`, add `#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif` right after `import Foundation` so `HTTPURLResponse` compiles on Windows/Linux.

Then in `Tests/VRemindCoreTests/PlatformAndChannelTests.swift`, update `testStreamPlatformProperties` to expect `[.youtube, .twitch, .kick, .rumble]` and add tests for Kick normalization, Rumble normalization (including Review Focus #4 rejecting `/v...` video watch URLs and `/embed/`), `makeID`, and `detectPlatformAndHandle`:

```swift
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
```

- [ ] **Step 2: Run test suite to verify failure**

Run: `swift test -Xcc -D__MM_MALLOC_H --filter PlatformAndChannelTests` (or `swift test --filter PlatformAndChannelTests` on macOS/Linux)
Expected: FAIL to compile (`Type 'StreamPlatform' has no member 'kick'` / `'rumble'`).

- [ ] **Step 3: Lower platform floor in `Package.swift` and `StreamMonitorEngine.defaultFetcher`, and implement `.kick` & `.rumble` in `StreamPlatform.swift` and `WatchedChannel.swift`**

1. In `Package.swift`: change `.macOS(.v12)` to `.macOS(.v10_15)`.
2. In `Sources/VRemindCore/Services/StreamMonitorEngine.swift`: replace the `#if canImport(FoundationNetworking) ... #else return try await session.data(for: req) #endif` split in `defaultFetcher` with the single continuation-wrapped `session.dataTask(with: req)` implementation for all platforms (so macOS 10.15–11 never calls macOS 12-only `session.data(for:)`).
3. In `Sources/VRemindCore/Models/StreamPlatform.swift`: add `case kick` (`"Kick"`) and `case rumble` (`"Rumble"`).
4. In `Sources/VRemindCore/Models/WatchedChannel.swift`:
   - Extend `normalizeHandle(_:for:)` and `detectPlatformAndHandle(from:)` for `.kick` (`kick.com`, `www.kick.com`, `m.kick.com`) and `.rumble` (`rumble.com`, `www.rumble.com`, `m.rumble.com`).
   - `normalizeKickHandle(_ input: String) -> String?`: strip leading `@`, accept valid Kick hosts (extracting first path segment), reject reserved paths (`categories`, `browse`, `following`, `search`, `settings`, `transactions`, `dashboard`, `terms-of-service`, `privacy-policy`, `api`, `video`), validate length `1...50` and characters `a-zA-Z0-9_-`, return lowercased slug.
   - `normalizeRumbleHandle(_ input: String) -> String?`:
     - When input is a URL (`://` or starts with `rumble.com/`, `www.rumble.com/`, `m.rumble.com/`): require host in `["rumble.com", "www.rumble.com", "m.rumble.com"]`, require first two path segments to be `("c", name)` or `("user", name)` — explicitly rejecting `/v...` single-video URLs, `/embed/...`, `/browse`, `/search`, `/account`, or 1-segment root paths.
     - When input is not a URL: accept `c/<name>`, `user/<name>`, or bare `<name>` / `@<name>` (defaulting bare names to `c/<name>`, while rejecting bare `v5...html` containing `.html` or extra `/`/`?`/`#`).
     - Validate `<name>` length `1...64` and characters `a-zA-Z0-9_.-`, returning `"c/\(name.lowercased())"` or `"user/\(name.lowercased())"`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test -Xcc -D__MM_MALLOC_H --filter PlatformAndChannelTests` (or `swift test --filter PlatformAndChannelTests` on macOS/Linux)
Expected: PASS (all tests in `PlatformAndChannelTests` pass).

- [ ] **Step 5: Commit**

```bash
git add Package.swift Sources/VRemindCore/Services/StreamMonitorEngine.swift Sources/VRemindCore/Models/StreamPlatform.swift Sources/VRemindCore/Models/WatchedChannel.swift Tests/VRemindCoreTests/StreamMonitorEngineTests.swift Tests/VRemindCoreTests/PlatformAndChannelTests.swift
git commit -m "feat(models): add Kick and Rumble platforms and lower macOS floor to 10.15"
```

---

### Task 2: `KickResponseParser` (Official API v1 & Public Web API v2 JSON Parsing)

**Files:**
- Create: `Sources/VRemindCore/Providers/KickResponseParser.swift`
- Create: `Tests/VRemindCoreTests/KickStreamProviderTests.swift`

**Interfaces:**
- Consumes: `LivePageResult`, `ChannelFetchResult` (`Sources/VRemindCore/Models/ChannelFetchResult.swift`)
- Produces:
  - `public enum KickResponseParser`
  - `public static func parseOfficialV1(data: Data, fallbackSlug: String) -> ChannelFetchResult`
  - `public static func parsePublicV2(data: Data) -> ChannelFetchResult`

- [ ] **Step 1: Write failing parser tests in `Tests/VRemindCoreTests/KickStreamProviderTests.swift`**

Create `Tests/VRemindCoreTests/KickStreamProviderTests.swift` covering Official v1 live (synthesizing `kick:<slug>:<start_time>` when `stream.id` is absent, and preferring `stream.id` when present), Official v1 offline, Official v1 empty `data`, Public v2 live (with `"2026-11-12 20:00:00"` UTC timestamp), Public v2 offline (`livestream: null` preserving `user.username` and `user.profile_pic`), and Review Focus #1 (Cloudflare HTML challenge page -> `.unrecognized`):

```swift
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
}
```

- [ ] **Step 2: Run test suite to verify failure**

Run: `swift test -Xcc -D__MM_MALLOC_H --filter KickStreamProviderTests` (or `swift test --filter KickStreamProviderTests` on macOS/Linux)
Expected: FAIL to compile (`cannot find 'KickResponseParser' in scope`).

- [ ] **Step 3: Implement `KickResponseParser` in `Sources/VRemindCore/Providers/KickResponseParser.swift`**

Implement `public enum KickResponseParser`:
- `parseOfficialV1(data: Data, fallbackSlug: String) -> ChannelFetchResult`:
  - Decode root JSON dictionary via `JSONSerialization`; extract non-empty `data` array of `[String: Any]`; match entry where `(entry["slug"] as? String)?.lowercased() == fallbackSlug.lowercased()` or take `data.first`. If missing, return `ChannelFetchResult(pageResult: .unrecognized)`.
  - Extract `slug` (lowercased, fallback to `fallbackSlug.lowercased()`), `channelTitle` (`entry["name"] as? String` or `entry["slug"] as? String`), and optional `avatarURL` (`profile_picture` or `avatar` URL if present; do not use wide banner images as avatar unless no profile key exists—leave `avatarURL` `nil` when only `banner_picture` is present).
  - Inspect `stream` dictionary: if `(stream["is_live"] as? Bool) == true`:
    - `title` = `(entry["stream_title"] as? String) ?? (stream["stream_title"] as? String) ?? ""`
    - `rawStart` = `(stream["start_time"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)`
    - `startedAt` = `rawStart.flatMap(parseDate)`
    - `explicitId`: string or integer `stream["id"]` if non-empty; otherwise `"kick:\(slug):\(rawStart ?? title)"`.
    - Return `ChannelFetchResult(pageResult: .live(videoId: explicitId, title: title, startedAt: startedAt), channelTitle: channelTitle, avatarURL: avatarURL)`.
  - Otherwise return `ChannelFetchResult(pageResult: .notLive(channelTitle: channelTitle, avatarURL: avatarURL), channelTitle: channelTitle, avatarURL: avatarURL)`.
- `parsePublicV2(data: Data) -> ChannelFetchResult`:
  - Decode root JSON dictionary; require `slug` or `id` key so arbitrary JSON `{}` returns `.unrecognized`.
  - Extract `user` dictionary -> `username` (trimmed non-empty `String?`) and `profile_pic` (`URL?`).
  - If `livestream` is `[String: Any]` and `(livestream["is_live"] as? Bool) != false`:
    - `videoId`: `livestream["id"]` (as `Int` -> `String` or non-empty `String`) or `livestream["slug"] as? String`; if empty, return `.notLive(channelTitle: username, avatarURL: avatarURL)`.
    - `title`: `(livestream["session_title"] as? String) ?? ""`.
    - `startedAt`: `(livestream["start_time"] as? String ?? livestream["created_at"] as? String).flatMap(parseDate)`.
    - Return `ChannelFetchResult(pageResult: .live(videoId: videoId, title: title, startedAt: startedAt), channelTitle: username, avatarURL: avatarURL)`.
  - Return `ChannelFetchResult(pageResult: .notLive(channelTitle: username, avatarURL: avatarURL), channelTitle: username, avatarURL: avatarURL)`.
- `parseDate(_ string: String) -> Date?`: try `ISO8601DateFormatter` (`.withInternetDateTime, .withFractionalSeconds`), then standard `ISO8601DateFormatter` (`.withInternetDateTime`), then `DateFormatter` with `dateFormat = "yyyy-MM-dd HH:mm:ss"`, `locale = Locale(identifier: "en_US_POSIX")`, `timeZone = TimeZone(secondsFromGMT: 0)`.

- [ ] **Step 4: Run parser tests to verify they pass**

Run: `swift test -Xcc -D__MM_MALLOC_H --filter KickStreamProviderTests` (or `swift test --filter KickStreamProviderTests` on macOS/Linux)
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/VRemindCore/Providers/KickResponseParser.swift Tests/VRemindCoreTests/KickStreamProviderTests.swift
git commit -m "feat(kick): add KickResponseParser for official v1 and public v2 payloads"
```

---

### Task 3: `KickStreamProvider` (OAuth 2.1 Token Cache, Official v1 Fetch, `401` Retry & Keyless `v2` Fallback)

**Files:**
- Create: `Sources/VRemindCore/Providers/KickStreamProvider.swift`
- Modify: `Tests/VRemindCoreTests/KickStreamProviderTests.swift`

**Interfaces:**
- Consumes: `StreamProvider`, `HTTPFetcher`, `KickResponseParser`, `WatchedChannel`
- Produces:
  - `public struct KickCredentials: Equatable, Sendable { public let clientId: String; public let clientSecret: String; public init(clientId: String, clientSecret: String) }`
  - `public struct KickStreamProvider: StreamProvider`
    - `public static let oauthTokenEndpoint = URL(string: "https://id.kick.com/oauth/token")!`
    - `public static let officialChannelsEndpoint = URL(string: "https://api.kick.com/public/v1/channels")!`
    - `public init(credentialsProvider: (@Sendable () async -> KickCredentials?)? = nil)`
    - `public init(credentials: KickCredentials?)`

- [ ] **Step 1: Add failing provider tests to `Tests/VRemindCoreTests/KickStreamProviderTests.swift`**

Append tests verifying:
1. Official v1 OAuth token exchange + channel fetch (including Review Focus #2: RFC 3986 form-encoding of `+`, `&`, `=` in `clientSecret`, and whitespace-only credentials falling back to keyless `v2`).
2. Review Focus #3: 3 concurrent `fetchChannelState` calls coalesce into **1** `POST https://id.kick.com/oauth/token` call.
3. `401 Unauthorized` on `api.kick.com` invalidates the cached token, re-authenticates once, and succeeds on retry.
4. Keyless `v2` mode (`GET https://kick.com/api/v2/channels/<slug>`) and Cloudflare `403` returning `.unrecognized`.
5. `channelURL` and `watchURL` (`https://kick.com/<slug>`).

```swift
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
```

- [ ] **Step 2: Run test suite to verify failure**

Run: `swift test -Xcc -D__MM_MALLOC_H --filter KickStreamProviderTests` (or `swift test --filter KickStreamProviderTests` on macOS/Linux)
Expected: FAIL to compile (`cannot find 'KickCredentials'` / `'KickStreamProvider'`).

- [ ] **Step 3: Implement `KickStreamProvider` in `Sources/VRemindCore/Providers/KickStreamProvider.swift`**

Implement `KickCredentials`, `private actor KickTokenCache`, and `KickStreamProvider`:
- **Trimming & blank check:** Trim `.whitespacesAndNewlines` from `clientId` and `clientSecret`; if either is empty, treat credentials as `nil` (use keyless `v2` fallback).
- **Strict RFC 3986 form encoding:** Encode `client_id` and `client_secret` using an unreserved character set (`ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~`) so `+`, `&`, `=`, `/` are always percent-encoded in `grant_type=client_credentials&client_id=...&client_secret=...`.
- **Single-flight `KickTokenCache` actor:**
  - Stores `(credentials: KickCredentials, token: String, expiresAt: Date)?` and `inFlightTask: Task<String?, Error>?`.
  - If a valid token exists for matching `credentials` with `Date().addingTimeInterval(60) < expiresAt`, return it immediately.
  - If `inFlightTask` is non-nil, `return try await inFlightTask.value`.
  - Otherwise create `Task { ... }` calling `POST https://id.kick.com/oauth/token`, store it in `inFlightTask`, clear `inFlightTask` upon completion, cache `access_token` with `expires_in` (default `3600` if omitted), and return the token (`nil` if non-`2xx` or missing `access_token`).
  - Provide `invalidate(matching token: String)` so a `401` only evicts the stale token before one re-auth attempt.
- **Official v1 path:** Build `URLComponents` from `Self.officialChannelsEndpoint` with `URLQueryItem(name: "slug", value: cleanSlug)`, send `Authorization: Bearer <token>` and `Accept: application/json`. On `401`, invalidate and retry once. On non-`2xx` or failed token acquisition, return `ChannelFetchResult(pageResult: .unrecognized)`.
- **Keyless v2 path:** `GET https://kick.com/api/v2/channels/<encoded-slug>` with Chrome-style `User-Agent`, `Accept: application/json`, `Accept-Language: en-US,en;q=0.9`, `Referer: https://kick.com/<encoded-slug>`. Non-`2xx` -> `.unrecognized`; `2xx` -> `KickResponseParser.parsePublicV2(data: data)`.

- [ ] **Step 4: Run Kick tests to verify they pass**

Run: `swift test -Xcc -D__MM_MALLOC_H --filter KickStreamProviderTests` (or `swift test --filter KickStreamProviderTests` on macOS/Linux)
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/VRemindCore/Providers/KickStreamProvider.swift Tests/VRemindCoreTests/KickStreamProviderTests.swift
git commit -m "feat(kick): add KickStreamProvider with OAuth token cache and keyless fallback"
```

---

### Task 4: `RumblePageParser` & `RumbleStreamProvider` (HTML Scraping & `/livestreams` Fallback)

**Files:**
- Create: `Sources/VRemindCore/Providers/RumblePageParser.swift`
- Create: `Sources/VRemindCore/Providers/RumbleStreamProvider.swift`
- Create: `Tests/VRemindCoreTests/RumbleStreamProviderTests.swift`

**Interfaces:**
- Consumes: `StreamProvider`, `HTTPFetcher`, `ChannelFetchResult`, `LivePageResult`, `WatchedChannel`
- Produces:
  - `public enum RumblePageParser`
    - `public static func parse(html: String) -> LivePageResult`
    - `public static func extractChannelTitle(from html: String) -> String?`
    - `public static func extractAvatarURL(from html: String) -> URL?`
  - `public struct RumbleStreamProvider: StreamProvider` (`public init()`)

- [ ] **Step 1: Write failing tests in `Tests/VRemindCoreTests/RumbleStreamProviderTests.swift`**

Create `Tests/VRemindCoreTests/RumbleStreamProviderTests.swift` testing:
1. Live card extraction (`videoId`, stream title with HTML entities decoded, `<time datetime="...">` `startedAt`, channel title without `" - Rumble"`, channel avatar).
2. Upcoming/scheduled card extraction (`.upcoming`).
3. Review Focus #5: Offline channel page containing a past VOD card titled `"Saturday Live Stream Archive"` (no live status badge) -> `.notLive`, preserving channel title and avatar, while filtering generic Rumble logo `og:image`.
4. Review Focus #1: Cloudflare challenge HTML (`<title>Just a moment...</title>` / `cf-browser-verification`) and random non-Rumble HTML -> `.unrecognized`.
5. `RumbleStreamProvider.fetchChannelState`: requests `https://rumble.com/c/somecreator/livestreams` first; on `404`, retries once against `https://rumble.com/c/somecreator`; on `403`, returns `.unrecognized` immediately.
6. `channelURL` (`c/...` and `user/...`) and `watchURL` (resolving `/v5abc12-live.html` or `v5abc12-live.html` to `https://rumble.com/v5abc12-live.html` when live/upcoming, and channel URL when offline).

```swift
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
```

- [ ] **Step 2: Run test suite to verify failure**

Run: `swift test -Xcc -D__MM_MALLOC_H --filter RumbleStreamProviderTests` (or `swift test --filter RumbleStreamProviderTests` on macOS/Linux)
Expected: FAIL to compile (`cannot find 'RumblePageParser'` / `'RumbleStreamProvider'`).

- [ ] **Step 3: Implement `RumblePageParser.swift` and `RumbleStreamProvider.swift`**

1. In `Sources/VRemindCore/Providers/RumblePageParser.swift`:
   - **Cloudflare / challenge guard first:** Return `.unrecognized` if `html` contains `"cf-browser-verification"`, `"challenge-platform"`, `"_cf_chl_opt"`, or `<title>Just a moment...</title>` (case-insensitive).
   - **Rumble page shell check:** Require at least one Rumble page marker (`og:site_name" content="Rumble"`, `channel-header`, `videostream`, `video-item`, or `rumble.com/` canonical link); otherwise return `.unrecognized`.
   - **Card scanning:** Split or match card blocks (`<li` / `<article` / `<div` elements carrying class `videostream` or `video-item` via `NSRegularExpression` with `.caseInsensitive` and `.dotMatchesLineSeparators`). Within each card:
     - Live badge check: class attribute containing `videostream__status--live`, `video-item--live`, or `badge--live`, OR a status/badge element whose inner text trimmed is `"LIVE"` (`class="[^"]*(?:status|badge)[^"]*"[^>]*>\s*LIVE\s*<`).
     - Upcoming badge check: class attribute containing `videostream__status--upcoming`, `video-item--upcoming`, or status/badge element inner text `"UPCOMING"` / `"SCHEDULED"`.
     - Extract first `<a[^>]+href="\s*/?(v[a-zA-Z0-9]+[^"#?\s]*)"` inside the card as `videoId` (stripping leading `/`).
     - Extract card title from `<h3[^>]*>(.*?)</h3>` (or `title="..."` attribute on the link, stripping inner HTML tags and decoding HTML entities `&amp;`, `&quot;`, `&#39;`, `&apos;`, `&lt;`, `&gt;`).
     - Extract optional `<time[^>]+datetime="([^"]+)"` parsed with `ISO8601DateFormatter` (fractional then standard).
     - Return `.live(...)` for the first valid live card (preferring `.live` over `.upcoming` if both appear on a page), else `.upcoming(...)` for the first upcoming card, else `.notLive(channelTitle: extractChannelTitle(from: html), avatarURL: extractAvatarURL(from: html))`.
   - **Metadata helpers:**
     - `extractChannelTitle(from:)`: check `og:title`, then `channel-header` `<h1>`, then `<title>`, decode HTML entities, strip trailing `" - Rumble"` or `" on Rumble"`, return `nil` if empty or `"Rumble"`.
     - `extractAvatarURL(from:)`: check `<img` with class containing `channel-header--img` / `user-image` first, then `og:image`; filter out URLs whose path contains `rumble-logo` or `/i/rumble`.
2. In `Sources/VRemindCore/Providers/RumbleStreamProvider.swift`:
   - `normalizeHandle(_:)` delegates to `WatchedChannel.normalizeHandle(_:for: .rumble)`.
   - `channelURL(for:)`: normalizes handle (so bare `"somecreator"` becomes `"c/somecreator"` and `"user/someuser"` stays `"user/someuser"`), percent-encodes each path segment, and returns `https://rumble.com/<namespace>/<encoded-name>`.
   - `watchURL(for:status:)`: if `.live(let videoId, _, _)` or `.upcoming(let videoId, _, _)` has non-empty `videoId`, strip leading `/` and return `URL(string: "https://rumble.com/\(cleanVideoId)")` (or pass through if `videoId` already starts with `https://`); otherwise `channelURL(for: channel.handle)`.
   - `fetchChannelState(for:fetcher:)`: request `<channelURL>/livestreams` with Chrome `User-Agent` and `Accept-Language: en-US,en;q=0.9`. If `HTTPURLResponse.statusCode == 404`, issue one fallback GET to `<channelURL>`. Any non-`2xx` final status returns `ChannelFetchResult(pageResult: .unrecognized)`. Wrap `parseHTML(data)` in `autoreleasepool` under `#if canImport(ObjectiveC)`.

- [ ] **Step 4: Run Rumble tests to verify they pass**

Run: `swift test -Xcc -D__MM_MALLOC_H --filter RumbleStreamProviderTests` (or `swift test --filter RumbleStreamProviderTests` on macOS/Linux)
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/VRemindCore/Providers/RumblePageParser.swift Sources/VRemindCore/Providers/RumbleStreamProvider.swift Tests/VRemindCoreTests/RumbleStreamProviderTests.swift
git commit -m "feat(rumble): add RumblePageParser and RumbleStreamProvider"
```

---

### Task 5: `StreamProviderRegistry` Wiring, Portability Gate & Documentation

**Files:**
- Modify: `Sources/VRemindCore/Providers/StreamProvider.swift`
- Modify: `Tests/VRemindCoreTests/StreamProviderRegistryTests.swift`
- Modify: `docs/PROVIDERS.md`
- Modify: `README.md`

**Interfaces:**
- Consumes: `KickStreamProvider`, `KickCredentials`, `RumbleStreamProvider`, `StreamPlatform`
- Produces:
  - `StreamProviderRegistry.default` containing `YouTubeStreamProvider()`, `TwitchStreamProvider()`, `KickStreamProvider()`, `RumbleStreamProvider()`
  - `StreamProviderRegistry.makeDefault(kickCredentialsProvider: (@Sendable () async -> KickCredentials?)? = nil) -> StreamProviderRegistry`

- [ ] **Step 1: Add failing registry tests in `Tests/VRemindCoreTests/StreamProviderRegistryTests.swift`**

Extend `testDefaultRegistryResolvesProviders` and `testChannelURLForPlatforms` (plus a test for `StreamProviderRegistry.makeDefault(kickCredentialsProvider:)`) to cover all `StreamPlatform.allCases` (`.youtube`, `.twitch`, `.kick`, `.rumble`):

```swift
    @Test func testDefaultRegistryResolvesAllPlatforms() {
        let registry = StreamProviderRegistry.default
        for platform in StreamPlatform.allCases {
            let provider = registry.provider(for: platform)
            #expect(provider != nil, "Missing default provider for \(platform)")
            #expect(provider?.platform == platform)
        }
    }

    @Test func testMakeDefaultRegistryWithKickCredentialsAndWatchURLs() async throws {
        let registry = StreamProviderRegistry.makeDefault(kickCredentialsProvider: {
            KickCredentials(clientId: "cid", clientSecret: "csec")
        })

        #expect(registry.channelURL(for: .kick, handle: "xQc") == URL(string: "https://kick.com/xqc"))
        #expect(registry.channelURL(for: .rumble, handle: "c/SomeCreator") == URL(string: "https://rumble.com/c/somecreator"))
        #expect(registry.channelURL(for: .rumble, handle: "user/SomeUser") == URL(string: "https://rumble.com/user/someuser"))

        let rumbleChannel = WatchedChannel(
            id: "rumble:c/somecreator",
            platform: .rumble,
            name: "SomeCreator",
            handle: "c/somecreator"
        )
        #expect(registry.watchURL(
            for: rumbleChannel,
            status: .live(videoId: "v5xyz99-live.html", title: "Live", startedAt: nil)
        ) == URL(string: "https://rumble.com/v5xyz99-live.html"))
    }
```

- [ ] **Step 2: Run registry tests to verify failure**

Run: `swift test -Xcc -D__MM_MALLOC_H --filter StreamProviderRegistryTests` (or `swift test --filter StreamProviderRegistryTests` on macOS/Linux)
Expected: FAIL (`makeDefault` missing and `.default` returns `nil` for `.kick` / `.rumble`).

- [ ] **Step 3: Update `StreamProvider.swift`, `docs/PROVIDERS.md`, and `README.md`**

1. In `Sources/VRemindCore/Providers/StreamProvider.swift`:
   - Update `init(providers:)` default array to `[YouTubeStreamProvider(), TwitchStreamProvider(), KickStreamProvider(), RumbleStreamProvider()]`.
   - Add:
     ```swift
     public static func makeDefault(
         kickCredentialsProvider: (@Sendable () async -> KickCredentials?)? = nil
     ) -> StreamProviderRegistry {
         StreamProviderRegistry(providers: [
             YouTubeStreamProvider(),
             TwitchStreamProvider(),
             KickStreamProvider(credentialsProvider: kickCredentialsProvider),
             RumbleStreamProvider()
         ])
     }
     ```
2. Update `docs/PROVIDERS.md`: add sections documenting `KickStreamProvider` + `KickResponseParser` (Official OAuth 2.1 v1 with BYO `KickCredentials` + keyless `v2` fallback and Cloudflare `403` -> `.unrecognized` behavior) and `RumbleStreamProvider` + `RumblePageParser` (`c/<name>` and `user/<name>` namespaces, `/livestreams` -> channel `404` fallback, host-pluggable `HTTPFetcher` note).
3. Update `README.md`: list Kick and Rumble under Key Capabilities and update platform requirements to `macOS 10.15+, Windows 10 1809+, Linux`.

- [ ] **Step 4: Run the full test suite (including portability import boundary check)**

Run: `swift test -Xcc -D__MM_MALLOC_H` (or `swift test` / `bash scripts/test.sh` on macOS/Linux)
Expected: PASS — all suites pass, including `testVRemindCorePortabilityZeroForbiddenImports`.

- [ ] **Step 5: Commit**

```bash
git add Sources/VRemindCore/Providers/StreamProvider.swift Tests/VRemindCoreTests/StreamProviderRegistryTests.swift docs/PROVIDERS.md README.md
git commit -m "feat(providers): register Kick and Rumble in StreamProviderRegistry and update docs"
```
