using VRemindWin.Core.Models;
using VRemindWin.Core.Services;
using VRemindWin.Core.ViewModels;
using Xunit;

namespace VRemindWin.Tests;

public sealed class PlatformCatalogTests
{
    [Theory]
    [InlineData("youtube", "YouTube", "#FFFF0000")]
    [InlineData("twitch", "Twitch", "#FF9146FF")]
    [InlineData("kick", "Kick", "#FF53FC18")]
    [InlineData("rumble", "Rumble", "#FF4A7031")]
    public void Get_ReturnsSpecDisplayNameAndColor(string id, string name, string hex)
    {
        var info = PlatformCatalog.Get(id);
        Assert.Equal(name, info.DisplayName);
        Assert.Equal(hex, info.BadgeHex);
    }

    [Theory]
    [InlineData("KICK", "kick")]
    [InlineData(" Rumble ", "rumble")]
    [InlineData(null, "youtube")]
    [InlineData("", "youtube")]
    [InlineData("myspace", "youtube")]
    public void Normalize_IsCaseInsensitiveAndDefaultsToYouTube(string? input, string expected)
    {
        Assert.Equal(expected, PlatformCatalog.Normalize(input));
    }

    [Fact]
    public void All_IsOrderedYouTubeTwitchKickRumble()
    {
        Assert.Equal(["youtube", "twitch", "kick", "rumble"], PlatformCatalog.All.Select(p => p.Id));
    }

    [Theory]
    [InlineData("kick", "#FF53FC18")]
    [InlineData("rumble", "#FF4A7031")]
    [InlineData("RUMBLE", "#FF4A7031")]
    public void CliChannelItem_PlatformBadgeHex_UsesCatalog(string platform, string hex)
    {
        var item = new CliChannelItem(
            Id: $"{platform.ToLowerInvariant()}:chan",
            Platform: platform,
            PlatformDisplayName: platform,
            Name: "Chan",
            Handle: "chan",
            FormattedHandle: "chan",
            AvatarURL: null,
            StatusKind: "offline",
            StreamTitle: null,
            TimeLabel: "Offline",
            WatchURL: "https://example.com"
        );
        Assert.Equal(hex, item.PlatformBadgeHex);
    }

    [Fact]
    public void PopoverViewModel_SelectingKick_KeepsKickAndUpdatesPlaceholderAndColor()
    {
        var coordinator = new StreamMonitorCoordinator(new StubCoreCliBridge(), new FakeToastDispatcher());
        var vm = new PopoverViewModel(coordinator);
        var changed = new List<string?>();
        vm.PropertyChanged += (_, e) => changed.Add(e.PropertyName);

        vm.SelectedPlatform = "kick";

        Assert.Equal("kick", vm.SelectedPlatform);
        Assert.Equal("Kick", vm.SelectedPlatformDisplayName);
        Assert.Equal("#FF53FC18", vm.SelectedPlatformColorHex);
        Assert.Equal("Add Kick username...", vm.InputPlaceholder);
        Assert.Contains(nameof(PopoverViewModel.SelectedPlatform), changed);
        Assert.Contains(nameof(PopoverViewModel.InputPlaceholder), changed);
        Assert.Contains(nameof(PopoverViewModel.SelectedPlatformDisplayName), changed);
        Assert.Contains(nameof(PopoverViewModel.SelectedPlatformColorHex), changed);
    }

    [Fact]
    public async Task PopoverViewModel_AddChannel_PassesRumbleToCoordinator()
    {
        string? capturedPlatform = null;
        var bridge = new StubCoreCliBridge
        {
            OnAddChannel = (platform, _, _, _) =>
            {
                capturedPlatform = platform;
                return Task.FromResult(TestResponses.MakeOkResponse());
            }
        };
        var coordinator = new StreamMonitorCoordinator(bridge, new FakeToastDispatcher());
        var vm = new PopoverViewModel(coordinator)
        {
            SelectedPlatform = "rumble",
            NewHandleInput = "c/somerumble"
        };

        await vm.AddChannelCommandAsync();

        Assert.Equal("rumble", capturedPlatform);
    }

    [Fact]
    public void OnboardingViewModel_SelectingRumble_KeepsRumbleAndUpdatesPlaceholder()
    {
        var coordinator = new StreamMonitorCoordinator(new StubCoreCliBridge(), new FakeToastDispatcher());
        var vm = new OnboardingViewModel(coordinator);

        vm.SelectedPlatform = "rumble";

        Assert.Equal("rumble", vm.SelectedPlatform);
        Assert.Equal("Enter Rumble channel (e.g. c/name or user/name)", vm.InputPlaceholder);
    }
}
