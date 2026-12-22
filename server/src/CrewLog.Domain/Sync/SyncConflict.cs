namespace CrewLog.Domain.Sync;

public enum ConflictStatus
{
    Open,         // 等待办公室处理
    KeptServer,   // 保留服务器版本
    TookIncoming, // 采用现场提交的版本
}

/// 一次版本冲突的记录：保存现场提交的完整内容，供办公室对比后裁决
public sealed class SyncConflict
{
    private SyncConflict() { }

    public Guid Id { get; private set; }
    public Guid ReportId { get; private set; }
    public Guid OpId { get; private set; }
    public int? BaseVersion { get; private set; }
    public int ServerVersion { get; private set; }

    /// 现场提交的原始内容（JSON），处理冲突时左右对比用
    public string IncomingJson { get; private set; } = "";
    public string DeviceId { get; private set; } = "";
    public ConflictStatus Status { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }
    public string? ResolvedBy { get; private set; }
    public DateTimeOffset? ResolvedAt { get; private set; }

    public static SyncConflict Open(
        Guid reportId, Guid opId, int? baseVersion, int serverVersion,
        string incomingJson, string deviceId, DateTimeOffset now) => new()
    {
        // Version 7 GUID 按时间递增，作为聚集索引主键时不会造成页分裂
        Id = Guid.CreateVersion7(now),
        ReportId = reportId,
        OpId = opId,
        BaseVersion = baseVersion,
        ServerVersion = serverVersion,
        IncomingJson = incomingJson,
        DeviceId = deviceId,
        Status = ConflictStatus.Open,
        CreatedAt = now,
    };

    /// 办公室决定保留服务器版本：日报不变，只关闭冲突
    public void MarkKeptServer(string resolvedBy, DateTimeOffset now) =>
        Close(ConflictStatus.KeptServer, resolvedBy, now);

    /// 办公室决定采用现场版本：调用方负责把内容应用到日报上
    public void MarkTookIncoming(string resolvedBy, DateTimeOffset now) =>
        Close(ConflictStatus.TookIncoming, resolvedBy, now);

    private void Close(ConflictStatus status, string resolvedBy, DateTimeOffset now)
    {
        if (Status != ConflictStatus.Open)
        {
            throw new InvalidOperationException($"Conflict {Id} has already been resolved.");
        }
        Status = status;
        ResolvedBy = resolvedBy;
        ResolvedAt = now;
    }



}