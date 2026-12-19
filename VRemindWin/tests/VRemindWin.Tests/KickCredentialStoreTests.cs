using System.Text;
using VRemindWin.Core.Models;
using VRemindWin.Core.Services;
using Xunit;

namespace VRemindWin.Tests;

public sealed class KickCredentialStoreTests
{
    private static string CreateTempDir()
    {
        var dir = Path.Combine(Path.GetTempPath(), $"vremind-kick-test-{Guid.NewGuid():N}");
        Directory.CreateDirectory(dir);
        return dir;
    }

    private static void DeleteTempDir(string dir)
    {
        try
        {
            if (Directory.Exists(dir))
            {
                Directory.Delete(dir, recursive: true);
            }
        }
        catch
        {
            // Ignore temp cleanup errors.
        }
    }

    [Fact]
    public void SaveThenLoad_RoundTrips()
    {
        var dir = CreateTempDir();
        try
        {
            var store = new DpapiKickCredentialStore(dir);
            store.Save(new KickCredentials("id-1", "secret-xyz"));
            var loaded = new DpapiKickCredentialStore(dir).Load();
            Assert.Equal(new KickCredentials("id-1", "secret-xyz"), loaded);
        }
        finally
        {
            DeleteTempDir(dir);
        }
    }

    [Fact]
    public void SavedFile_DoesNotContainPlaintext()
    {
        var dir = CreateTempDir();
        try
        {
            var store = new DpapiKickCredentialStore(dir);
            store.Save(new KickCredentials("id-1", "secret-xyz"));
            var bytes = File.ReadAllBytes(store.FilePath);
            var text = Encoding.UTF8.GetString(bytes);
            Assert.DoesNotContain("secret-xyz", text);
            Assert.DoesNotContain("id-1", text);
        }
        finally
        {
            DeleteTempDir(dir);
        }
    }

    [Fact]
    public void Load_ReturnsNull_WhenFileMissing()
    {
        var dir = CreateTempDir();
        try
        {
            var store = new DpapiKickCredentialStore(dir);
            Assert.Null(store.Load());
        }
        finally
        {
            DeleteTempDir(dir);
        }
    }

    [Fact]
    public void Load_ReturnsNull_WhenFileIsCorrupt()
    {
        var dir = CreateTempDir();
        try
        {
            var store = new DpapiKickCredentialStore(dir);
            File.WriteAllBytes(store.FilePath, [1, 2, 3, 4]);
            Assert.Null(store.Load());
        }
        finally
        {
            DeleteTempDir(dir);
        }
    }

    [Fact]
    public void Load_ReturnsNull_WhenSavedValuesAreBlank()
    {
        var dir = CreateTempDir();
        try
        {
            var store = new DpapiKickCredentialStore(dir);
            store.Save(new KickCredentials("  ", "x"));
            Assert.Null(store.Load());
        }
        finally
        {
            DeleteTempDir(dir);
        }
    }

    [Fact]
    public void Clear_DeletesFile_AndIsIdempotent()
    {
        var dir = CreateTempDir();
        try
        {
            var store = new DpapiKickCredentialStore(dir);
            store.Save(new KickCredentials("id-1", "secret-xyz"));
            Assert.True(File.Exists(store.FilePath));
            store.Clear();
            Assert.False(File.Exists(store.FilePath));
            store.Clear();
            Assert.False(File.Exists(store.FilePath));
        }
        finally
        {
            DeleteTempDir(dir);
        }
    }

    [Fact]
    public void FilePath_IsKickCredentialsDatInDataDir()
    {
        var dir = CreateTempDir();
        try
        {
            var store = new DpapiKickCredentialStore(dir);
            Assert.Equal(Path.Combine(dir, "kick-credentials.dat"), store.FilePath);
        }
        finally
        {
            DeleteTempDir(dir);
        }
    }

    [Fact]
    public void InMemoryStore_RoundTripsAndClears()
    {
        var store = new InMemoryKickCredentialStore();
        Assert.Null(store.Load());
        store.Save(new KickCredentials("id-1", "secret-1"));
        Assert.Equal(new KickCredentials("id-1", "secret-1"), store.Load());
        store.Clear();
        Assert.Null(store.Load());
    }
}
