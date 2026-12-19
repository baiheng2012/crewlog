using CrewLog.Infrastructure.Persistence;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Testcontainers.MsSql;

namespace CrewLog.Api.Tests;

/// 集成测试的应用工厂：启动真实的 SQL Server 容器 → 迁移 → 登记测试设备
public sealed class CrewLogApiFactory : WebApplicationFactory<Program>, IAsyncLifetime
{
    public const string DeviceId = "test-device";
    public const string DeviceKey = "test-device-key";

    // 和 docker-compose.yml 用同一个镜像，本地已有就不用重新下载
    private readonly MsSqlContainer _sql =
        new MsSqlBuilder("mcr.microsoft.com/mssql/server:2022-latest").Build();

    private string _connectionString = "";
    // 每次测试运行一个独立的照片临时目录
    private readonly string _photoRoot =
        Path.Combine(Path.GetTempPath(), $"crewlog-photos-{Guid.NewGuid():N}");

    public string PhotoRoot => _photoRoot;



    public async Task InitializeAsync()
    {
        await _sql.StartAsync();

        // 容器默认连接 master 库，换成独立的测试库
        _connectionString = new SqlConnectionStringBuilder(_sql.GetConnectionString())
        {
            InitialCatalog = "CrewLogTests",
        }.ConnectionString;

    
        await using var db = CreateDbContext();
        await db.Database.MigrateAsync(); // 用真实的迁移建库，顺便验证迁移本身
        db.Devices.Add(new Device
        {
            Id = DeviceId,
            Name = "Test device",
            ApiKeyHash = DeviceKeys.Hash(DeviceKey),
            CreatedAt = DateTimeOffset.UtcNow,
        });
        await db.SaveChangesAsync();
    }

    public new async Task DisposeAsync()
    {
        await base.DisposeAsync();
        await _sql.DisposeAsync();
        if (Directory.Exists(_photoRoot))
        {
            Directory.Delete(_photoRoot, recursive: true);
        }
    }



    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.UseEnvironment("Testing");
        builder.ConfigureAppConfiguration(config =>
            config.AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["ConnectionStrings:CrewLog"] = _connectionString,
                ["Photos:RootPath"] = _photoRoot,                
            }));
    }

    /// 带有效设备凭证的客户端
    public HttpClient CreateDeviceClient()
    {
        var client = CreateClient();
        client.DefaultRequestHeaders.Add("X-Device-Key", DeviceKey);
        return client;
    }

    /// 测试里直接查库、断言数据库状态用
    public CrewLogDbContext CreateDbContext() =>
        new(new DbContextOptionsBuilder<CrewLogDbContext>().UseSqlServer(_connectionString).Options);
}