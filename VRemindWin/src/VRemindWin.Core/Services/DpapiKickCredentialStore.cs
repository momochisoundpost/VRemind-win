using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using VRemindWin.Core.Models;

namespace VRemindWin.Core.Services;

public sealed class DpapiKickCredentialStore : IKickCredentialStore
{
    private const uint CryptProtectUiForbidden = 0x1;
    private static readonly byte[] EntropyBytes = Encoding.UTF8.GetBytes("VRemind.KickCredentials.v1");

    public DpapiKickCredentialStore(string? dataDir = null)
    {
        var resolvedDir = ChannelOrderPolicy.ResolveDefaultDataDirectory(dataDir);
        FilePath = Path.Combine(resolvedDir, "kick-credentials.dat");
    }

    public string FilePath { get; }

    public KickCredentials? Load()
    {
        try
        {
            if (!File.Exists(FilePath))
            {
                return null;
            }

            var encrypted = File.ReadAllBytes(FilePath);
            if (encrypted.Length == 0)
            {
                return null;
            }

            var decrypted = Unprotect(encrypted);
            var parsed = JsonSerializer.Deserialize<KickCredentials>(decrypted);
            if (parsed is null ||
                string.IsNullOrWhiteSpace(parsed.ClientId) ||
                string.IsNullOrWhiteSpace(parsed.ClientSecret))
            {
                return null;
            }

            return parsed;
        }
        catch
        {
            return null;
        }
    }

    public void Save(KickCredentials credentials)
    {
        ArgumentNullException.ThrowIfNull(credentials);

        var dir = Path.GetDirectoryName(FilePath);
        if (!string.IsNullOrEmpty(dir))
        {
            Directory.CreateDirectory(dir);
        }

        var plaintext = JsonSerializer.SerializeToUtf8Bytes(credentials);
        var encrypted = Protect(plaintext);

        var tempPath = FilePath + ".tmp";
        File.WriteAllBytes(tempPath, encrypted);
        File.Move(tempPath, FilePath, overwrite: true);
    }

    public void Clear()
    {
        if (File.Exists(FilePath))
        {
            File.Delete(FilePath);
        }
    }

    private static byte[] Protect(byte[] plaintext)
    {
        var dataIn = CreateBlob(plaintext, out var inHandle);
        var entropy = CreateBlob(EntropyBytes, out var entropyHandle);
        var dataOut = new DataBlob();
        try
        {
            if (!CryptProtectData(
                ref dataIn,
                null,
                ref entropy,
                IntPtr.Zero,
                IntPtr.Zero,
                CryptProtectUiForbidden,
                out dataOut))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "CryptProtectData failed.");
            }

            var result = new byte[dataOut.Size];
            if (dataOut.Size > 0)
            {
                Marshal.Copy(dataOut.Data, result, 0, dataOut.Size);
            }
            return result;
        }
        finally
        {
            inHandle.Free();
            entropyHandle.Free();
            if (dataOut.Data != IntPtr.Zero)
            {
                LocalFree(dataOut.Data);
            }
        }
    }

    private static byte[] Unprotect(byte[] encrypted)
    {
        var dataIn = CreateBlob(encrypted, out var inHandle);
        var entropy = CreateBlob(EntropyBytes, out var entropyHandle);
        var dataOut = new DataBlob();
        try
        {
            if (!CryptUnprotectData(
                ref dataIn,
                IntPtr.Zero,
                ref entropy,
                IntPtr.Zero,
                IntPtr.Zero,
                CryptProtectUiForbidden,
                out dataOut))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "CryptUnprotectData failed.");
            }

            var result = new byte[dataOut.Size];
            if (dataOut.Size > 0)
            {
                Marshal.Copy(dataOut.Data, result, 0, dataOut.Size);
            }
            return result;
        }
        finally
        {
            inHandle.Free();
            entropyHandle.Free();
            if (dataOut.Data != IntPtr.Zero)
            {
                LocalFree(dataOut.Data);
            }
        }
    }

    private static DataBlob CreateBlob(byte[] bytes, out GCHandle handle)
    {
        handle = GCHandle.Alloc(bytes, GCHandleType.Pinned);
        return new DataBlob
        {
            Size = bytes.Length,
            Data = handle.AddrOfPinnedObject()
        };
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DataBlob
    {
        public int Size;
        public IntPtr Data;
    }

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptProtectData(
        ref DataBlob pDataIn,
        string? szDataDescr,
        ref DataBlob pOptionalEntropy,
        IntPtr pvReserved,
        IntPtr pPromptStruct,
        uint dwFlags,
        out DataBlob pDataOut);

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptUnprotectData(
        ref DataBlob pDataIn,
        IntPtr ppszDataDescr,
        ref DataBlob pOptionalEntropy,
        IntPtr pvReserved,
        IntPtr pPromptStruct,
        uint dwFlags,
        out DataBlob pDataOut);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr LocalFree(IntPtr hMem);
}
