# Kick & Rumble Windows Frontend + Optional Kick OAuth Credentials Design

**Date:** 2026-12-18  
**Status:** Ready for Approval  
**Scope:** `VRemindWin` (WinUI 3 frontend), `VRemindWin.Core` (C# ViewModels/Services), and `VRemindCoreCLI` (Swift CLI bridge). Upstream `VRemindCore` remains unmodified.

---

## 1. Intent & Why

The Swift `VRemindCore` backend has been updated to support **Kick** and **Rumble** alongside YouTube and Twitch, and `vremind-core.exe` already recognizes both platforms when adding or refreshing channels. However, the Windows frontend (`VRemindWin`) still hardcodes YouTube and Twitch everywhere, and `vremind-core.exe` always runs Kick in keyless `v2` fallback mode—which Cloudflare frequently blocks with HTTP `403`, silently preventing live reminders for Kick streamers.

This change brings **Kick** and **Rumble** into the Windows UI with clearly distinguishable indicator colors (bright neon lime for Kick; darker muted moss green for Rumble so the two greens stay distinguishable even on low-contrast displays) and adds an optional, locally encrypted **Kick API (Optional)** configuration card in Settings so Kick live reminders work reliably through Kick's official OAuth 2.1 API without shipping embedded keys or leaking secrets into plaintext settings/backups.

---

## 2. Goals, Non-Goals & Anti-Goals

### Goals
- Support selecting, adding, displaying, and removing **YouTube**, **Twitch**, **Kick**, and **Rumble** channels across the Popover and Onboarding flows.
- Centralize platform metadata (display name, indicator color hex, placeholders) in a single `PlatformCatalog` in `VRemindWin.Core` with the chosen colors:
  - YouTube: `#FFFF0000`
  - Twitch: `#FF9146FF`
  - Kick: `#FF53FC18` (bright neon lime)
  - Rumble: `#FF4A7031` (darker muted moss green)
- Add an always-visible **Kick API (Optional)** card in `Settings → General` allowing users to save and test their own Kick OAuth 2.1 `Client ID` + `Client Secret` or clear them to revert to keyless fallback.
- Encrypt Kick credentials locally per Windows user via Win32 DPAPI (`CryptProtectData` / `CryptUnprotectData`, CurrentUser scope) with zero new NuGet packages.
- Pass Kick credentials from `VRemindWin` to `vremind-core.exe` via child process environment variables (never CLI arguments) so `runRefresh` uses `StreamProviderRegistry.makeDefault(kickCredentialsProvider:)` and a new `test-kick-credentials` CLI subcommand verifies credentials over the exact same Swift `FoundationNetworking` stack used during polling.
- Rebuild and stage `vremind-core.exe` (`x64`) into `artifacts/cli`.
- Add deterministic unit tests in both `VRemindCoreCLITests` (Swift) and `VRemindWin.Tests` (C# xUnit).

### Non-Goals
- Modifying upstream `VRemindCore` (it already provides `StreamProviderRegistry.makeDefault(kickCredentialsProvider:)` and `KickStreamProvider.oauthTokenEndpoint`).
- Adding persistent cross-process Kick OAuth token caching or turning `vremind-core.exe` into a long-lived daemon.
- Adding a browser-backed `WebView2` `HTTPFetcher` for Rumble Cloudflare bypasses (Rumble uses `VRemindCore`'s existing keyless scraping).
- Adding Rumble API credentials (Rumble's API is creator-private and cannot query arbitrary channels).
- Changing tray icon colors or adding platform-specific tray icons.

### Anti-Goals
- **Never store Kick secrets in plaintext:** `Client Secret` (and `Client ID`) must never be written to `settings.json`, `channels.json`, or exported VRemind backup JSON files.
- **Never pass secrets via CLI arguments:** Secrets must never appear in `ProcessStartInfo.ArgumentList` (which is readable via Task Manager / WMI / Process Explorer).
- **Never leave orphaned credentials after Factory Reset:** `Reset All Data to Factory Defaults...` must delete stored Kick credentials alongside channels and settings.
- **Never block keyless Kick usage:** Users who leave Kick API credentials blank must still be able to add and refresh Kick channels via `VRemindCore`'s keyless `v2` fallback.

---

## 3. Constraints

1. **Zero new NuGet dependencies in `VRemindWin.Core`:** Use Win32 P/Invoke (`crypt32.dll` `CryptProtectData` / `CryptUnprotectData` with `CRYPTPROTECT_UI_FORBIDDEN`) rather than adding external packages.
2. **Windows 10 1809+ (`10.0.17763.0`) & unpackaged WinUI 3 compatibility:** DPAPI works identically in unpackaged apps and xUnit test runners on Windows 10 1809+ and Windows 11.
3. **Zero drift from upstream `VRemindCore`:** All Swift changes live strictly in `VRemindCoreCLI`.
4. **Fixed `480×480` Settings window:** `SettingsWindow` is non-resizable (`480×480`) with a 3-tab header (`General`, `Notifications`, `About`); the new Kick API card sits inside the existing scrollable `GeneralTabScroll`.
5. **Backward compatibility:** Existing `channels.json`, `settings.json`, and backup files remain 100% compatible.

---

## 4. Approaches Considered

1. **Approach 1 — Centralized `PlatformCatalog` + Win32 DPAPI Store + Env-Var Bridge to `VRemindCoreCLI` *(Chosen)*:**
   - Single `PlatformCatalog` source of truth in `VRemindWin.Core`, Win32 DPAPI encrypted store (`%APPDATA%\VRemind\kick-credentials.dat`), child process environment variables (`VREMIND_KICK_CLIENT_ID` / `VREMIND_KICK_CLIENT_SECRET`) passed to `vremind-core.exe`, and a `test-kick-credentials` CLI subcommand so **Save & Test** validates using the exact Swift networking stack used for polling.
   - *Trade-off:* Because `vremind-core.exe` runs per 3-minute refresh, refreshes containing Kick channels fetch a fresh OAuth token once per poll (~20/hr). Zero upstream `VRemindCore` drift, zero new packages.
2. **Approach 2 — Approach 1 + Persistent Token Cache or Long-Lived CLI Worker:**
   - Cache bearer tokens on disk across CLI runs or keep `vremind-core.exe` resident.
   - *Trade-off:* Cuts `/oauth/token` calls to ~1/hr, but requires modifying `VRemindCore` (where `KickTokenCache` is `private`) or re-architecting `CoreCliBridge` into a stateful IPC daemon.
3. **Approach 3 — Same DPAPI Store, C#-Side `HttpClient` Credential Test:**
   - Test Kick OAuth directly in C# instead of adding `test-kick-credentials` to `VRemindCoreCLI`.
   - *Trade-off:* Slightly less Swift code, but tests .NET's networking stack instead of Swift `FoundationNetworking` (`libcurl`), risking false positives if TLS/proxy behavior differs.

**Why Approach 1 was chosen:** It keeps upstream `VRemindCore` untouched, avoids new dependencies or daemon complexity, keeps secrets out of CLI arguments and backups, and validates Kick credentials on the exact same Swift stack that performs stream polling.

---

## 5. Detailed Design

### 5.1 Centralized Platform Metadata (`VRemindWin.Core`)

Create `VRemindWin.Core/Models/PlatformCatalog.cs` as the single source of truth for supported platforms:

| Platform ID | Display Name | Badge Hex (`#AARRGGBB`) | Popover Placeholder | Onboarding Placeholder |
|---|---|---|---|---|
| `youtube` | `YouTube` | `#FFFF0000` | `Add YouTube @handle...` | `Enter YouTube @handle (e.g. @bukancaitlyn)` |
| `twitch` | `Twitch` | `#FF9146FF` | `Add Twitch username...` | `Enter Twitch username (e.g. ironmouse)` |
| `kick` | `Kick` | `#FF53FC18` | `Add Kick username...` | `Enter Kick username (e.g. xqc)` |
| `rumble` | `Rumble` | `#FF4A7031` | `Add Rumble handle (e.g. c/name)...` | `Enter Rumble channel (e.g. c/name or user/name)` |

- `PlatformCatalog.Normalize(string? platform)` returns `"youtube"`, `"twitch"`, `"kick"`, or `"rumble"` (case-insensitive; unknown/null defaults to `"youtube"`).
- `PlatformCatalog.Get(string? platform)` returns the matching `PlatformInfo` record (`Id`, `DisplayName`, `BadgeHex`, `PopoverPlaceholder`, `OnboardingPlaceholder`).
- Update `CliChannelItem.PlatformBadgeHex` (`CliContracts.cs`), `PopoverViewModel`, and `OnboardingViewModel` to delegate to `PlatformCatalog`.

### 5.2 Popover & Onboarding UI (`VRemindWin`)

- **`PopoverView.xaml`:**
  - Add `<ComboBoxItem Tag="kick">` (`#FF53FC18` 7×7 dot + `"Kick"`) and `<ComboBoxItem Tag="rumble">` (`#FF4A7031` 7×7 dot + `"Rumble"`) after YouTube and Twitch in `PlatformComboBox`.
  - Update empty-state hint text from `"Add a YouTube @handle or Twitch username below"` to `"Add a YouTube, Twitch, Kick, or Rumble channel below"`.
  - Channel row avatar corner dots automatically pick up Kick (`#FF53FC18`) and Rumble (`#FF4A7031`) via `{x:Bind PlatformBadgeHex, Converter={StaticResource HexToBrushConverter}}`.
- **`OnboardingWindow.xaml`:**
  - Add the same `<ComboBoxItem Tag="kick">` and `<ComboBoxItem Tag="rumble">` items to `PlatformComboBox`.
- **URL auto-detection:** Already handled by `VRemindCore` (`WatchedChannel.detectPlatformAndHandle(from:)`), so pasting a `kick.com/...` or `rumble.com/...` URL works regardless of the currently selected dropdown item.

### 5.3 Encrypted Local Kick Credential Store (`VRemindWin.Core`)

- Define `KickCredentials(string ClientId, string ClientSecret)` (immutable record) and `IKickCredentialStore`:
  - `KickCredentials? Load()`
  - `void Save(KickCredentials credentials)`
  - `void Clear()`
- Implement `DpapiKickCredentialStore : IKickCredentialStore`:
  - Default storage path: `Path.Combine(ChannelOrderPolicy.ResolveDefaultDataDirectory(dataDir), "kick-credentials.dat")` (so custom `dataDir` works seamlessly in tests and matches `%APPDATA%\VRemind\`).
  - Serializes `{ "clientId": "...", "clientSecret": "..." }` as UTF-8 JSON, encrypts with Win32 `crypt32.dll` `CryptProtectData` using `CRYPTPROTECT_UI_FORBIDDEN` (CurrentUser scope, optional app-specific entropy bytes), and writes atomically (temp file + replace/move).
  - `Load()` returns `null` if the file does not exist, cannot be decrypted (e.g., corrupted file or copied from another Windows profile), or contains blank `clientId`/`clientSecret`.
  - `Clear()` deletes the file if present (no-op if absent).
  - Never touches `settings.json` or backup payloads.

### 5.4 Settings UI: `Kick API (Optional)` Card (`VRemindWin` + `VRemindWin.Core`)

- **Placement:** Always-visible card inside `SettingsWindow.xaml` → `GeneralTabScroll`, placed between **Updates** and **Data & Backup** (matching the existing `CornerRadius="8"`, `Padding="14,12"`, `CardBackgroundFillColorDefaultBrush` card styling).
- **Card contents:**
  - **Header row:** 8×8 `#FF53FC18` dot + `"Kick API (Optional)"` title on the left; status pill (`Configured` with green tint when stored credentials exist, or `Keyless` muted when absent) on the right.
  - **Helper text:** `"Add your own Kick app credentials for reliable live detection (avoids Cloudflare blocks). Encrypted locally on this PC and excluded from backups."`
  - **Inputs:**
    - `Client ID` (`TextBox`, two-way bound to `ViewModel.KickClientIdInput`).
    - `Client Secret` (`PasswordBox`, synced with `ViewModel.KickClientSecretInput`).
      - *(Design call for secret ergonomics)*: On Settings load, if credentials are already saved, pre-fill `KickClientIdInput` with the saved Client ID and leave `PasswordBox` blank with placeholder `"Saved — enter a new secret to update"`. If the user clicks **Save & Test** with a non-empty Client ID and an empty `PasswordBox` while credentials are already saved, reuse the existing stored Client Secret so they can re-test or update Client ID without re-pasting the secret. If no credentials are saved yet, both Client ID and Client Secret are required.
  - **Actions row:**
    - **Save & Test** (`AccentButtonStyle`, disabled while testing): validates non-empty inputs, runs `TestKickCredentialsAsync` via `StreamMonitorCoordinator` / `CoreCliBridge`, and:
      - *(Design call)*: **Only persists credentials on successful OAuth verification** (so mistyped credentials don't overwrite working ones or leave broken credentials stored). Wait—what if the user is offline or Kick's token server is momentarily unreachable? Actually, saving only when verification succeeds guarantees `"Configured"` means verified credentials, and keeps the typed inputs in the boxes so the user can fix a typo and click **Save & Test** again without retyping. Upon success: saves encrypted via `IKickCredentialStore`, updates status pill to `Configured`, clears the `PasswordBox`, shows green `"Connected to Kick OAuth API"`, and triggers a background `_coordinator.RefreshAllAsync()` so any watched Kick channels immediately re-poll with official API v1.
      - On failure: does not overwrite stored credentials, shows red inline error message returned by `vremind-core.exe` (e.g., invalid credentials / HTTP status / network error).
    - **Clear** (standard button, enabled when configured or when inputs are non-empty): clears `IKickCredentialStore`, clears both inputs and feedback, sets status pill to `Keyless`, and triggers a background refresh (falling back to keyless mode).
    - **Kick Developer Docs** (`HyperlinkButton` or subtle text button opening `https://docs.kick.com` via `OpenValidatedUri`).
- **Factory Reset:** `SettingsViewModel.PerformFactoryResetAsync()` calls `_kickCredentialStore.Clear()`, clears the Kick input/status properties, and raises `PropertyChanged` for all Kick-related properties.
- **Note on `SettingsViewModel` constructor compatibility:** Inject `IKickCredentialStore? kickCredentialStore = null` (defaulting to a no-op/in-memory or null-safe store in existing unit tests so existing `SettingsViewModel` tests remain source-compatible, while `App.xaml.cs` wires the shared `DpapiKickCredentialStore` into both `CoreCliBridge` and `SettingsViewModel`).

### 5.5 CLI Bridge & `VRemindCoreCLI` Wiring

#### `CoreCliBridge` & `ICoreCliBridge` (`VRemindWin.Core`)
- Accept optional `IKickCredentialStore? kickCredentialStore = null` in `CoreCliBridge` constructor.
- Add `Task<CliCommandResponse> TestKickCredentialsAsync(string clientId, string clientSecret, CancellationToken ct = default)` to `ICoreCliBridge` (and pass-through method on `StreamMonitorCoordinator`).
- In `CoreCliBridge.ExecuteAsync(...)`:
  - Accept an optional per-call environment override dictionary.
  - For `refresh`: if `_kickCredentialStore?.Load()` returns credentials, set `psi.Environment["VREMIND_KICK_CLIENT_ID"]` and `psi.Environment["VREMIND_KICK_CLIENT_SECRET"]`; otherwise explicitly remove both keys from `psi.Environment` so stale ambient variables cannot leak.
  - For `test-kick-credentials`: set `psi.Environment["VREMIND_KICK_CLIENT_ID"] = clientId` and `psi.Environment["VREMIND_KICK_CLIENT_SECRET"] = clientSecret` (never in `ArgumentList`).
  - For all other commands (`state`, `add`, `remove`, `settings`, etc.): explicitly remove both keys from `psi.Environment` (principle of least privilege).

#### `VRemindCoreCLI` (`CliRunner.swift` & `CliModels.swift`)
- Add an optional `environment: [String: String] = ProcessInfo.processInfo.environment` parameter to `CliRunner.execute(...)` (defaulting to `ProcessInfo.processInfo.environment` so unit tests can inject credentials cleanly without mutating global process environment!).
- **In `runRefresh`:**
  - Read `VREMIND_KICK_CLIENT_ID` and `VREMIND_KICK_CLIENT_SECRET` from `environment` (trimmed).
  - If both are non-empty, build `StreamMonitorEngine(registry: StreamProviderRegistry.makeDefault(kickCredentialsProvider: { KickCredentials(clientId: id, clientSecret: secret) }))`.
  - Otherwise, use `StreamMonitorEngine()` (which uses `StreamProviderRegistry.default`, keyless `v2` fallback).
- **New subcommand `test-kick-credentials`:**
  - Reads `VREMIND_KICK_CLIENT_ID` and `VREMIND_KICK_CLIENT_SECRET` from `environment` (trimmed). If either is missing/empty, returns `CliCommandResponse(outcome: "validation_error", errorMessage: "Both Client ID and Client Secret are required.")`.
  - Sends `POST KickStreamProvider.oauthTokenEndpoint` (`https://id.kick.com/oauth/token`) with `Content-Type: application/x-www-form-urlencoded`, `Accept: application/json`, and strict RFC 3986 form-encoded `grant_type=client_credentials&client_id=...&client_secret=...` through the injected `fetcher`.
  - On HTTP `2xx` with a valid non-empty JSON `access_token`: returns `CliCommandResponse(outcome: "ok")`.
  - On HTTP `400`/`401`/`403`: returns `CliCommandResponse(outcome: "auth_error", errorMessage: "Kick rejected these credentials (HTTP <code>). Check your Client ID and Client Secret.")`.
  - On other non-`2xx` HTTP status or network/parse error: returns `CliCommandResponse(outcome: "network_error", errorMessage: ...)` without echoing the client secret in any error string.
- Update `CliRunnerError.missingCommand` help text to include `test-kick-credentials`.
- Rebuild and stage `vremind-core.exe` into `artifacts/cli` via `scripts/build-cli.ps1 -Configuration release -Architecture x64`.

---

## 6. Verification & Testing Plan

- **Swift (`VRemindCoreCLITests`):**
  - `refresh` with `VREMIND_KICK_CLIENT_ID` + `VREMIND_KICK_CLIENT_SECRET` in `environment` hits `id.kick.com/oauth/token` and `api.kick.com/public/v1/channels` (official v1 path) and reports live status + notification.
  - `refresh` without env vars falls back to `kick.com/api/v2/channels/<slug>`.
  - `test-kick-credentials` covers: missing env vars (`validation_error`), HTTP `200` with `access_token` (`ok`), HTTP `401` (`auth_error`), HTTP `500` / network throw (`network_error`), and verifies the client secret is never echoed in `errorMessage`.
- **C# (`VRemindWin.Tests`):**
  - `PlatformCatalog` normalization, display names, badge hexes (`#FF53FC18` Kick, `#FF4A7031` Rumble), and placeholders.
  - `CliChannelItem.PlatformBadgeHex` for all 4 platforms.
  - `PopoverViewModel` & `OnboardingViewModel` selecting `"kick"` and `"rumble"` without clamping back to `"youtube"`, plus placeholder/color updates.
  - `DpapiKickCredentialStore` round-trip (`Save` → `Load`), encrypted-on-disk verification (plaintext secret does not appear in raw file bytes), `Clear()`, and graceful `null` on missing/corrupt files (using temp directory).
  - `SettingsViewModel` Kick API flows: initial unconfigured vs configured state, **Save & Test** success (persists + refreshes + clears secret input), **Save & Test** reusing stored secret when secret box is blank, **Save & Test** failure (does not overwrite stored credentials), **Clear**, and **PerformFactoryResetAsync** clearing stored credentials.
- **Build Verification:**
  - `swift test` in `VRemindCore` and `VRemindCoreCLI`.
  - `.\scripts\build-cli.ps1 -Configuration release -Architecture x64`.
  - `dotnet test` on `VRemindWin.Tests` and `dotnet build` on `VRemindWin`.

---

## 7. What's Left to the Builder

- Exact XAML layout polish inside `SettingsWindow.xaml` (margins, pill corner radius, dark/light-friendly green/muted pill brushes via `ThemeResource` or subtle translucent hex).
- Exact P/Invoke struct layout and memory cleanup (`LocalFree` on DPAPI output `DATA_BLOB.pbData`) inside `DpapiKickCredentialStore`.
- Exact error message wording for network timeouts vs malformed OAuth responses in `test-kick-credentials`.
- Whether `ComboBoxItem` entries in `PopoverView.xaml` and `OnboardingWindow.xaml` remain declarative XAML items (4 static items referencing the `PlatformCatalog` hex values) or bind to `PlatformCatalog.All`.
