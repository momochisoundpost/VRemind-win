using VRemindWin.Core.Models;

namespace VRemindWin.Core.Services;

public static class KickCliEnvironment
{
    public const string ClientIdVariable = "VREMIND_KICK_CLIENT_ID";
    public const string ClientSecretVariable = "VREMIND_KICK_CLIENT_SECRET";

    public static KickCredentials? ForCommand(
        string command,
        IKickCredentialStore? store,
        KickCredentials? explicitCredentials)
    {
        if (string.Equals(command, "refresh", StringComparison.OrdinalIgnoreCase))
        {
            return store?.Load();
        }

        if (string.Equals(command, "test-kick-credentials", StringComparison.OrdinalIgnoreCase))
        {
            return explicitCredentials;
        }

        return null;
    }

    public static void Apply(IDictionary<string, string?> environment, KickCredentials? credentials)
    {
        ArgumentNullException.ThrowIfNull(environment);

        if (credentials is null)
        {
            environment.Remove(ClientIdVariable);
            environment.Remove(ClientSecretVariable);
        }
        else
        {
            environment[ClientIdVariable] = credentials.ClientId;
            environment[ClientSecretVariable] = credentials.ClientSecret;
        }
    }
}
