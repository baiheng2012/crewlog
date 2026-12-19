using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;

namespace CrewLog.Api.Tests;

/// 测试用的应用工厂。下一步会在这里接入 Testcontainers 的 SQL Server
public sealed class CrewLogApiFactory : WebApplicationFactory<Program>
{
    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        // Testing 环境：不读 Development 配置，不在启动时迁移数据库
        builder.UseEnvironment("Testing");
    }
}