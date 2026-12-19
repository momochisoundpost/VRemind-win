using VRemindWin.Core.Models;
using VRemindWin.Core.Services;
using VRemindWin.Core.ViewModels;
using Xunit;

namespace VRemindWin.Tests;

public sealed class SettingsKickApiTests
{
    private static (SettingsViewModel Vm, StubCoreCliBridge Bridge, InMemoryKickCredentialStore Store, StreamMonitorCoordinator Coordinator) CreateSut(
        KickCredentials? initial = null)
    {
        var bridge = new StubCoreCliBridge();
        var coordinator = new StreamMonitorCoordinator(bridge, new FakeToastDispatcher());
        var store = new InMemoryKickCredentialStore();
        if (initial is not null)
        {
            store.Save(initial);
        }
        var registry = new StartupRegistryService();
        var vm = new SettingsViewModel(coordinator, registry, @"C:\VRemind\VRemindWin.exe", store);
        return (vm, bridge, store, coordinator);
    }

    [Fact]
    public void Unconfigured_ShowsKeylessAndPlainSecretPlaceholder()
    {
        var (vm, _, _, _) = CreateSut();

        Assert.False(vm.IsKickConfigured);
        Assert.Equal("Keyless", vm.KickStatusText);
        Assert.Equal("Client Secret", vm.KickSecretPlaceholder);
    }

    [Fact]
    public void Configured_PrefillsClientIdAndShowsSavedPlaceholder()
    {
        var (vm, _, _, _) = CreateSut(new KickCredentials("id-1", "sec"));

        Assert.Equal("id-1", vm.KickClientIdInput);
        Assert.Equal("", vm.KickClientSecretInput);
        Assert.Equal("Configured", vm.KickStatusText);
        Assert.Equal("Saved — enter a new secret to update", vm.KickSecretPlaceholder);
    }

    [Fact]
    public async Task SaveAndTest_Success_PersistsTrimmedValues_ClearsSecret_Refreshes()
    {
        var (vm, bridge, store, _) = CreateSut();
        (string Id, string Secret)? captured = null;
        var refreshTcs = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        bridge.OnTestKickCredentials = (id, secret, _) =>
        {
            captured = (id, secret);
            return Task.FromResult(new CliCommandResponse("ok", null, null, null));
        };
        bridge.OnRefresh = _ =>
        {
            refreshTcs.TrySetResult();
            return Task.FromResult(TestResponses.MakeOkResponse());
        };

        vm.KickClientIdInput = " id-1 ";
        vm.KickClientSecretInput = "sec\r\n";

        await vm.SaveAndTestKickCredentialsAsync();
        await refreshTcs.Task.WaitAsync(TimeSpan.FromSeconds(5));

        Assert.Equal(("id-1", "sec"), captured);
        Assert.Equal(new KickCredentials("id-1", "sec"), store.Load());
        Assert.Equal("", vm.KickClientSecretInput);
        Assert.Equal("Connected to Kick OAuth API", vm.KickFeedbackText);
        Assert.False(vm.KickFeedbackIsError);
        Assert.True(vm.IsKickConfigured);
        Assert.Equal(1, bridge.RefreshCallCount);
    }

    [Fact]
    public async Task SaveAndTest_BlankSecretWhileConfigured_ReusesStoredSecret()
    {
        var (vm, bridge, store, _) = CreateSut(new KickCredentials("old-id", "old-sec"));
        (string Id, string Secret)? captured = null;
        bridge.OnTestKickCredentials = (id, secret, _) =>
        {
            captured = (id, secret);
            return Task.FromResult(new CliCommandResponse("ok", null, null, null));
        };

        vm.KickClientIdInput = "new-id";
        vm.KickClientSecretInput = "";

        await vm.SaveAndTestKickCredentialsAsync();

        Assert.Equal(("new-id", "old-sec"), captured);
        Assert.Equal(new KickCredentials("new-id", "old-sec"), store.Load());
    }

    [Fact]
    public async Task SaveAndTest_MissingSecretWhenUnconfigured_ShowsErrorWithoutCallingCli()
    {
        var (vm, bridge, _, _) = CreateSut();
        var testCalls = 0;
        bridge.OnTestKickCredentials = (_, _, _) =>
        {
            testCalls++;
            return Task.FromResult(new CliCommandResponse("ok", null, null, null));
        };

        vm.KickClientIdInput = "id-1";
        vm.KickClientSecretInput = "   ";

        await vm.SaveAndTestKickCredentialsAsync();

        Assert.Equal("Both Client ID and Client Secret are required.", vm.KickFeedbackText);
        Assert.True(vm.KickFeedbackIsError);
        Assert.Equal(0, testCalls);
    }

    [Fact]
    public async Task SaveAndTest_AuthError_KeepsExistingCredentialsAndInputs()
    {
        const string authErrorMsg = "Kick rejected these credentials (HTTP 401). Check your Client ID and Client Secret.";
        var (vm, bridge, store, _) = CreateSut(new KickCredentials("good-id", "good-sec"));
        bridge.OnTestKickCredentials = (_, _, _) =>
            Task.FromResult(new CliCommandResponse("auth_error", authErrorMsg, null, null));

        vm.KickClientIdInput = "typo-id";
        vm.KickClientSecretInput = "typo-sec";

        await vm.SaveAndTestKickCredentialsAsync();

        Assert.Equal(new KickCredentials("good-id", "good-sec"), store.Load());
        Assert.Equal("typo-sec", vm.KickClientSecretInput);
        Assert.Equal(authErrorMsg, vm.KickFeedbackText);
        Assert.True(vm.KickFeedbackIsError);
    }

    [Fact]
    public async Task SaveAndTest_BridgeThrows_ShowsErrorAndResetsTesting()
    {
        var (vm, bridge, store, _) = CreateSut();
        bridge.OnTestKickCredentials = (_, _, _) =>
            throw new InvalidOperationException("vremind-core.exe exited with code 1: boom");

        vm.KickClientIdInput = "id-1";
        vm.KickClientSecretInput = "sec-1";

        await vm.SaveAndTestKickCredentialsAsync();

        Assert.StartsWith("Couldn't run the Kick check: ", vm.KickFeedbackText);
        Assert.True(vm.KickFeedbackIsError);
        Assert.False(vm.IsTestingKick);
        Assert.Null(store.Load());
    }

    [Fact]
    public async Task SaveAndTest_WhileAlreadyTesting_DoesNotStartSecondCall()
    {
        var (vm, bridge, _, _) = CreateSut();
        var tcs = new TaskCompletionSource<CliCommandResponse>(TaskCreationOptions.RunContinuationsAsynchronously);
        var testCalls = 0;
        bridge.OnTestKickCredentials = (_, _, _) =>
        {
            testCalls++;
            return tcs.Task;
        };

        vm.KickClientIdInput = "id-1";
        vm.KickClientSecretInput = "sec-1";

        var taskA = vm.SaveAndTestKickCredentialsAsync();
        var taskB = vm.SaveAndTestKickCredentialsAsync();
        tcs.SetResult(new CliCommandResponse("ok", null, null, null));
        await Task.WhenAll(taskA, taskB);

        Assert.Equal(1, testCalls);
    }

    [Fact]
    public void Clear_RemovesStoredCredentialsAndInputs()
    {
        var (vm, _, store, _) = CreateSut(new KickCredentials("id-1", "sec-1"));

        vm.ClearKickCredentials();

        Assert.Null(store.Load());
        Assert.Equal("", vm.KickClientIdInput);
        Assert.Equal("Keyless", vm.KickStatusText);
        Assert.Null(vm.KickFeedbackText);
    }

    [Fact]
    public async Task FactoryReset_ClearsKickCredentials()
    {
        var (vm, _, store, _) = CreateSut(new KickCredentials("id-1", "sec-1"));

        await vm.PerformFactoryResetAsync();

        Assert.Null(store.Load());
        Assert.Equal("", vm.KickClientIdInput);
        Assert.Equal("", vm.KickClientSecretInput);
        Assert.Equal("Keyless", vm.KickStatusText);
        Assert.Null(vm.KickFeedbackText);
    }

    [Fact]
    public async Task RestoreBackup_LeavesKickCredentialsIntact()
    {
        var saved = new KickCredentials("saved-id", "saved-sec");
        var (vm, bridge, store, _) = CreateSut(saved);
        bridge.OnRestoreBackup = (_, _) =>
            Task.FromResult(new CliCommandResponse("restored", null, null, TestResponses.MakeOkResponse().State));

        var result = await vm.RestoreBackupFromFileAsync(@"C:\temp\backup.json");

        Assert.True(result);
        Assert.Equal(saved, store.Load());
    }
}
