# Kick & Rumble Windows Frontend Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let users add, see, and get reminders for Kick and Rumble channels in VRemind for Windows, with optional encrypted Kick OAuth credentials that make Kick live detection reliable.

**Architecture:** A `PlatformCatalog` in `VRemindWin.Core` replaces every hardcoded YouTube/Twitch check. Kick credentials are encrypted with Win32 DPAPI into `%APPDATA%\VRemind\kick-credentials.dat` and handed to `vremind-core.exe` only through child-process environment variables for `refresh` and the new `test-kick-credentials` command. `VRemindCoreCLI` builds its registry with `StreamProviderRegistry.makeDefault(kickCredentialsProvider:)` when those variables exist. Upstream `VRemindCore` is not touched.

**Tech Stack:** Swift 6.0.3 + swift-testing (`VRemindCoreCLI`), .NET 9 / C# / xUnit (`VRemindWin.Core`, `VRemindWin.Tests`), WinUI 3 / Windows App SDK 1.6 (`VRemindWin`), Win32 `crypt32.dll`.

**Spec:** `docs/superpowers/specs/2026-12-18-kick-rumble-frontend-design.md`

## Global Constraints

- Do not modify anything under `VRemindCore/`.
- No new NuGet packages in any project.
- Windows floor stays `10.0.17763.0` (Windows 10 1809).
- Platform colors (`#AARRGGBB`): YouTube `#FFFF0000`, Twitch `#FF9146FF`, Kick `#FF53FC18`, Rumble `#FF4A7031`.
- Env var names: `VREMIND_KICK_CLIENT_ID`, `VREMIND_KICK_CLIENT_SECRET`. Secrets never go in `ProcessStartInfo.ArgumentList`, `settings.json`, `channels.json`, or backup JSON.
- Kick credentials are cleared on Factory Reset; they are not touched by backup export/restore.
- Settings window stays fixed `480×480`; the Kick card lives inside `GeneralTabScroll` between **Updates** and **Data & Backup**.
- Swift builds/tests on Windows need the VS dev environment and `-Xcc -D__MM_MALLOC_H`. Use this wrapper (call it `swiftw` below) for every Swift command:
  ```powershell
  $vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
  $env:SDKROOT = [Environment]::GetEnvironmentVariable('SDKROOT','User'); if (-not $env:SDKROOT) { $env:SDKROOT = [Environment]::GetEnvironmentVariable('SDKROOT','Machine') }
  cmd /c "call `"$vs\VC\Auxiliary\Build\vcvars64.bat`" && swift test --package-path VRemindCoreCLI -Xcc -D__MM_MALLOC_H <extra args>"
  ```
- PowerShell scripts in `scripts/` need `powershell -ExecutionPolicy Bypass -File ...` on this machine.

## Review Focus

1. **Pasted credentials with stray whitespace/newlines** → trimmed before testing and saving; a padded paste must still verify. (Task 5)
2. **Double-clicking Save & Test** → only one `test-kick-credentials` call runs at a time. (Task 5)
3. **`vremind-core.exe` failing (missing binary, timeout, non-zero exit) during Save & Test** → red inline error, `IsTestingKick` resets, stored credentials untouched, no crash. (Task 5)
4. **Restoring a backup** → leaves saved Kick credentials in place (they're intentionally outside backups). (Task 5)
5. **Kick variables already present in VRemind's own environment** → never inherited by `state`/`add`/`remove`/etc.; only `refresh` and `test-kick-credentials` see Kick values, and only the ones VRemind chose. (Task 4)

---

### Task 1: `VRemindCoreCLI` — Kick credentials for `refresh` + `test-kick-credentials`

**Files:**
- Modify: `VRemindCoreCLI/Sources/VRemindCoreCLIKit/CliRunner.swift` (`execute`, `runRefresh`, new `runTestKickCredentials`, `CliRunnerError.missingCommand` text)
- Test: `VRemindCoreCLI/Tests/VRemindCoreCLITests/CliRunnerTests.swift`

**Interfaces:**
- Produces:
  - `CliRunner.execute(arguments: [String], fetcher: HTTPFetcher = ..., now: Date = Date(), calendar: Calendar = .current, environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> CliCommandResponse` (`environment` is the **last** parameter so existing call sites compile unchanged).
  - CLI command `test-kick-credentials` with outcomes `"ok"`, `"validation_error"`, `"auth_error"`, `"network_error"` (exit code 0, JSON on stdout like every other command).

- [ ] **Step 1: Write the failing tests**

Add to `CliRunnerTests`. Use a URL-routing mock fetcher; the Kick fixture JSON below is the shape `KickResponseParser.parseOfficialV1` already accepts.

```swift
private static let kickEnv = ["VREMIND_KICK_CLIENT_ID": " my-id ", "VREMIND_KICK_CLIENT_SECRET": "s3cr3t-value\n"]
private static let kickTokenJSON = #"{"access_token":"tok-123","expires_in":3600,"token_type":"Bearer"}"#
private static let kickV1LiveJSON = #"{"data":[{"broadcaster_user_id":123,"slug":"xqc","stream_title":"Late Night Variety","stream":{"is_live":true,"start_time":"2026-11-12T20:00:00Z"}}],"message":"OK"}"#

@Test func testRefreshUsesOfficialKickApiWhenCredentialsInEnvironment() async throws
// state → add --input https://kick.com/xqc → refresh with environment: Self.kickEnv
// fetcher: id.kick.com/oauth/token → 200 kickTokenJSON; api.kick.com/public/v1/channels → 200 kickV1LiveJSON;
//          anything else (YouTube default channel) → 404
// #expect(requestedURLs.contains { $0.hasPrefix("https://id.kick.com/oauth/token") })
// #expect(requestedURLs.contains { $0.hasPrefix("https://api.kick.com/public/v1/channels?slug=xqc") })
// #expect(!requestedURLs.contains { $0.contains("kick.com/api/v2/") })
// #expect(state.sections.live.first?.id == "kick:xqc")
// #expect(state.notifications.first?.kind == "live")

@Test func testRefreshFallsBackToKeylessKickWithoutCredentials() async throws
// same setup, environment: [:]
// #expect(requestedURLs.contains { $0.hasPrefix("https://kick.com/api/v2/channels/xqc") })
// #expect(!requestedURLs.contains { $0.contains("id.kick.com") })

@Test func testTestKickCredentialsOutcomes() async throws
// missing:   environment [:]  → outcome "validation_error", errorMessage "Both Client ID and Client Secret are required."
// ok:        token 200 kickTokenJSON → outcome "ok"; captured POST body == "grant_type=client_credentials&client_id=my-id&client_secret=s3cr3t-value"
//            (proves trimming), method "POST", Content-Type "application/x-www-form-urlencoded"
// rejected:  token 401 → outcome "auth_error", errorMessage == "Kick rejected these credentials (HTTP 401). Check your Client ID and Client Secret."
// 200 but body {"error":"x"} → outcome "network_error"
// server:    token 500 → outcome "network_error"
// thrown:    fetcher throws URLError(.notConnectedToInternet) → outcome "network_error"
// every case: #expect(!(response.errorMessage ?? "").contains("s3cr3t-value"))
// every case: response.state == nil (no data-dir state needed)
```

- [ ] **Step 2: Run to verify they fail**

Run: `swiftw` with `--filter "Kick"`
Expected: compile failure (`extra argument 'environment' in call`).

- [ ] **Step 3: Implement**
  - `execute`: thread `environment` into `runRefresh` and the new `"test-kick-credentials"` case. `test-kick-credentials` does not take the data-dir lock and does not read state.
  - Private helper `kickCredentials(from environment: [String: String]) -> KickCredentials?`: trim both values with `.whitespacesAndNewlines`; `nil` unless both non-empty.
  - `runRefresh`: `let engine = creds.map { c in StreamMonitorEngine(registry: .makeDefault(kickCredentialsProvider: { c })) } ?? StreamMonitorEngine()`.
  - `runTestKickCredentials`: POST to `KickStreamProvider.oauthTokenEndpoint` with headers `Content-Type: application/x-www-form-urlencoded`, `Accept: application/json`; body form-encoded with RFC 3986 unreserved set `A–Z a–z 0–9 - . _ ~` (same rule as `VRemindCore`'s `KickTokenCache.formEncode`). `ok` requires 2xx **and** a non-empty string `access_token` in the JSON. 400/401/403 → `auth_error` with the exact message above (substituting the code). Other status → `network_error` with `"Kick OAuth request failed (HTTP <code>)."`; 2xx without token → `"Kick returned an unexpected response."`; thrown error → `"Couldn't reach Kick: <error.localizedDescription>"`.
  - Add `test-kick-credentials` to the `missingCommand` list.

- [ ] **Step 4: Run to verify they pass**

Run: `swiftw` (full suite, no filter)
Expected: all tests pass (previous 12 + 3 new = 15).

- [ ] **Step 5: Commit**

```bash
git add VRemindCoreCLI/Sources/VRemindCoreCLIKit/CliRunner.swift VRemindCoreCLI/Tests/VRemindCoreCLITests/CliRunnerTests.swift
git commit -m "feat(cli): use Kick OAuth credentials from env and add test-kick-credentials"
```

---

### Task 2: `PlatformCatalog` and platform-aware view models

**Files:**
- Create: `VRemindWin/src/VRemindWin.Core/Models/PlatformCatalog.cs`
- Modify: `VRemindWin/src/VRemindWin.Core/Models/CliContracts.cs:30-32` (`PlatformBadgeHex`)
- Modify: `VRemindWin/src/VRemindWin.Core/ViewModels/PopoverViewModel.cs:36-61`
- Modify: `VRemindWin/src/VRemindWin.Core/ViewModels/OnboardingViewModel.cs:25-44`
- Test: `VRemindWin/tests/VRemindWin.Tests/PlatformCatalogTests.cs` (create)

**Interfaces:**
- Produces (namespace `VRemindWin.Core.Models`):
  - `public sealed record PlatformInfo(string Id, string DisplayName, string BadgeHex, string PopoverPlaceholder, string OnboardingPlaceholder);`
  - `public static class PlatformCatalog { IReadOnlyList<PlatformInfo> All; string Normalize(string? platform); PlatformInfo Get(string? platform); }` — `All` ordered youtube, twitch, kick, rumble; `Normalize` is case-insensitive and trims, unknown/null/blank → `"youtube"`.
  - Values are the spec table §5.1 verbatim (e.g. Kick: `"Kick"`, `"#FF53FC18"`, `"Add Kick username..."`, `"Enter Kick username (e.g. xqc)"`; Rumble: `"Rumble"`, `"#FF4A7031"`, `"Add Rumble handle (e.g. c/name)..."`, `"Enter Rumble channel (e.g. c/name or user/name)"`).

- [ ] **Step 1: Write the failing tests** in `PlatformCatalogTests.cs`

```csharp
[Theory]
[InlineData("youtube", "YouTube", "#FFFF0000")]
[InlineData("twitch", "Twitch", "#FF9146FF")]
[InlineData("kick", "Kick", "#FF53FC18")]
[InlineData("rumble", "Rumble", "#FF4A7031")]
public void Get_ReturnsSpecDisplayNameAndColor(string id, string name, string hex)
    // Assert.Equal(name, PlatformCatalog.Get(id).DisplayName); Assert.Equal(hex, PlatformCatalog.Get(id).BadgeHex);

[Theory]
[InlineData("KICK", "kick")] [InlineData(" Rumble ", "rumble")] [InlineData(null, "youtube")]
[InlineData("", "youtube")] [InlineData("myspace", "youtube")]
public void Normalize_IsCaseInsensitiveAndDefaultsToYouTube(string? input, string expected)

[Fact] public void All_IsOrderedYouTubeTwitchKickRumble()
    // Assert.Equal(new[] { "youtube", "twitch", "kick", "rumble" }, PlatformCatalog.All.Select(p => p.Id));

[Theory] [InlineData("kick", "#FF53FC18")] [InlineData("rumble", "#FF4A7031")] [InlineData("RUMBLE", "#FF4A7031")]
public void CliChannelItem_PlatformBadgeHex_UsesCatalog(string platform, string hex)

[Fact] public void PopoverViewModel_SelectingKick_KeepsKickAndUpdatesPlaceholderAndColor()
    // vm.SelectedPlatform = "kick"; Assert.Equal("kick", vm.SelectedPlatform);
    // Assert.Equal("Kick", vm.SelectedPlatformDisplayName); Assert.Equal("#FF53FC18", vm.SelectedPlatformColorHex);
    // Assert.Equal("Add Kick username...", vm.InputPlaceholder);
    // PropertyChanged raised for SelectedPlatform, InputPlaceholder, SelectedPlatformDisplayName, SelectedPlatformColorHex

[Fact] public void PopoverViewModel_AddChannel_PassesRumbleToCoordinator()
    // stub bridge captures platform arg of AddChannelAsync; vm.SelectedPlatform = "rumble"; NewHandleInput = "c/somerumble";
    // await vm.AddChannelCommandAsync(); Assert.Equal("rumble", capturedPlatform);

[Fact] public void OnboardingViewModel_SelectingRumble_KeepsRumbleAndUpdatesPlaceholder()
    // Assert.Equal("Enter Rumble channel (e.g. c/name or user/name)", vm.InputPlaceholder);
```

For the view-model tests, reuse the `StubCoreCliBridge` pattern from `CoordinatorAndViewModelTests.cs`; to avoid duplicating it, move `StubCoreCliBridge`, `FakeToastDispatcher`, and `MakeOkResponse` into a new `TestDoubles.cs` as `internal` types and have `CoordinatorAndViewModelTests` use them.

- [ ] **Step 2: Run to verify they fail**

Run: `dotnet test VRemindWin\tests\VRemindWin.Tests --filter "FullyQualifiedName~PlatformCatalogTests"`
Expected: build error, `PlatformCatalog` not found.

- [ ] **Step 3: Implement** `PlatformCatalog`, then make `CliChannelItem.PlatformBadgeHex => PlatformCatalog.Get(Platform).BadgeHex`, and replace the twitch/youtube ternaries in both view models with `PlatformCatalog.Normalize(value)` and `PlatformCatalog.Get(SelectedPlatform).<field>`.

- [ ] **Step 4: Run to verify they pass**

Run: `dotnet test VRemindWin\tests\VRemindWin.Tests`
Expected: all tests pass, including every pre-existing test.

- [ ] **Step 5: Commit**

```bash
git add VRemindWin/src/VRemindWin.Core VRemindWin/tests/VRemindWin.Tests
git commit -m "feat(core): add PlatformCatalog with Kick and Rumble"
```

---

### Task 3: DPAPI Kick credential store

**Files:**
- Create: `VRemindWin/src/VRemindWin.Core/Models/KickCredentials.cs`
- Create: `VRemindWin/src/VRemindWin.Core/Services/IKickCredentialStore.cs` (interface + `InMemoryKickCredentialStore`)
- Create: `VRemindWin/src/VRemindWin.Core/Services/DpapiKickCredentialStore.cs`
- Test: `VRemindWin/tests/VRemindWin.Tests/KickCredentialStoreTests.cs`

**Interfaces:**
- Produces:
  - `public sealed record KickCredentials(string ClientId, string ClientSecret);` (`VRemindWin.Core.Models`)
  - `public interface IKickCredentialStore { KickCredentials? Load(); void Save(KickCredentials credentials); void Clear(); }`
  - `public sealed class InMemoryKickCredentialStore : IKickCredentialStore` (used as the default when no store is injected, and by tests)
  - `public sealed class DpapiKickCredentialStore : IKickCredentialStore { public DpapiKickCredentialStore(string? dataDir = null); public string FilePath { get; } }` — `FilePath = Path.Combine(ChannelOrderPolicy.ResolveDefaultDataDirectory(dataDir), "kick-credentials.dat")`.

- [ ] **Step 1: Write the failing tests** (each test uses its own temp directory and deletes it)

```csharp
[Fact] public void SaveThenLoad_RoundTrips()
    // store.Save(new("id-1", "secret-xyz")); Assert.Equal(new KickCredentials("id-1", "secret-xyz"), new DpapiKickCredentialStore(dir).Load());

[Fact] public void SavedFile_DoesNotContainPlaintext()
    // bytes = File.ReadAllBytes(store.FilePath);
    // Assert.DoesNotContain("secret-xyz", Encoding.UTF8.GetString(bytes)); Assert.DoesNotContain("id-1", Encoding.UTF8.GetString(bytes));

[Fact] public void Load_ReturnsNull_WhenFileMissing()
[Fact] public void Load_ReturnsNull_WhenFileIsCorrupt()        // File.WriteAllBytes(path, [1,2,3,4])
[Fact] public void Load_ReturnsNull_WhenSavedValuesAreBlank()   // Save(new("  ", "x"))
[Fact] public void Clear_DeletesFile_AndIsIdempotent()          // Clear(); Assert.False(File.Exists); Clear(); (no throw)
[Fact] public void FilePath_IsKickCredentialsDatInDataDir()     // Assert.Equal(Path.Combine(dir, "kick-credentials.dat"), store.FilePath)
[Fact] public void InMemoryStore_RoundTripsAndClears()
```

- [ ] **Step 2: Run to verify they fail**

Run: `dotnet test VRemindWin\tests\VRemindWin.Tests --filter "FullyQualifiedName~KickCredentialStoreTests"`
Expected: build error, types not found.

- [ ] **Step 3: Implement**
  - Serialize `{"clientId":..,"clientSecret":..}` with `System.Text.Json`, UTF-8.
  - P/Invoke `crypt32.dll` `CryptProtectData` / `CryptUnprotectData` with `DATA_BLOB`, flag `CRYPTPROTECT_UI_FORBIDDEN = 0x1`, entropy = UTF-8 bytes of `"VRemind.KickCredentials.v1"`; free output with `kernel32` `LocalFree`.
  - `Save`: create directory if needed, write to `FilePath + ".tmp"`, then `File.Move(tmp, FilePath, overwrite: true)`.
  - `Load`: any exception (missing, decrypt failure, bad JSON) → `null`; blank trimmed id or secret → `null`.

- [ ] **Step 4: Run to verify they pass**

Run: `dotnet test VRemindWin\tests\VRemindWin.Tests`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add VRemindWin/src/VRemindWin.Core VRemindWin/tests/VRemindWin.Tests/KickCredentialStoreTests.cs
git commit -m "feat(core): add DPAPI-encrypted Kick credential store"
```

---

### Task 4: Bridge wiring — env vars scoped to `refresh` and `test-kick-credentials`

**Files:**
- Create: `VRemindWin/src/VRemindWin.Core/Services/KickCliEnvironment.cs`
- Modify: `VRemindWin/src/VRemindWin.Core/Services/ICoreCliBridge.cs` (add method)
- Modify: `VRemindWin/src/VRemindWin.Core/Services/CoreCliBridge.cs` (ctor, `RefreshAsync`, new method, `ExecuteAsync`)
- Modify: `VRemindWin/src/VRemindWin.Core/Services/StreamMonitorCoordinator.cs` (pass-through)
- Modify: `VRemindWin/tests/VRemindWin.Tests/TestDoubles.cs` (stub gains `OnTestKickCredentials`)
- Test: `VRemindWin/tests/VRemindWin.Tests/KickCliEnvironmentTests.cs`

**Interfaces:**
- Consumes: `KickCredentials`, `IKickCredentialStore` (Task 3).
- Produces:
  - `public static class KickCliEnvironment { public const string ClientIdVariable = "VREMIND_KICK_CLIENT_ID"; public const string ClientSecretVariable = "VREMIND_KICK_CLIENT_SECRET"; public static KickCredentials? ForCommand(string command, IKickCredentialStore? store, KickCredentials? explicitCredentials); public static void Apply(IDictionary<string, string?> environment, KickCredentials? credentials); }`
    - `ForCommand`: `"refresh"` → `store?.Load()`; `"test-kick-credentials"` → `explicitCredentials`; anything else → `null`.
    - `Apply`: non-null → set both keys; null → remove both keys.
  - `ICoreCliBridge.TestKickCredentialsAsync(string clientId, string clientSecret, CancellationToken ct = default) : Task<CliCommandResponse>`
  - `CoreCliBridge(string cliExePath, string? dataDir = null, IKickCredentialStore? kickCredentialStore = null)`
  - `StreamMonitorCoordinator.TestKickCredentialsAsync(string clientId, string clientSecret, CancellationToken ct = default) : Task<CliCommandResponse>` (straight pass-through; does not touch `CurrentState`).

- [ ] **Step 1: Write the failing tests**

```csharp
[Fact] public void ForCommand_Refresh_UsesStore()
    // store = new InMemoryKickCredentialStore(); store.Save(new("a","b"));
    // Assert.Equal(new KickCredentials("a","b"), KickCliEnvironment.ForCommand("refresh", store, null));
[Fact] public void ForCommand_Test_UsesExplicitCredentialsNotStore()
[Theory] [InlineData("state")] [InlineData("add")] [InlineData("remove")] [InlineData("settings")] [InlineData("check-update")]
public void ForCommand_OtherCommands_ReturnNull(string command)   // even when store has credentials
[Fact] public void Apply_Null_RemovesInheritedKickVariables()
    // env = new Dictionary<string,string?> { [ClientIdVariable] = "stale", [ClientSecretVariable] = "stale", ["PATH"] = "x" };
    // Apply(env, null); Assert.False(env.ContainsKey(ClientIdVariable)); Assert.False(env.ContainsKey(ClientSecretVariable)); Assert.Equal("x", env["PATH"]);
[Fact] public void Apply_Credentials_OverwritesInheritedValues()
[Fact] public async Task Coordinator_TestKickCredentialsAsync_PassesThroughToBridge()
    // stub captures (id, secret), returns Outcome "ok"; Assert.Equal("ok", (await coordinator.TestKickCredentialsAsync("i","s")).Outcome);
```

- [ ] **Step 2: Run to verify they fail**

Run: `dotnet test VRemindWin\tests\VRemindWin.Tests --filter "FullyQualifiedName~KickCliEnvironmentTests"`
Expected: build error.

- [ ] **Step 3: Implement**
  - `ExecuteAsync(IEnumerable<string> arguments, CancellationToken ct, KickCredentials? explicitKick = null)`: after building `psi`, call `KickCliEnvironment.Apply(psi.Environment, KickCliEnvironment.ForCommand(arguments.First(), _kickCredentialStore, explicitKick))`.
  - `TestKickCredentialsAsync` → `ExecuteAsync(["test-kick-credentials"], ct, new KickCredentials(clientId, clientSecret))`. Arguments contain only the command name (plus `--data-dir` as today).

- [ ] **Step 4: Run to verify they pass**

Run: `dotnet test VRemindWin\tests\VRemindWin.Tests`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add VRemindWin/src/VRemindWin.Core VRemindWin/tests/VRemindWin.Tests
git commit -m "feat(core): pass Kick credentials to CLI via scoped env vars"
```

---

### Task 5: `SettingsViewModel` Kick API state and actions

**Files:**
- Modify: `VRemindWin/src/VRemindWin.Core/ViewModels/SettingsViewModel.cs`
- Test: `VRemindWin/tests/VRemindWin.Tests/SettingsKickApiTests.cs`

**Interfaces:**
- Consumes: `IKickCredentialStore`, `InMemoryKickCredentialStore` (Task 3); `StreamMonitorCoordinator.TestKickCredentialsAsync` (Task 4).
- Produces (all raise `PropertyChanged`):
  - ctor: `SettingsViewModel(StreamMonitorCoordinator coordinator, StartupRegistryService startupRegistry, string appExePath, IKickCredentialStore? kickCredentialStore = null)` — null → `new InMemoryKickCredentialStore()`. On construction, if the store has credentials, `KickClientIdInput` = saved Client ID.
  - `string KickClientIdInput { get; set; }`, `string KickClientSecretInput { get; set; }`
  - `bool IsKickConfigured` (store currently has credentials)
  - `string KickStatusText` → `"Configured"` / `"Keyless"`
  - `string KickSecretPlaceholder` → `"Saved — enter a new secret to update"` when configured, else `"Client Secret"`
  - `bool IsTestingKick`, `bool CanSaveKick` (`!IsTestingKick && KickClientIdInput` non-blank), `bool CanClearKick` (configured or either input non-empty)
  - `string? KickFeedbackText`, `bool KickFeedbackIsError`, `bool HasKickFeedback`
  - `Task SaveAndTestKickCredentialsAsync()`, `void ClearKickCredentials()`
  - `public const string KickDocsUrl = "https://docs.kick.com";`

Behavior (spec §5.4): trim inputs; blank secret + configured → reuse stored secret; blank id, or blank secret while not configured → error `"Both Client ID and Client Secret are required."` with no CLI call. Outcome `"ok"` → `Save`, clear `KickClientSecretInput`, feedback `"Connected to Kick OAuth API"` (not error), fire-and-forget `_coordinator.RefreshAllAsync()`. Any other outcome → red feedback = `response.ErrorMessage ?? "Kick credential check failed."`, store untouched. Exception → red `"Couldn't run the Kick check: <ex.Message>"`, store untouched. `IsTestingKick` is reset in `finally`; a call while `IsTestingKick` is already true returns immediately. `ClearKickCredentials` → `store.Clear()`, both inputs empty, feedback null, fire-and-forget refresh. `PerformFactoryResetAsync` additionally clears the store, inputs, and feedback.

- [ ] **Step 1: Write the failing tests**

```csharp
[Fact] public void Unconfigured_ShowsKeylessAndPlainSecretPlaceholder()
    // Assert.False(vm.IsKickConfigured); Assert.Equal("Keyless", vm.KickStatusText); Assert.Equal("Client Secret", vm.KickSecretPlaceholder);
[Fact] public void Configured_PrefillsClientIdAndShowsSavedPlaceholder()
    // store pre-saved ("id-1","sec"); Assert.Equal("id-1", vm.KickClientIdInput); Assert.Equal("", vm.KickClientSecretInput);
    // Assert.Equal("Configured", vm.KickStatusText); Assert.Equal("Saved — enter a new secret to update", vm.KickSecretPlaceholder);
[Fact] public async Task SaveAndTest_Success_PersistsTrimmedValues_ClearsSecret_Refreshes()
    // inputs " id-1 " / "sec\r\n"; stub returns "ok" and captures args
    // Assert.Equal(("id-1","sec"), captured); Assert.Equal(new KickCredentials("id-1","sec"), store.Load());
    // Assert.Equal("", vm.KickClientSecretInput); Assert.Equal("Connected to Kick OAuth API", vm.KickFeedbackText);
    // Assert.False(vm.KickFeedbackIsError); Assert.True(vm.IsKickConfigured); Assert.Equal(1, bridge.RefreshCallCount) (await coordinator idle first)
[Fact] public async Task SaveAndTest_BlankSecretWhileConfigured_ReusesStoredSecret()
    // store ("old-id","old-sec"); vm.KickClientIdInput = "new-id"; secret blank → captured == ("new-id","old-sec"); store.Load() == ("new-id","old-sec")
[Fact] public async Task SaveAndTest_MissingSecretWhenUnconfigured_ShowsErrorWithoutCallingCli()
    // Assert.Equal("Both Client ID and Client Secret are required.", vm.KickFeedbackText); Assert.True(vm.KickFeedbackIsError); Assert.Equal(0, testCalls)
[Fact] public async Task SaveAndTest_AuthError_KeepsExistingCredentialsAndInputs()
    // store ("good-id","good-sec"); inputs "typo-id"/"typo-sec"; stub → Outcome "auth_error", ErrorMessage "Kick rejected these credentials (HTTP 401). Check your Client ID and Client Secret."
    // Assert.Equal(new KickCredentials("good-id","good-sec"), store.Load()); Assert.Equal("typo-sec", vm.KickClientSecretInput);
    // Assert.Equal(<that message>, vm.KickFeedbackText); Assert.True(vm.KickFeedbackIsError)
[Fact] public async Task SaveAndTest_BridgeThrows_ShowsErrorAndResetsTesting()               // Review Focus 3
    // stub throws InvalidOperationException("vremind-core.exe exited with code 1: boom")
    // Assert.StartsWith("Couldn't run the Kick check: ", vm.KickFeedbackText); Assert.False(vm.IsTestingKick); Assert.Null(store.Load())
[Fact] public async Task SaveAndTest_WhileAlreadyTesting_DoesNotStartSecondCall()            // Review Focus 2
    // stub awaits a TaskCompletionSource; start call A, start call B, complete; Assert.Equal(1, testCalls)
[Fact] public void Clear_RemovesStoredCredentialsAndInputs()
    // Assert.Null(store.Load()); Assert.Equal("", vm.KickClientIdInput); Assert.Equal("Keyless", vm.KickStatusText); Assert.Null(vm.KickFeedbackText)
[Fact] public async Task FactoryReset_ClearsKickCredentials()
[Fact] public async Task RestoreBackup_LeavesKickCredentialsIntact()                           // Review Focus 4
    // stub OnRestoreBackup → Outcome "restored" with state; Assert.Equal(saved, store.Load())
```

- [ ] **Step 2: Run to verify they fail**

Run: `dotnet test VRemindWin\tests\VRemindWin.Tests --filter "FullyQualifiedName~SettingsKickApiTests"`
Expected: build error, members missing.

- [ ] **Step 3: Implement** the members and behavior listed above in `SettingsViewModel.cs`.

- [ ] **Step 4: Run to verify they pass**

Run: `dotnet test VRemindWin\tests\VRemindWin.Tests`
Expected: all pass, including the existing `SettingsViewModel` tests that use the 3-argument ctor.

- [ ] **Step 5: Commit**

```bash
git add VRemindWin/src/VRemindWin.Core/ViewModels/SettingsViewModel.cs VRemindWin/tests/VRemindWin.Tests/SettingsKickApiTests.cs
git commit -m "feat(settings): add Kick API save, test, and clear flows"
```

---

### Task 6: WinUI views and app wiring

**Files:**
- Modify: `VRemindWin/src/VRemindWin/Views/PopoverView.xaml:256` (empty-state text) and `:351-362` (combo items)
- Modify: `VRemindWin/src/VRemindWin/Views/OnboardingWindow.xaml:90-101` (combo items)
- Modify: `VRemindWin/src/VRemindWin/Views/SettingsWindow.xaml` (new card between the Updates card ending at line 167 and the Data & Backup card starting at line 169)
- Modify: `VRemindWin/src/VRemindWin/Views/SettingsWindow.xaml.cs` (handlers)
- Modify: `VRemindWin/src/VRemindWin/App.xaml.cs:49,61` (wiring)

**Interfaces:**
- Consumes: everything from Tasks 2–5.

- [ ] **Step 1: Popover & Onboarding.** After the Twitch item in each `PlatformComboBox`, add `ComboBoxItem Tag="kick"` (7×7 `Ellipse Fill="#FF53FC18"`, `TextBlock Text="Kick" FontSize="12"`) and `ComboBoxItem Tag="rumble"` (`#FF4A7031`, `"Rumble"`), matching the existing items' markup. Change the Popover empty-state text to `Add a YouTube, Twitch, Kick, or Rumble channel below`. Keep `MinWidth` values; widen only if "Rumble" truncates.

- [ ] **Step 2: Settings card.** Same card chrome as its neighbors (`Padding="14,12"`, `CornerRadius="8"`, `CardBackgroundFillColorDefaultBrush`, `CardStrokeColorDefaultBrush`, `BorderThickness="1"`), containing:
  - Header grid: left = 8×8 `#FF53FC18` ellipse + `Kick API (Optional)` (13, SemiBold); right = pill `Border` (`CornerRadius="10"`, `Padding="8,2"`) with `Text="{x:Bind ViewModel.KickStatusText, Mode=OneWay}"`; background `#2953FC18` when `IsKickConfigured`, else `SubtleFillColorSecondaryBrush`.
  - Helper text (11.5, secondary, wrap): `Add your own Kick app credentials for reliable live detection (avoids Cloudflare blocks). Encrypted locally on this PC and excluded from backups.`
  - `TextBox Header="Client ID"` two-way bound to `KickClientIdInput` (`UpdateSourceTrigger=PropertyChanged`).
  - `PasswordBox x:Name="KickSecretBox" Header="Client Secret"`, `PlaceholderText` bound to `KickSecretPlaceholder`; `PasswordChanged` → `ViewModel.KickClientSecretInput = KickSecretBox.Password`. When the VM clears `KickClientSecretInput` (success/clear/reset), the code-behind sets `KickSecretBox.Password = ""` via a `PropertyChanged` listener (unsubscribe in `Closed`).
  - Actions: `Save & Test` (`AccentButtonStyle`, `IsEnabled` bound to `CanSaveKick`), `Clear` (`IsEnabled` bound to `CanClearKick`), `HyperlinkButton Content="Kick Developer Docs"` → `OpenUrlString(SettingsViewModel.KickDocsUrl)`. A small `ProgressRing` visible while `IsTestingKick`.
  - Feedback `TextBlock` bound to `KickFeedbackText`, visible via `HasKickFeedback`, foreground `#FFEF4444` when `KickFeedbackIsError` else `#FF22C55E` (use a converter in `UiConverters.cs` or `UiBindingHelpers`).
  - `SaveKick_Click` → `async void` wrapper awaiting `ViewModel.SaveAndTestKickCredentialsAsync()` inside try/catch that calls `Program.WriteCrashLog("SettingsWindow.SaveKick", ex)` (same pattern as `FactoryReset_Click`). `ClearKick_Click` → `ViewModel.ClearKickCredentials()`.

- [ ] **Step 3: App wiring.** In `OnLaunched` create one `var kickStore = new DpapiKickCredentialStore();` and pass it to `new CoreCliBridge(cliExePath, kickCredentialStore: kickStore)` and `new SettingsViewModel(_coordinator, startupRegistry, appExePath, kickStore)`.

- [ ] **Step 4: Build**

Run: `dotnet build VRemindWin\src\VRemindWin\VRemindWin.csproj -c Debug -p:Platform=x64`
Expected: `Build succeeded.` with 0 errors.

- [ ] **Step 5: Commit**

```bash
git add VRemindWin/src/VRemindWin
git commit -m "feat(ui): Kick and Rumble pickers and Kick API settings card"
```

---

### Task 7: Rebuild CLI artifact and full verification

**Files:**
- Modify: `artifacts/cli/*` (rebuilt binary; commit only if `artifacts/` is tracked — check `git ls-files artifacts | Select-Object -First 1`)
- Modify: `CHANGELOG.md` (add an "Unreleased" entry: Kick & Rumble support in the UI, optional encrypted Kick API credentials)

- [ ] **Step 1: Rebuild the CLI**

Run: `powershell -ExecutionPolicy Bypass -File .\scripts\build-cli.ps1 -Configuration release -Architecture x64`
Expected: ends with `Staged vremind-core.exe and 32 Swift runtime DLLs (x64) into ...\artifacts\cli`.

- [ ] **Step 2: Smoke-test the new command against the real binary**

Run:
```powershell
$env:VREMIND_KICK_CLIENT_ID=''; $env:VREMIND_KICK_CLIENT_SECRET=''
& .\artifacts\cli\vremind-core.exe test-kick-credentials --data-dir $env:TEMP\vremind-smoke
```
Expected: JSON containing `"outcome":"validation_error"`.

- [ ] **Step 3: Run every suite**

Run: `swiftw` for `VRemindCore` (swap `--package-path VRemindCore`), `swiftw` for `VRemindCoreCLI`, then `dotnet test VRemindWin\tests\VRemindWin.Tests`.
Expected: VRemindCore 87 passed; VRemindCoreCLI 15 passed; dotnet all passed, 0 failed.

- [ ] **Step 4: Manual check (human)** — launch the app; add `https://kick.com/xqc` and `c/somerumble`; confirm lime and moss dots in the list and dropdowns; enter bogus Kick credentials and see the red error; Clear returns the pill to `Keyless`.

- [ ] **Step 5: Commit**

```bash
git add CHANGELOG.md artifacts/cli
git commit -m "chore: rebuild vremind-core and note Kick/Rumble support"
```
