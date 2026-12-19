using CrewLog.Domain.Reports;

namespace CrewLog.Domain.Sync;

/// 对一次提交的判定结果。私有构造函数 + 嵌套类型 = 封闭的类型集合，
/// 外部无法再派生出第四种结果
public abstract record SyncDecision
{
    private SyncDecision() { }

    /// 服务器上没有这份日报：新建
    public sealed record Insert : SyncDecision;

    /// 客户端基于最新版本修改：接受
    public sealed record Update : SyncDecision;

    /// 客户端基于旧版本修改：冲突，交给人处理
    public sealed record Conflict(int ServerVersion) : SyncDecision;
}

public static class ReportSyncPolicy
{
    /// 纯函数：只看“服务器现有日报”和“客户端基于的版本”
    public static SyncDecision Decide(DailyReport? existing, int? baseVersion) => existing switch
    {
        // 服务器上没有：新建。即使客户端带了版本号（例如服务器数据被重置过），
        // 也按新建处理，不能丢掉现场采集的数据
        null => new SyncDecision.Insert(),
        { } r when baseVersion == r.Version => new SyncDecision.Update(),
        // 包括 baseVersion 为 null 但服务器已有这份日报的情况
        { } r => new SyncDecision.Conflict(r.Version),
    };
}