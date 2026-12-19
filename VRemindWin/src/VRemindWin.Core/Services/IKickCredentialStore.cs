using VRemindWin.Core.Models;

namespace VRemindWin.Core.Services;

public interface IKickCredentialStore
{
    KickCredentials? Load();
    void Save(KickCredentials credentials);
    void Clear();
}

public sealed class InMemoryKickCredentialStore : IKickCredentialStore
{
    private KickCredentials? _credentials;

    public KickCredentials? Load() => _credentials;

    public void Save(KickCredentials credentials)
    {
        ArgumentNullException.ThrowIfNull(credentials);
        _credentials = credentials;
    }

    public void Clear() => _credentials = null;
}
