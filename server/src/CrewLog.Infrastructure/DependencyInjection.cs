using CrewLog.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using CrewLog.Infrastructure.Photos;



namespace CrewLog.Infrastructure;

public static class DependencyInjection
{
    /// 注册数据库。用工厂注册：Blazor 页面里布局和页面会并发查询，每个查询需要自己的 DbContext。
    /// AddDbContextFactory 同时也注册了“每个请求一个”的 CrewLogDbContext，API 端点照常直接注入使用。
    /// connectionString 是一个函数，第一次真正创建 DbContext 时才调用
    public static IServiceCollection AddCrewLogInfrastructure(
        this IServiceCollection services, Func<IServiceProvider, string> connectionString)
    {
        services.AddDbContextFactory<CrewLogDbContext>((sp, options) =>
            options.UseSqlServer(connectionString(sp)));
        return services;
    }
    
    /// 注册本地磁盘照片存储。路径同样延迟到第一次使用时才读取，测试可以换成临时目录
    public static IServiceCollection AddLocalPhotoStorage(
        this IServiceCollection services, Func<IServiceProvider, string> rootPath)
    {
        services.AddSingleton<IPhotoStorage>(sp => new LocalPhotoStorage(rootPath(sp)));
        return services;
    }


    /// 执行所有未应用的迁移
    public static async Task MigrateCrewLogDatabaseAsync(
        this IServiceProvider services, CancellationToken cancellationToken = default)
    {
        await using var scope = services.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<CrewLogDbContext>();
        await db.Database.MigrateAsync(cancellationToken);
    }

    /// 确保某台设备已登记（开发环境的演示设备用）；已存在就什么都不做
    public static async Task EnsureDeviceAsync(
        this IServiceProvider services, string deviceId, string name, string apiKey,
        CancellationToken cancellationToken = default)
    {
        await using var scope = services.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<CrewLogDbContext>();
        if (await db.Devices.AnyAsync(d => d.Id == deviceId, cancellationToken))
        {
            return;
        }

        db.Devices.Add(new Device
        {
            Id = deviceId,
            Name = name,
            ApiKeyHash = DeviceKeys.Hash(apiKey),
            CreatedAt = DateTimeOffset.UtcNow,
        });
        await db.SaveChangesAsync(cancellationToken);
    }
}