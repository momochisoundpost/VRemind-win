using System.Text.Json.Serialization;

namespace VRemindWin.Core.Models;

public sealed record KickCredentials(
    [property: JsonPropertyName("clientId")] string ClientId,
    [property: JsonPropertyName("clientSecret")] string ClientSecret
);
