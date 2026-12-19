using CrewLog.Infrastructure;

// CrewLog.Api 入口。下一步在这里加 /api/v1 的同步端点

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddProblemDetails();

// 数据库：连接字符串延迟到第一次使用时才读取
builder.Services.AddCrewLogInfrastructure(sp =>
    sp.GetRequiredService<IConfiguration>().GetConnectionString("CrewLog")
    ?? throw new InvalidOperationException("Connection string 'CrewLog' is not configured."));

var app = builder.Build();

app.UseExceptionHandler();
app.UseStatusCodePages();

// 开发环境启动时自动迁移，方便本地开发；
// 生产环境应在部署流水线里单独执行迁移，不能让多个实例同时抢着迁移
if (app.Configuration.GetValue<bool>("Database:MigrateOnStartup"))
{
    await app.Services.MigrateCrewLogDatabaseAsync();
}

app.MapGet("/health", () =>
        Results.Ok(new HealthResponse("ok", "CrewLog.Api", DateTimeOffset.UtcNow)))
    .WithName("Health");

app.Run();

public record HealthResponse(string Status, string Service, DateTimeOffset ServerTimeUtc);

public partial class Program { }