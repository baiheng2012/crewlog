using CrewLog.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace CrewLog.Infrastructure;

public static class DependencyInjection
{
    /// 注册数据库。connectionString 是一个函数，第一次真正创建 DbContext 时才调用：
    /// 不碰数据库的测试（比如健康检查）就不需要配置连接字符串
    public static IServiceCollection AddCrewLogInfrastructure(
        this IServiceCollection services, Func<IServiceProvider, string> connectionString)
    {
        services.AddDbContext<CrewLogDbContext>((sp, options) =>
            options.UseSqlServer(connectionString(sp)));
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
}