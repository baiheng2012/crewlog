// CrewLog.Api 入口。
// 目前只有健康检查端点；后面在这里注册同步 API（/api/v1/...）和 Blazor 办公室页面。

var builder = WebApplication.CreateBuilder(args);

// 统一错误格式：未处理异常和 4xx/5xx 状态码都返回 RFC 9457 Problem Details（JSON）。
// 手机端只需要解析这一种错误结构。
builder.Services.AddProblemDetails();

var app = builder.Build();

// 把异常转换成 Problem Details，而不是返回 HTML 错误页
app.UseExceptionHandler();
// 给没有响应体的错误状态码（如 404）也补上 Problem Details
app.UseStatusCodePages();

// 健康检查：CI 冒烟测试、Docker 健康检查、手机端设置页的“测试连接”都会调用它
app.MapGet("/health", () =>
        Results.Ok(new HealthResponse("ok", "CrewLog.Api", DateTimeOffset.UtcNow)))
    .WithName("Health");

app.Run();

// 健康检查的响应结构。用 record 让字段名固定，序列化后是 status / service / serverTimeUtc
public record HealthResponse(string Status, string Service, DateTimeOffset ServerTimeUtc);

// 让测试项目能通过 WebApplicationFactory<Program> 引用到这个入口类
public partial class Program { }