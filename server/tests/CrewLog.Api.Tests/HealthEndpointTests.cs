using System.Net;
using System.Net.Http.Json;
using Microsoft.AspNetCore.Mvc.Testing;

namespace CrewLog.Api.Tests;

// 集成测试：WebApplicationFactory 在内存中启动完整的 API（中间件、路由、序列化都是真的），
// 不需要真的监听端口。后面的同步协议测试都会沿用这个模式。
//public class HealthEndpointTests(WebApplicationFactory<Program> factory)
//    : IClassFixture<WebApplicationFactory<Program>>
//public class HealthEndpointTests(CrewLogApiFactory factory)
//    : IClassFixture<CrewLogApiFactory>
[Collection(ApiCollection.Name)]
public class HealthEndpointTests(CrewLogApiFactory factory)

{
    [Fact]
    public async Task Health_returns_ok_status()
    {
        var client = factory.CreateClient();

        var response = await client.GetAsync("/health");

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);

        // 反序列化成和 API 相同的 record，确认 JSON 字段名正确
        var body = await response.Content.ReadFromJsonAsync<HealthResponse>();
        Assert.NotNull(body);
        Assert.Equal("ok", body.Status);
        Assert.Equal("CrewLog.Api", body.Service);
    }
}