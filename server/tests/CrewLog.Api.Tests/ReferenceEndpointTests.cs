using System.Net.Http.Json;
using System.Text.Json;

namespace CrewLog.Api.Tests;

[Collection(ApiCollection.Name)]
public class ReferenceEndpointTests(CrewLogApiFactory factory)
{
    [Fact]
    public async Task Returns_seeded_crews_and_material_units()
    {
        var client = factory.CreateDeviceClient();

        var data = await client.GetFromJsonAsync<JsonElement>("/api/v1/reference");

        var crewIds = data.GetProperty("crews").EnumerateArray()
            .Select(c => c.GetProperty("id").GetString())
            .ToList();
        Assert.Equal(new[] { "CREW-07", "CREW-12", "CREW-21" }, crewIds);
        Assert.Contains("ton", data.GetProperty("materialUnits").EnumerateArray().Select(u => u.GetString()));
    }
}