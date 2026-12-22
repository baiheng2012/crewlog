using CrewLog.Api.Auth;
using CrewLog.Api.Components;
using CrewLog.Api.Office;
using CrewLog.Api.Photos;
using CrewLog.Api.Reference;
using CrewLog.Api.Reports;
using CrewLog.Infrastructure;

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddProblemDetails();
builder.Services.AddSingleton(TimeProvider.System);
builder.Services.AddCrewLogInfrastructure(sp =>
    sp.GetRequiredService<IConfiguration>().GetConnectionString("CrewLog")
    ?? throw new InvalidOperationException("Connection string 'CrewLog' is not configured."));

// 照片目录：优先读配置，否则放在项目下的 App_Data/photos（已加入 .gitignore）
builder.Services.AddLocalPhotoStorage(sp =>
    sp.GetRequiredService<IConfiguration>()["Photos:RootPath"]
    ?? Path.Combine(sp.GetRequiredService<IHostEnvironment>().ContentRootPath, "App_Data", "photos"));

// 办公室 Web 端：Blazor 静态服务端渲染。每个请求在服务器上渲染成 HTML，没有常驻连接
builder.Services.AddRazorComponents();
builder.Services.AddScoped<OfficeService>();

var app = builder.Build();

app.UseExceptionHandler();
app.UseStatusCodePages();
app.UseStaticFiles();   // wwwroot/app.css
app.UseAntiforgery();   // 办公室页面的 POST 表单需要防伪令牌（JSON API 不受影响）

if (app.Configuration.GetValue<bool>("Database:MigrateOnStartup"))
{
    await app.Services.MigrateCrewLogDatabaseAsync();

    var demoKey = app.Configuration["Demo:DeviceKey"];
    if (!string.IsNullOrEmpty(demoKey))
    {
        await app.Services.EnsureDeviceAsync("demo-tablet-01", "Demo tablet", demoKey);
    }
}

app.MapGet("/health", () =>
        Results.Ok(new HealthResponse("ok", "CrewLog.Api", DateTimeOffset.UtcNow)))
    .WithName("Health");

// 根路径直接进办公室日报列表
app.MapGet("/", () => Results.Redirect("/office/reports"));

// 手机端同步 API：都在 /api/v1 下，并且都要求设备认证
app.MapGroup("/api/v1")
    .AddEndpointFilter<DeviceKeyFilter>()
    .MapReportEndpoints()
    .MapPhotoEndpoints()
    .MapReferenceEndpoints();

// 办公室 Web 端
app.MapOfficeEndpoints();
app.MapRazorComponents<App>();

app.Run();

public record HealthResponse(string Status, string Service, DateTimeOffset ServerTimeUtc);

public partial class Program { }