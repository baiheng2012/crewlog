using CrewLog.Api.Auth;
using CrewLog.Api.Reports;
using CrewLog.Infrastructure;

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddProblemDetails();
// 统一的时钟来源：测试里可以替换成固定时间
builder.Services.AddSingleton(TimeProvider.System);
builder.Services.AddCrewLogInfrastructure(sp =>
    sp.GetRequiredService<IConfiguration>().GetConnectionString("CrewLog")
    ?? throw new InvalidOperationException("Connection string 'CrewLog' is not configured."));

var app = builder.Build();

app.UseExceptionHandler();
app.UseStatusCodePages();

if (app.Configuration.GetValue<bool>("Database:MigrateOnStartup"))
{
    await app.Services.MigrateCrewLogDatabaseAsync();

    // 开发环境登记一台演示设备，手机端用同一个 Key 连接
    var demoKey = app.Configuration["Demo:DeviceKey"];
    if (!string.IsNullOrEmpty(demoKey))
    {
        await app.Services.EnsureDeviceAsync("demo-tablet-01", "Demo tablet", demoKey);
    }
}

app.MapGet("/health", () =>
        Results.Ok(new HealthResponse("ok", "CrewLog.Api", DateTimeOffset.UtcNow)))
    .WithName("Health");

// 所有同步 API 都在 /api/v1 下，并且都要求设备认证
app.MapGroup("/api/v1")
    .AddEndpointFilter<DeviceKeyFilter>()
    .MapReportEndpoints();

app.Run();

public record HealthResponse(string Status, string Service, DateTimeOffset ServerTimeUtc);

public partial class Program { }