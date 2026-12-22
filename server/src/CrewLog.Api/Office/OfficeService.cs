using System.Text.Json;
using CrewLog.Api.Reports;
using CrewLog.Domain.Reports;
using CrewLog.Domain.Sync;
using CrewLog.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace CrewLog.Api.Office;

/// 办公室 Web 端的查询和操作。页面组件只负责显示，逻辑都在这里，便于集成测试。
/// 每个方法创建并释放自己的 DbContext：Blazor 里布局和页面会并发调用这个服务，
/// 共用一个 DbContext 会触发 “A second operation was started on this context” 错误
public sealed class OfficeService(IDbContextFactory<CrewLogDbContext> dbFactory, TimeProvider clock)
{
    /// 演示环境没有登录，所有办公室操作都记在这个名字下；生产环境换成 Entra ID 的用户名
    public const string OfficeUser = "office";

    private const int MaxRows = 200;

    private const string ChangedMeanwhile =
        "The report changed while you were working on it. Review the latest version and try again.";

    // ---------------- 日报 ----------------

    public async Task<ReportListView> GetReportsAsync(
        DateOnly? from, DateOnly? to, string? crewId, CancellationToken ct = default)
    {
        await using var db = await dbFactory.CreateDbContextAsync(ct);

        var query = db.DailyReports.AsNoTracking();
        if (from is { } f) query = query.Where(r => r.ReportDate >= f);
        if (to is { } t) query = query.Where(r => r.ReportDate <= t);
        if (!string.IsNullOrEmpty(crewId)) query = query.Where(r => r.CrewId == crewId);

        // 明细行是 Owned 类型，会随日报一起加载；数据量有上限，汇总在内存里算
        var reports = await query
            .OrderByDescending(r => r.ReportDate)
            .ThenBy(r => r.CrewId)
            .Take(MaxRows)
            .ToListAsync(ct);

        var crews = await db.Crews.AsNoTracking().OrderBy(c => c.Id).ToListAsync(ct);
        var crewNames = crews.ToDictionary(c => c.Id, c => c.Name);
        var conflicted = (await db.SyncConflicts.AsNoTracking()
                .Where(c => c.Status == ConflictStatus.Open)
                .Select(c => c.ReportId)
                .ToListAsync(ct))
            .ToHashSet();

        var rows = reports.Select(r => new ReportRow(
                r.Id,
                r.ReportDate,
                r.CrewId,
                crewNames.GetValueOrDefault(r.CrewId, ""),
                r.Equipment.Sum(e => e.Hours),
                r.Materials.Count,
                r.PhotoIds.Count,
                r.Version,
                r.UpdatedByDevice,
                r.UpdatedAt,
                conflicted.Contains(r.Id)))
            .ToList();

        var totals = reports
            .SelectMany(r => r.Equipment.Select(e => (ReportId: r.Id, e.EquipmentCode, e.Hours)))
            .GroupBy(x => x.EquipmentCode)
            .Select(g => new EquipmentTotal(g.Key, g.Sum(x => x.Hours), g.Select(x => x.ReportId).Distinct().Count()))
            .OrderByDescending(t => t.Hours)
            .ToList();

        return new ReportListView(rows, totals, crews);
    }

    public async Task<ReportDetailView?> GetReportAsync(Guid id, CancellationToken ct = default)
    {
        await using var db = await dbFactory.CreateDbContextAsync(ct);

        var report = await db.DailyReports.AsNoTracking().SingleOrDefaultAsync(r => r.Id == id, ct);
        if (report is null) return null;

        var crewName = await db.Crews
            .Where(c => c.Id == report.CrewId)
            .Select(c => c.Name)
            .SingleOrDefaultAsync(ct) ?? "";

        // 日报引用的照片里，哪些已经上传到服务器
        var photoIds = report.PhotoIds;
        var uploaded = (await db.Photos.AsNoTracking()
                .Where(p => photoIds.Contains(p.Id))
                .Select(p => p.Id)
                .ToListAsync(ct))
            .ToHashSet();

        var openConflictId = await db.SyncConflicts
            .Where(c => c.ReportId == id && c.Status == ConflictStatus.Open)
            .OrderByDescending(c => c.CreatedAt)
            .Select(c => (Guid?)c.Id)
            .FirstOrDefaultAsync(ct);

        return new ReportDetailView(
            report,
            crewName,
            [.. photoIds.Select(p => new PhotoView(p, uploaded.Contains(p)))],
            openConflictId);
    }

    /// 办公室修改备注。expectedVersion 来自页面上的隐藏字段：
    /// 如果页面打开之后日报被别人改过（比如现场同步上来了），拒绝保存，而不是悄悄覆盖
    public async Task<OfficeResult> UpdateNotesAsync(
        Guid id, int expectedVersion, string notes, CancellationToken ct = default)
    {
        await using var db = await dbFactory.CreateDbContextAsync(ct);

        var report = await db.DailyReports.SingleOrDefaultAsync(r => r.Id == id, ct);
        if (report is null) return new(false, "Report not found.");
        if (report.Version != expectedVersion) return new(false, ChangedMeanwhile);

        var content = new ReportContent(
            report.CrewId, report.ReportDate, notes.Trim(),
            report.Equipment, report.Materials, report.PhotoIds);
        var errors = ReportValidator.Validate(content);
        if (errors.Count > 0) return new(false, string.Join(" ", errors));

        report.Apply(content, OfficeUser, clock.GetUtcNow());
        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateConcurrencyException)
        {
            // 读取之后、保存之前被别人改了：并发令牌拦住了这次写入
            return new(false, ChangedMeanwhile);
        }
        return new(true, $"Notes saved. The report is now at version {report.Version}.");
    }

    // ---------------- 冲突 ----------------

    public async Task<int> CountOpenConflictsAsync(CancellationToken ct = default)
    {
        await using var db = await dbFactory.CreateDbContextAsync(ct);
        return await db.SyncConflicts.CountAsync(c => c.Status == ConflictStatus.Open, ct);
    }

    public async Task<IReadOnlyList<ConflictListItem>> GetOpenConflictsAsync(CancellationToken ct = default)
    {
        await using var db = await dbFactory.CreateDbContextAsync(ct);
        return await (from c in db.SyncConflicts.AsNoTracking()
                      where c.Status == ConflictStatus.Open
                      join r in db.DailyReports.AsNoTracking() on c.ReportId equals r.Id
                      orderby c.CreatedAt descending
                      select new ConflictListItem(
                          c.Id, r.Id, r.CrewId, r.ReportDate, c.DeviceId, c.BaseVersion, c.ServerVersion, c.CreatedAt))
            .ToListAsync(ct);
    }

    public async Task<ConflictDetailView?> GetConflictAsync(Guid id, CancellationToken ct = default)
    {
        await using var db = await dbFactory.CreateDbContextAsync(ct);

        var conflict = await db.SyncConflicts.AsNoTracking().SingleOrDefaultAsync(c => c.Id == id, ct);
        if (conflict is null) return null;

        var current = await db.DailyReports.AsNoTracking().SingleAsync(r => r.Id == conflict.ReportId, ct);
        return new ConflictDetailView(conflict, current, ParseIncoming(conflict));
    }

    /// 保留服务器版本：日报不变，只关闭冲突记录
    public async Task<OfficeResult> KeepServerAsync(Guid id, CancellationToken ct = default)
    {
        await using var db = await dbFactory.CreateDbContextAsync(ct);

        var conflict = await db.SyncConflicts.SingleOrDefaultAsync(c => c.Id == id, ct);
        if (conflict is null) return new(false, "Conflict not found.");
        if (conflict.Status != ConflictStatus.Open) return new(false, "This conflict has already been resolved.");

        conflict.MarkKeptServer(OfficeUser, clock.GetUtcNow());
        await db.SaveChangesAsync(ct);
        return new(true, "Kept the server version. The report was not changed.");
    }

    /// 采用现场版本：把现场提交的内容作为一个新版本应用到日报上，并关闭冲突
    public async Task<OfficeResult> TakeIncomingAsync(Guid id, CancellationToken ct = default)
    {
        await using var db = await dbFactory.CreateDbContextAsync(ct);

        var conflict = await db.SyncConflicts.SingleOrDefaultAsync(c => c.Id == id, ct);
        if (conflict is null) return new(false, "Conflict not found.");
        if (conflict.Status != ConflictStatus.Open) return new(false, "This conflict has already been resolved.");

        var report = await db.DailyReports.SingleAsync(r => r.Id == conflict.ReportId, ct);
        var incoming = ParseIncoming(conflict);

        // 现场版本当时被判定为冲突，还没经过完整检查：这里补上同样的业务规则
        var errors = ReportValidator.Validate(incoming);
        if (errors.Count > 0) return new(false, string.Join(" ", errors));
        var crewDayTaken = await db.DailyReports.AnyAsync(
            r => r.CrewId == incoming.CrewId && r.ReportDate == incoming.ReportDate && r.Id != report.Id, ct);
        if (crewDayTaken) return new(false, "Another report already exists for that crew and day.");

        var now = clock.GetUtcNow();
        report.Apply(incoming, conflict.DeviceId, now); // 内容来自现场设备，所以记在设备名下
        conflict.MarkTookIncoming(OfficeUser, now);

        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateConcurrencyException)
        {
            return new(false, ChangedMeanwhile);
        }
        return new(true, $"Applied the field version as version {report.Version}.");
    }

    /// 冲突记录里保存的是当时的原始请求 JSON，按同样的规则转换成领域内容
    private static ReportContent ParseIncoming(SyncConflict conflict) =>
        (JsonSerializer.Deserialize<ReportRequest>(conflict.IncomingJson, JsonSerializerOptions.Web)
         ?? throw new InvalidOperationException($"Conflict {conflict.Id} has no incoming content."))
        .ToContent();
}