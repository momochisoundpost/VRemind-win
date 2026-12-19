# Kick & Rumble Stream Providers Design

**Date:** 2026-12-18
**Status:** Approved
**Scope:** `VRemindCore` (zero-dependency, pure `Foundation` Swift library)

---

## 1. Intent & Why

Streamers sometimes move to **Kick** or **Rumble** as fallback platforms when they aren't live on YouTube or Twitch. Adding first-class Kick and Rumble support to `VRemindCore` lets users track those fallback channels alongside YouTube and Twitch using the same `StreamMonitorEngine`, notification deduplication, and persistence pipeline—without adding third-party dependencies or baking developer API keys into an open-source repository.

---

## 2. Goals, Non-Goals & Anti-Goals

### Goals
- Add `.kick` and `.rumble` cases to `StreamPlatform` with canonical identity (`kick:<slug>`, `rumble:<namespace>/<handle>`), handle normalization, and URL auto-detection in `WatchedChannel`.
- Implement `KickStreamProvider` + `KickResponseParser` supporting:
  - **Primary (reliable) mode:** Kick's official Public API (`api.kick.com/public/v1/channels`) using user-supplied OAuth 2.1 Client Credentials (`id.kick.com/oauth/token`) with in-memory token caching and automatic refresh.
  - **Keyless fallback mode:** Kick's public web endpoint (`kick.com/api/v2/channels/<slug>`) when no credentials are configured.
- Implement `RumbleStreamProvider` + `RumblePageParser` supporting keyless public HTML scraping of Rumble channel (`/c/<name>`) and user (`/user/<name>`) pages.
- Preserve `VRemindCore`'s strict zero-dependency boundary (only `Foundation` + `#if canImport(FoundationNetworking)` + `#if canImport(ObjectiveC)`).
- Maintain portability across **macOS 10.15+** and **Windows 10 1809+** (as well as Linux), including updating `Package.swift` and `StreamMonitorEngine.defaultFetcher` so Darwin targets below macOS 12 do not depend on `URLSession.data(for:)`.
- Keep host-pluggable `HTTPFetcher` support working seamlessly so host apps (e.g., macOS `WKWebView` / Windows `WebView2` or custom relays) can supply their own transport when direct `URLSession` requests hit Cloudflare `403`s.
- Follow strict TDD with deterministic offline fixtures (zero live network calls in tests) and pass `testVRemindCorePortabilityZeroForbiddenImports`.

### Non-Goals
- Shipping embedded Kick API keys, client secrets, or hosted proxy infrastructure in `VRemindCore`.
- Building Cloudflare WAF / TLS-fingerprint spoofing, headless browser automation, or CAPTCHA/Turnstile bypasses.
- Modifying host UI frontends (`VRemindKit`, macOS menu bar UI, Windows UI) beyond documenting what `StreamPlatform` cases and optional Kick credential wiring they need.
- Supporting Rumble's creator-private Live Stream API (which requires a channel owner's private API URL and cannot check arbitrary streamers).

### Anti-Goals
- **Never clobber cached stream history on Cloudflare blocks:** Any HTTP `403`, `429`, `5xx`, or Cloudflare challenge HTML must map to `LivePageResult.unrecognized` (resulting in `.unknown` status), never `.notLive`.
- **Never persist OAuth secrets in `AppSettings` JSON:** `VRemindCore` must not write `client_secret` to plaintext `settings.json`; host apps own secret storage (Keychain, Windows Credential Manager, env vars) and inject credentials into `KickStreamProvider`.

---

## 3. Constraints

1. **Zero third-party dependencies:** `Package.swift` remains dependency-free.
2. **Import boundary:** Only `Foundation`, `#if canImport(FoundationNetworking)`, and `#if canImport(ObjectiveC)` in `Sources/VRemindCore/`.
3. **OS portability:** Must compile and run on **macOS 10.15+** and **Windows 10 1809+** (plus Linux).
   - `Package.swift` currently declares `.macOS(.v12)`. Lowering to `.macOS(.v10_15)` requires replacing macOS 12-only `session.data(for:)` in `StreamMonitorEngine.defaultFetcher` with the continuation-based `session.dataTask(with:)` path (already used under `#if canImport(FoundationNetworking)`).
4. **Concurrency & Swift 6 readiness:** All new public types and closures must conform to `Sendable`. Token caching inside `KickStreamProvider` must be actor-isolated (no unsynchronized mutable state).
5. **Backward compatibility:** Existing `WatchedChannel`, `AppSettings`, `StreamProvider`, and `StreamProviderRegistry.default` APIs must remain source-compatible for existing YouTube/Twitch callers.

---

## 4. Approaches Considered

Because both Kick's undocumented `v2` endpoint and Rumble's HTML pages sit behind Cloudflare WAF/TLS fingerprinting, pure `Foundation` (`URLSession` / `libcurl`) cannot reliably bypass `403` responses on its own. We evaluated three approaches:

1. **Approach 1 — Keyless `Foundation` Providers + Host-Pluggable `HTTPFetcher`:**
   - Pure `Foundation` providers targeting Kick's `v2` JSON and Rumble's HTML, relying on host apps to inject a `WKWebView`/`WebView2` or relay `HTTPFetcher` if they hit `403`s.
   - *Trade-off:* 100% keyless out of the box, but direct `URLSession` polling fails reliably on Kick across many networks/OSes and pushes transport complexity onto every host app.
2. **Approach 2 — Optional BYO-Credentials for Kick's Official API + Keyless Fallback & Pluggable Scraping for Rumble *(Chosen)*:**
   - Kick uses `api.kick.com/public/v1/channels` with optional user-provided OAuth 2.1 client credentials (zero Cloudflare `403`s on macOS 10.15+ and Windows 10 1809+, zero keys in the repo), automatically falling back to keyless `kick.com/api/v2/channels/<slug>` when no credentials are provided.
   - Rumble uses keyless HTML scraping via `HTTPFetcher` (degrading cleanly to `.unrecognized` on `403`, and benefiting from any host-supplied `HTTPFetcher`).
   - *Trade-off:* Users who want rock-solid Kick support register a free Kick app once and provide their credentials; Rumble remains best-effort via direct `URLSession` until/unless Rumble offers a public API or the host injects a browser-backed `HTTPFetcher`.
3. **Approach 3 — Keyless Providers + Configurable Relay Base URL:**
   - Direct providers with optional user-configured proxy/RSS-bridge base URLs.
   - *Trade-off:* Requires users to host or trust external relay infrastructure.

**Why Approach 2 was chosen:** It preserves `VRemindCore`'s zero-dependency, keyless-repo philosophy while giving Kick a genuinely reliable, ToS-compliant pure-`URLSession` path on macOS 10.15+ and Windows 10 1809+, and giving Rumble the cleanest pure-`Foundation` implementation available without pretending to defeat Cloudflare.

---

## 5. Detailed Design

### 5.1 Platform Identity & Handle Normalization

#### `StreamPlatform` (`Sources/VRemindCore/Models/StreamPlatform.swift`)
Add two cases:
- `case kick` (`displayName`: `"Kick"`)
- `case rumble` (`displayName`: `"Rumble"`)

#### `WatchedChannel` (`Sources/VRemindCore/Models/WatchedChannel.swift`)
- **`detectPlatformAndHandle(from:)`** recognizes:
  - Kick URLs: `kick.com`, `www.kick.com`, `m.kick.com` -> `.kick`
  - Rumble URLs: `rumble.com`, `www.rumble.com`, `m.rumble.com` -> `.rumble`
- **Kick handle normalization (`normalizeKickHandle`):**
  - Accepts bare slugs (`xqc`, `@xqc`) or Kick URLs (`https://kick.com/xqc`, `kick.com/xqc/videos`).
  - Rejects internal whitespace, reserved top-level paths (`categories`, `browse`, `following`, `search`, `settings`, `transactions`, `dashboard`, `terms-of-service`, `privacy-policy`, `api`, `video`), and invalid characters.
  - Allowed characters: `a-z`, `A-Z`, `0-9`, `_`, `-` (length `1...50`). Canonical form is lowercased without `@` (e.g., `xqc`).
  - Canonical ID: `kick:<slug>` (via existing `WatchedChannel.makeID`).
  - Channel & watch URL: `https://kick.com/<slug>`.
- **Rumble handle normalization (`normalizeRumbleHandle`):** *(Builder-facing design call: explicit namespace prefix)*
  - Rumble has two distinct channel URL namespaces: `https://rumble.com/c/<name>` and `https://rumble.com/user/<name>`.
  - Canonical handle preserves the namespace:
    - `https://rumble.com/c/SomeChannel` or `c/SomeChannel` -> `c/somechannel`
    - `https://rumble.com/user/SomeUser` or `user/SomeUser` -> `user/someuser`
    - Bare handle without namespace (e.g., `SomeChannel` or `@SomeChannel`) -> defaults to `c/somechannel`. *(Call: defaulting bare handles to `c/` matches Rumble's primary creator channel URLs while still allowing explicit `user/<name>` or full `/user/` URLs.)*
  - Rejects internal whitespace, invalid characters (allowed in `<name>`: `a-z`, `A-Z`, `0-9`, `_`, `-`, `.`), and non-channel Rumble URLs (e.g., `/v...` single video links, `/browse`, `/search`, `/account`).
  - Canonical ID: `rumble:c/<name>` or `rumble:user/<name>`.
  - Channel URL: `https://rumble.com/c/<name>` or `https://rumble.com/user/<name>`.
  - Watch URL: if `.live(videoId, ...)` or `.upcoming(videoId, ...)` has a non-empty `videoId` (e.g., `v5abc12-stream-title.html` or `/v5abc12...`), returns `https://rumble.com/<videoId>`; otherwise returns the channel URL.

---

### 5.2 `KickStreamProvider` & `KickResponseParser`

#### Credential & Token Contract
```swift
public struct KickCredentials: Equatable, Sendable {
    public let clientId: String
    public let clientSecret: String
    public init(clientId: String, clientSecret: String)
}
```
- `KickStreamProvider` accepts an optional credentials provider closure:
  `public init(credentialsProvider: (@Sendable () async -> KickCredentials?)? = nil)`
  plus a convenience `public init(credentials: KickCredentials?)`.
- `StreamProviderRegistry.default` registers `KickStreamProvider()` (no credentials -> keyless `v2` fallback) and `RumbleStreamProvider()`.
- Host apps that supply Kick credentials construct `StreamProviderRegistry(providers: [YouTubeStreamProvider(), TwitchStreamProvider(), KickStreamProvider(credentialsProvider: ...), RumbleStreamProvider()])` (or a convenience factory on `StreamProviderRegistry`).

#### Mode A: Official Kick Public API v1 (when credentials are non-nil and non-empty)
1. **Token acquisition (`POST https://id.kick.com/oauth/token`):**
   - `Content-Type: application/x-www-form-urlencoded`
   - Body: `grant_type=client_credentials&client_id=<encoded>&client_secret=<encoded>`
   - Parses `access_token` and `expires_in`.
   - Cached in an internal `actor` (`KickTokenCache`) with a safety refresh margin (e.g., 60 seconds before expiry) and single-flight coalescing so concurrent batch polls in `StreamMonitorEngine` don't stampede `/oauth/token`.
2. **Channel query (`GET https://api.kick.com/public/v1/channels?slug=<slug>`):**
   - Header: `Authorization: Bearer <token>`, `Accept: application/json`.
   - If response is `401 Unauthorized`, invalidate cached token, re-authenticate **once**, and retry the channel request once.
   - Non-`2xx` response -> `ChannelFetchResult(pageResult: .unrecognized)`.
3. **Official v1 Parsing (`KickResponseParser.parseOfficialV1(data:)`):**
   - Decodes `data` array; takes the first matching channel object (matching `slug` case-insensitively if multiple).
   - Missing/empty `data` -> `.unrecognized`.
   - `stream.is_live == true`:
     - Title: `stream_title` (fallback `""`).
     - `startedAt`: ISO-8601 parse of `stream.start_time` (supporting fractional and non-fractional seconds).
     - `videoId` (for deduplication): use `stream.id` if present, otherwise synthesize deterministic ID `kick:<slug>:<start_time>` (or `kick:<slug>:<stream_title>` if `start_time` is absent) so `lastNotifiedVideoId` deduplicates cleanly across polls.
     - Returns `.live(videoId:title:startedAt:)`.
   - `stream.is_live == false` (or `stream == nil`):
     - Returns `.notLive(channelTitle: channelName, avatarURL: avatarURL)` (using `banner_picture` / profile picture if present in payload; `nil` if absent).

#### Mode B: Keyless Fallback (`GET https://kick.com/api/v2/channels/<slug>`)
- Used when `credentialsProvider` is `nil` or returns `nil` / empty credentials.
- Sends browser-like `User-Agent`, `Accept: application/json`, `Accept-Language: en-US,en;q=0.9`, `Referer: https://kick.com/<slug>`.
- Non-`2xx` (including Cloudflare `403`) or non-JSON/HTML challenge body -> `.unrecognized`.
- **v2 Parsing (`KickResponseParser.parsePublicV2(data:)`):**
  - Extracts `user.username` (display name) and `user.profile_pic` (avatar URL).
  - If `livestream` is non-null and `livestream.is_live != false`:
    - `videoId`: `String(livestream.id)` (or `livestream.slug` fallback).
    - `title`: `livestream.session_title ?? ""`.
    - `startedAt`: parsed from `livestream.start_time` or `livestream.created_at` (handling both `"YYYY-MM-DD HH:mm:ss"` UTC and ISO-8601 formats).
    - Returns `.live(videoId:title:startedAt:)`.
  - Otherwise (valid channel JSON with `livestream == null`):
    - Returns `.notLive(channelTitle: username, avatarURL: profilePicURL)`.

---

### 5.3 `RumbleStreamProvider` & `RumblePageParser`

#### Request
- **Primary URL:** `https://rumble.com/<canonical-handle>/livestreams` (e.g., `https://rumble.com/c/somechannel/livestreams` or `https://rumble.com/user/someuser/livestreams`).
  - *(Call: fetching `/livestreams` keeps the HTML focused on live/upcoming streams rather than VOD uploads. If `/livestreams` returns `404`, fall back once to the base channel URL `https://rumble.com/<canonical-handle>`.)*
- **Headers:** Standard browser-like `User-Agent` and `Accept-Language: en-US,en;q=0.9`.
- **Memory hygiene:** Wrap HTML decoding/parsing in `autoreleasepool` under `#if canImport(ObjectiveC)` (matching `YouTubeStreamProvider`).
- **HTTP & Cloudflare guard:**
  - Non-`2xx` (including `403`, `429`, `5xx`) -> `.unrecognized`.
  - Detect Cloudflare/interstitial challenge HTML (e.g., `<title>Just a moment...</title>`, `cf-browser-verification`, `challenge-platform`) -> `.unrecognized`.

#### HTML Parsing (`RumblePageParser`)
1. **Channel metadata:**
   - Display name: `<meta property="og:title" ...>` or channel header `<h1>`, stripping trailing `" - Rumble"` / `" on Rumble"` and decoding HTML entities.
   - Avatar URL: channel avatar `<img>` or `<meta property="og:image" ...>` (filtering out generic Rumble site logos).
2. **Live / Upcoming detection:**
   - Inspect stream listing cards (e.g., `videostream` / `video-item` entries) for explicit live status markers (such as `videostream__status--live`, `video-item--live`, or a `LIVE` status badge on a card) and scheduled/upcoming markers (`videostream__status--upcoming` / `UPCOMING` if present).
   - Extract the card's relative video path (`href="/v..."`) as `videoId`, card title text, and start/scheduled timestamp (`datetime="..."` on `<time>`) when present.
   - If a valid Rumble channel page is recognized (e.g., channel header / Rumble page shell markers present) with no active live or upcoming card -> `.notLive(channelTitle:avatarURL:)`.
   - If the HTML does not look like a Rumble channel page -> `.unrecognized`.

---

### 5.4 macOS 10.15+ & Windows 10 1809+ Compatibility

- Update `Package.swift` `platforms` from `.macOS(.v12)` to `.macOS(.v10_15)`.
- Update `StreamMonitorEngine.defaultFetcher` in `Sources/VRemindCore/Services/StreamMonitorEngine.swift` to use `withCheckedThrowingContinuation` + `session.dataTask(with:)` uniformly (or `#available(macOS 12.0, *)` with the continuation fallback on macOS 10.15–11), so `VRemindCore` compiles cleanly on macOS 10.15+ without `URLSession.data(for:)` availability errors.
- Avoid any macOS 12+ / Swift 5.9+ Foundation APIs that aren't available on macOS 10.15 or Windows `swift-corelibs-foundation` (e.g., stick to `ISO8601DateFormatter`, `NSRegularExpression` / string scanning, `URLComponents`, `JSONDecoder`, `JSONSerialization`—no Swift `Regex` literals, which require macOS 13+).

---

## 6. What's Left to the Builder

- Exact internal file organization under `Sources/VRemindCore/Providers/` (e.g., `KickStreamProvider.swift`, `KickResponseParser.swift`, `RumbleStreamProvider.swift`, `RumblePageParser.swift`).
- Exact helper design for `KickTokenCache` actor and URL-form-encoding helper.
- Exact fixture payloads in `Tests/VRemindCoreTests/KickStreamProviderTests.swift` and `Tests/VRemindCoreTests/RumbleStreamProviderTests.swift`, plus updates to `PlatformAndChannelTests.swift` and `docs/PROVIDERS.md`.
- Whether `StreamProviderRegistry` gets a convenience static factory (e.g., `StreamProviderRegistry.makeDefault(kickCredentialsProvider:)`) in addition to the existing `init(providers:)`.
