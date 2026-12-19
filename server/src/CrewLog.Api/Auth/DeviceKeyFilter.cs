using CrewLog.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace CrewLog.Api.Auth;

/// 设备认证：请求头 X-Device-Key 的哈希必须对应一台已登记的设备。
/// 这是演示用的简化方案，生产环境应换成 Entra ID 等正式的身份体系
public sealed class DeviceKeyFilter : IEndpointFilter
{
    public const string HeaderName = "X-Device-Key";
    private const string DeviceIdItem = "CrewLog.DeviceId";

    public async ValueTask<object?> InvokeAsync(
        EndpointFilterInvocationContext context, EndpointFilterDelegate next)
    {
        var http = context.HttpContext;
        var key = http.Request.Headers[HeaderName].ToString();
        if (string.IsNullOrEmpty(key))
        {
            return Results.Problem(statusCode: StatusCodes.Status401Unauthorized, title: "Missing device key.");
        }

        // 从请求作用域取 DbContext：过滤器实例可能被复用，不在构造函数里注入
        var db = http.RequestServices.GetRequiredService<CrewLogDbContext>();
        var hash = DeviceKeys.Hash(key);
        var deviceId = await db.Devices.AsNoTracking()
            .Where(d => d.ApiKeyHash == hash)
            .Select(d => d.Id)
            .SingleOrDefaultAsync(http.RequestAborted);

        if (deviceId is null)
        {
            return Results.Problem(statusCode: StatusCodes.Status401Unauthorized, title: "Invalid device key.");
        }

        // 把设备 ID 交给后面的处理函数（记录“谁改的”）
        http.Items[DeviceIdItem] = deviceId;
        return await next(context);
    }

    public static string GetDeviceId(HttpContext http) =>
        http.Items[DeviceIdItem] as string
        ?? throw new InvalidOperationException("DeviceKeyFilter did not run for this endpoint.");
}