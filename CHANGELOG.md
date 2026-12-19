# Changelog

## [Unreleased]

### What's New
- **Kick & Rumble Support:**
  - Added **Kick** (`#FF53FC18`) and **Rumble** (`#FF4A7031`) to the Popover and Onboarding platform pickers, row indicator dots, and empty-state hint text, centralized via `PlatformCatalog`.
- **Optional Encrypted Kick API Credentials:**
  - Added an optional **Kick API (Optional)** card in **Settings → General** so users can supply their own Kick OAuth 2.1 `Client ID` and `Client Secret` for reliable official API v1 live detection.
  - Credentials are encrypted locally per Windows user via Win32 DPAPI (`%APPDATA%\VRemind\kick-credentials.dat`), passed to `vremind-core.exe` only through scoped child-process environment variables (`refresh` and `test-kick-credentials`), excluded from backups, and cleared on Factory Reset.

## [1.3.6] - 2026-11-17

### Release Notes
**It's either a global holiday or another plague according to HR. Either way, I'm going on holiday.**

After 13 years of waiting, GTA 6 early gameplay streams are finally here — which legally qualifies as a global holiday on my calendar, even if HR keeps calling it "another plague" and sending passive-aggressive calendar reminders about PTO approval. Since I'm mentally already out of office with streams open on every monitor, `v1.3.6` turns VRemind Miami Vice purple so the tray can celebrate while I pretend I'm unreachable.

### What's New
- **Miami Vice GTA 6 Live Takeover:**
  - Whenever a watched channel goes live with `GTA 6` (`GTA 6`, `GTA6`, `GTA VI`, `GTAVI`, `Grand Theft Auto 6`, or `Grand Theft Auto VI`) in its stream title, the live indicators switch to a Miami Vice purple gradient (`#8B5CF6` → `#D946EF`) across the streamer's avatar ring, `LIVE` pill, live timer, the popover's `N LIVE` badge, and the `LIVE NOW` section header.
  - Automatically triggers the DirectX 10 confetti overlay while the popover is open (respecting **Reduce Motion**), and leaves `UPCOMING` streams untouched until they actually go live.
- **Purple System Tray Icon & Holiday Tooltip:**
  - Added a dedicated `#A855F7` purple tray antenna icon (`tray-gta6.ico`) with the tooltip `VRemind (Live now - GTA 6)` whenever a GTA 6 stream is live, reverting cleanly to standard red or idle once the broadcast ends.
- **Zero `VRemindCore` Changes:**
  - Detection and takeover styling live entirely in the Windows layer (`VRemindWin` / `VRemindWin.Core`), leaving `VRemindCore` untouched.

## [1.3.3] - 2026-11-14

### Release Notes
**The Windows port is now officially more capable than the original Mac app. I don't know how we got here either.**

`v1.3.1` was supposed to just match the Mac version, and `v1.3.2` was supposed to just fix an ugly border. Naturally, `v1.3.3` escalates things by adding a feature the Mac version doesn't even have yet, while evicting the last remnants of 1995-era Win32 window frames from the rest of the app.

### What's New
- **Drag-to-Reorder Your Watchlist:**
  - Previously, your channels sat in the exact order you added them forever, like a permanent record of your impulse decisions. Now you can click and drag any channel up or down inside `LIVE NOW`, `UPCOMING`, or `OFFLINE` to put your actual favorites at the top.
  - Other rows politely slide out of the way while you drag, normal clicks still open the stream, and the trash icon still deletes channels without accidentally dragging them into oblivion.
- **100% Win32-Free Window UI:**
  - Fixing the tray popup in `v1.3.2` had the unfortunate side effect of making the Settings, Onboarding, and Software Update windows look ten times worse by comparison — still rocking blinding white Win32 title bars, tiny 16×16 corner icons, and grayed-out Minimize/Maximize buttons that existed solely to tell you "no."
  - All of that is gone. Every window in the app now uses a clean, seamless UWP frame (like the native Windows Settings app) with a matching dark/light title bar, a single `✕` close button, crisp borders on Windows 10, and native rounded corners on Windows 11.

## [1.3.2] - 2026-11-14

### Release Notes
**Evan, you son of a ##### you spotted a first bug!**

I asked my friend Evan to test my new Windows port of my beloved Mac utility app, and spotted an ugly chunky white border around the tray popup. For a while I just shrugged it off thinking *"probably because I'm using the Aero Lite theme on light mode."* Nope — Evan fired it up on Windows 11 and sent back a screenshot with the exact same cursed dialog box frame and dark corner triangles peeking out. And jesus christ it's ugly mate.

### What's Fixed
- **Killed the Ghost Win32 Dialog Frame (`PopoverWindow`):** `OverlappedPresenter.SetBorderAndTitleBar(false, false)` was still leaving `WS_DLGFRAME`, `WS_SYSMENU`, and `WS_EX_WINDOWEDGE` intact behind the scenes (shrinking `ClientRect` to `354×434` inside `360×440`), causing the 3px white border and corner gaps on both Windows 10 and Windows 11. `PopoverWindow` now strips those residual frame/edge flags, handles `WM_NCCALCSIZE` (`0`) so `ClientRect == WindowRect`, and preserves `WS_EX_TOOLWINDOW | WS_EX_TOPMOST`.
- **Clean OS-Appropriate Framing (`PopoverView` + DWM):**
  - **Windows 11 (build `22000+`):** Applies native DWM rounded corners (`DWMWCP_ROUND`), drop shadow (`DwmExtendFrameIntoClientArea`), and theme-synced 1px `DWMWA_BORDER_COLOR` (`#3E3E3E` dark / `#D6D6D6` light), while flattening the XAML root card (`0`) so DWM clips cleanly with zero corner triangles or double borders.
  - **Windows 10 (including Aero Lite light & dark modes, or DWM fallback):** Uses a flush `0` corner radius with `BackgroundSizing="OuterBorderEdge"` and a crisp `1` DIP theme-matched hairline border (`#D6D6D6` light / `#3E3E3E` dark) — no harsh borders, no corner gaps.

## [1.3.1] - 2026-11-14

### Release Notes
**G'day and welcome to Everything Windows!** VRemind is officially coming to Windows with the same energy as the Mac version. Now it's 100% feature-parity (at least the main part, I'm still figuring out the Windows widgets).

Instead of rewriting YouTube and Twitch scraping in a second language or packing Electron + Chromium just to tell you when someone goes live, `VRemind-win` snaps the exact Swift [`VRemindCore`](https://github.com/momochisoundpost/VRemindCore) engine straight into a native unpackaged **WinUI 3** system tray app — running all the way back to **Windows 10 version 1809 (LTSC 2019)** through **Windows 11**.

### Highlights & What's New

#### 🧱 Drop-In Swift `VRemindCore` + Native WinUI 3 Tray Host
- **System Tray Status & Flyout (`360×440` DIP):** Sits cleanly in the Windows notification area with solid normal/red-live antenna icons, left-click DPI-aware flyout anchored near your tray icon, and right-click context menu (`Open VRemind`, `Refresh Now`, `Settings...`, `Quit VRemind`).
- **YouTube & Twitch Support (Zero API Keys):** Add creators by YouTube `@handle`, Twitch username, or full channel URL with automatic platform detection, color-coded avatar platform badges, and bounded 3-concurrent polling that automatically pauses on sleep/lock and resumes on wake/unlock.
- **Unpackaged 1809-Compatible Toast Alerts:** Classic `ToastNotificationManager` + COM `INotificationActivationCallback` pipeline with single-instance pipe routing so alerts and click-to-open work without Microsoft Store packaging.

#### 🎉 DirectX 10 Hardware-Accelerated Celebration Mode & Reduce Motion
- **Multilingual Milestone Detection:** Detects birthday, debut, re-debut, and anniversary streams across **English, Indonesian, and Japanese** stream titles (plus the December 31 birthday surprise for `@bukancaitlyn`).
- **DirectX 10 Confetti Rain (`ConfettiOverlayControl`):** Pre-allocated shapes driven by `CompositionTarget.Rendering` and GPU-backed `CompositeTransform` (`D3D_FEATURE_LEVEL_10_0` compatible) with zero CPU layout passes per frame and zero idle CPU/GPU usage when hidden.
- **Smooth 2-Hue Shifting Rainbow Gradient & Reduce Motion:** Celebrating badges, avatar rings, timestamps, and headers smoothly shift two neighboring hues (`6.0s` cycle in normal mode; `36.0s` calm cycle with confetti disabled when **Reduce Motion** is enabled).

#### ⚙️ 3-Tab Settings, First-Run Onboarding, Backup & Native Markdown/Video Updater
- **First-Run Onboarding (`OnboardingWindow`):** Pick your starter creator, test Windows toast notifications, and choose GitHub auto-update preferences on initial launch or after factory reset.
- **3-Tab Settings (`General`, `Notifications`, `About`):** Launch at Windows login (`HKCU\...\Run`), Reduce Motion, GitHub auto-update checks (including the *"Did you steal Caitlyn's computer?"* Easter egg), portable schema-v1 **JSON Backup & Restore** (`vremind-backup-YYYY-MM-DD.json`, compatible across macOS and Windows), Factory Reset, notification diagnostics + Windows Notification Settings shortcut, and social links.
- **Native Markdown & Looping Video Updater (`UpdateAvailableWindow`):** Renders GitHub Flavored Markdown release notes and `<video>` / `.mp4` clips natively in WinUI 3 (`MarkdownViewControl` + `MediaPlayerElement`) with zero `WebView2` dependency.

### Known Scope
- **Windows 11 Desktop Widget Provider:** Deferred to a future update — core tray monitoring, alerts, celebration mode, backup/restore, onboarding, and updater are at 100% parity with macOS `VRemind` v1.3.1.
