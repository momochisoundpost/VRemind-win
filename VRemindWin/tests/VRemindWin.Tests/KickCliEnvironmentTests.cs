using VRemindWin.Core.Models;
using VRemindWin.Core.Services;
using Xunit;

namespace VRemindWin.Tests;

public sealed class KickCliEnvironmentTests
{
    [Fact]
    public void ForCommand_Refresh_UsesStore()
    {
        var store = new InMemoryKickCredentialStore();
        store.Save(new KickCredentials("a", "b"));

        var result = KickCliEnvironment.ForCommand("refresh", store, null);

        Assert.Equal(new KickCredentials("a", "b"), result);
    }

    [Fact]
    public void ForCommand_Test_UsesExplicitCredentialsNotStore()
    {
        var store = new InMemoryKickCredentialStore();
        store.Save(new KickCredentials("stored-id", "stored-secret"));
        var explicitCreds = new KickCredentials("explicit-id", "explicit-secret");

        var result = KickCliEnvironment.ForCommand("test-kick-credentials", store, explicitCreds);

        Assert.Equal(explicitCreds, result);
    }

    [Theory]
    [InlineData("state")]
    [InlineData("add")]
    [InlineData("remove")]
    [InlineData("settings")]
    [InlineData("check-update")]
    public void ForCommand_OtherCommands_ReturnNull(string command)
    {
        var store = new InMemoryKickCredentialStore();
        store.Save(new KickCredentials("a", "b"));

        var result = KickCliEnvironment.ForCommand(command, store, new KickCredentials("x", "y"));

        Assert.Null(result);
    }

    [Fact]
    public void Apply_Null_RemovesInheritedKickVariables()
    {
        var env = new Dictionary<string, string?>
        {
            [KickCliEnvironment.ClientIdVariable] = "stale",
            [KickCliEnvironment.ClientSecretVariable] = "stale",
            ["PATH"] = "x"
        };

        KickCliEnvironment.Apply(env, null);

        Assert.False(env.ContainsKey(KickCliEnvironment.ClientIdVariable));
        Assert.False(env.ContainsKey(KickCliEnvironment.ClientSecretVariable));
        Assert.Equal("x", env["PATH"]);
    }

    [Fact]
    public void Apply_Credentials_OverwritesInheritedValues()
    {
        var env = new Dictionary<string, string?>
        {
            [KickCliEnvironment.ClientIdVariable] = "stale-id",
            [KickCliEnvironment.ClientSecretVariable] = "stale-secret",
            ["PATH"] = "x"
        };

        KickCliEnvironment.Apply(env, new KickCredentials("new-id", "new-secret"));

        Assert.Equal("new-id", env[KickCliEnvironment.ClientIdVariable]);
        Assert.Equal("new-secret", env[KickCliEnvironment.ClientSecretVariable]);
        Assert.Equal("x", env["PATH"]);
    }

    [Fact]
    public async Task Coordinator_TestKickCredentialsAsync_PassesThroughToBridge()
    {
        string? capturedId = null;
        string? capturedSecret = null;
        var bridge = new StubCoreCliBridge
        {
            OnTestKickCredentials = (id, secret, _) =>
            {
                capturedId = id;
                capturedSecret = secret;
                return Task.FromResult(new CliCommandResponse("ok", null, null, null));
            }
        };
        var coordinator = new StreamMonitorCoordinator(bridge, new FakeToastDispatcher());

        var response = await coordinator.TestKickCredentialsAsync("i", "s");

        Assert.Equal("ok", response.Outcome);
        Assert.Equal("i", capturedId);
        Assert.Equal("s", capturedSecret);
    }
}
