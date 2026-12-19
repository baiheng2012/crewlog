namespace CrewLog.Api.Tests;

/// 所有 API 测试类共享同一个工厂，也就是同一个 SQL Server 容器。
/// 启动一次容器要十几秒，每个测试类都启动一次太慢
[CollectionDefinition(Name)]
public sealed class ApiCollection : ICollectionFixture<CrewLogApiFactory>
{
    public const string Name = "api";
}