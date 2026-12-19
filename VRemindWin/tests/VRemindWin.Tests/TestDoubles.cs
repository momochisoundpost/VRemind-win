using VRemindWin.Core.Models;
using VRemindWin.Core.Services;

namespace VRemindWin.Tests;

internal sealed class FakeToastDispatcher : IToastNotificationDispatcher
{
    public List<CliNotificationItem> Dispatched { get; } = [];

    public void Dispatch(CliNotificationItem item)
    {
        Dispatched.Add(item);
    }
}

internal sealed class StubCoreCliBridge : ICoreCliBridge
{
    public Func<CancellationToken, Task<CliCommandResponse>>? OnGetState { get; set; }
    public Func<CancellationToken, Task<CliCommandResponse>>? OnRefresh { get; set; }
    public Func<string, string, bool, CancellationToken, Task<CliCommandResponse>>? OnAddChannel { get; set; }
    public Func<string, CancellationToken, Task<CliCommandResponse>>? OnRemoveChannel { get; set; }
    public Func<AppSettingsDto, CancellationToken, Task<CliCommandResponse>>? OnUpdateSettings { get; set; }
    public Func<string, string, string, CancellationToken, Task<CliCommandResponse>>? OnCompleteOnboarding { get; set; }
    public Func<CancellationToken, Task<CliCommandResponse>>? OnResetFactoryDefaults { get; set; }
    public Func<string, CancellationToken, Task<CliCommandResponse>>? OnExportBackup { get; set; }
    public Func<string, CancellationToken, Task<CliCommandResponse>>? OnValidateBackup { get; set; }
    public Func<string, CancellationToken, Task<CliCommandResponse>>? OnRestoreBackup { get; set; }
    public Func<bool, CancellationToken, Task<CliCommandResponse>>? OnCheckForUpdates { get; set; }
    public Func<string, string, CancellationToken, Task<CliCommandResponse>>? OnTestKickCredentials { get; set; }
    public Func<IReadOnlyList<string>, CancellationToken, Task>? OnReorderChannels { get; set; }

    public int RefreshCallCount { get; private set; }
    public int GetStateCallCount { get; private set; }
    private CliCommandResponse? _lastMutatedResponse;

    public Task<CliCommandResponse> GetStateAsync(CancellationToken ct = default)
    {
        GetStateCallCount++;
        return OnGetState is not null
            ? OnGetState(ct)
            : Task.FromResult(_lastMutatedResponse ?? TestResponses.MakeOkResponse());
    }

    public Task<CliCommandResponse> RefreshAsync(CancellationToken ct = default)
    {
        RefreshCallCount++;
        return OnRefresh is not null
            ? OnRefresh(ct)
            : Task.FromResult(_lastMutatedResponse ?? TestResponses.MakeOkResponse());
    }

    public async Task<CliCommandResponse> AddChannelAsync(string platform, string input, bool ignoreSecret = false, CancellationToken ct = default)
    {
        var resp = OnAddChannel is not null
            ? await OnAddChannel(platform, input, ignoreSecret, ct)
            : TestResponses.MakeOkResponse();
        if (resp.State is not null) _lastMutatedResponse = resp;
        return resp;
    }

    public async Task<CliCommandResponse> RemoveChannelAsync(string channelId, CancellationToken ct = default)
    {
        var resp = OnRemoveChannel is not null
            ? await OnRemoveChannel(channelId, ct)
            : TestResponses.MakeOkResponse();
        if (resp.State is not null) _lastMutatedResponse = resp;
        return resp;
    }

    public async Task<CliCommandResponse> UpdateSettingsAsync(AppSettingsDto settings, CancellationToken ct = default)
    {
        var resp = OnUpdateSettings is not null
            ? await OnUpdateSettings(settings, ct)
            : TestResponses.MakeOkResponse(settings: settings);
        if (resp.State is not null) _lastMutatedResponse = resp;
        return resp;
    }

    public async Task<CliCommandResponse> CompleteOnboardingAsync(string platform, string input, string updateConsent, CancellationToken ct = default)
    {
        var resp = OnCompleteOnboarding is not null
            ? await OnCompleteOnboarding(platform, input, updateConsent, ct)
            : TestResponses.MakeOkResponse();
        if (resp.State is not null) _lastMutatedResponse = resp;
        return resp;
    }

    public async Task<CliCommandResponse> ResetFactoryDefaultsAsync(CancellationToken ct = default)
    {
        var resp = OnResetFactoryDefaults is not null
            ? await OnResetFactoryDefaults(ct)
            : TestResponses.MakeOkResponse();
        if (resp.State is not null) _lastMutatedResponse = resp;
        return resp;
    }

    public Task<CliCommandResponse> ExportBackupAsync(string filePath, CancellationToken ct = default)
    {
        return OnExportBackup is not null
            ? OnExportBackup(filePath, ct)
            : Task.FromResult(_lastMutatedResponse ?? TestResponses.MakeOkResponse());
    }

    public Task<CliCommandResponse> ValidateBackupAsync(string filePath, CancellationToken ct = default)
    {
        return OnValidateBackup is not null
            ? OnValidateBackup(filePath, ct)
            : Task.FromResult(_lastMutatedResponse ?? TestResponses.MakeOkResponse());
    }

    public async Task<CliCommandResponse> RestoreBackupAsync(string filePath, CancellationToken ct = default)
    {
        var resp = OnRestoreBackup is not null
            ? await OnRestoreBackup(filePath, ct)
            : TestResponses.MakeOkResponse();
        if (resp.State is not null) _lastMutatedResponse = resp;
        return resp;
    }

    public Task<CliCommandResponse> CheckForUpdatesAsync(bool manual = false, CancellationToken ct = default)
    {
        return OnCheckForUpdates is not null
            ? OnCheckForUpdates(manual, ct)
            : Task.FromResult(TestResponses.MakeOkResponse());
    }

    public Task<CliCommandResponse> TestKickCredentialsAsync(string clientId, string clientSecret, CancellationToken ct = default)
    {
        return OnTestKickCredentials is not null
            ? OnTestKickCredentials(clientId, clientSecret, ct)
            : Task.FromResult(new CliCommandResponse("ok", null, null, null));
    }

    public Task ReorderChannelsAsync(IReadOnlyList<string> orderedSectionIds, CancellationToken ct = default)
    {
        return OnReorderChannels is not null
            ? OnReorderChannels(orderedSectionIds, ct)
            : Task.CompletedTask;
    }
}

internal static class TestResponses
{
    public static CliCommandResponse MakeOkResponse(
        IReadOnlyList<CliChannelItem>? live = null,
        IReadOnlyList<CliChannelItem>? upcoming = null,
        IReadOnlyList<CliChannelItem>? offline = null,
        IReadOnlyList<CliNotificationItem>? notifications = null,
        AppSettingsDto? settings = null)
    {
        var liveList = live ?? [];
        var upcomingList = upcoming ?? [];
        var offlineList = offline ?? [];
        return new CliCommandResponse(
            Outcome: "ok",
            ErrorMessage: null,
            SecretDialog: null,
            State: new CliStateEnvelope(
                LiveCount: liveList.Count,
                Sections: new CliSections(liveList, upcomingList, offlineList),
                Settings: settings ?? new AppSettingsDto(false, true, false, true, false, "undecided", null, null, false, null),
                Notifications: notifications ?? []
            )
        );
    }
}
