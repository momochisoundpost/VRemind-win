namespace VRemindWin.Core.Models;

public sealed record PlatformInfo(
    string Id,
    string DisplayName,
    string BadgeHex,
    string PopoverPlaceholder,
    string OnboardingPlaceholder
);

public static class PlatformCatalog
{
    public static readonly PlatformInfo YouTube = new(
        Id: "youtube",
        DisplayName: "YouTube",
        BadgeHex: "#FFFF0000",
        PopoverPlaceholder: "Add YouTube @handle...",
        OnboardingPlaceholder: "Enter YouTube @handle (e.g. @bukancaitlyn)"
    );

    public static readonly PlatformInfo Twitch = new(
        Id: "twitch",
        DisplayName: "Twitch",
        BadgeHex: "#FF9146FF",
        PopoverPlaceholder: "Add Twitch username...",
        OnboardingPlaceholder: "Enter Twitch username (e.g. ironmouse)"
    );

    public static readonly PlatformInfo Kick = new(
        Id: "kick",
        DisplayName: "Kick",
        BadgeHex: "#FF53FC18",
        PopoverPlaceholder: "Add Kick username...",
        OnboardingPlaceholder: "Enter Kick username (e.g. xqc)"
    );

    public static readonly PlatformInfo Rumble = new(
        Id: "rumble",
        DisplayName: "Rumble",
        BadgeHex: "#FF4A7031",
        PopoverPlaceholder: "Add Rumble handle (e.g. c/name)...",
        OnboardingPlaceholder: "Enter Rumble channel (e.g. c/name or user/name)"
    );

    public static IReadOnlyList<PlatformInfo> All { get; } = [YouTube, Twitch, Kick, Rumble];

    public static string Normalize(string? platform)
    {
        if (string.IsNullOrWhiteSpace(platform))
        {
            return YouTube.Id;
        }

        return platform.Trim().ToLowerInvariant() switch
        {
            "twitch" => Twitch.Id,
            "kick" => Kick.Id,
            "rumble" => Rumble.Id,
            _ => YouTube.Id
        };
    }

    public static PlatformInfo Get(string? platform) => Normalize(platform) switch
    {
        "twitch" => Twitch,
        "kick" => Kick,
        "rumble" => Rumble,
        _ => YouTube
    };
}
