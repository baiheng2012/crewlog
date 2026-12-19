using System.Text.Json;
using CrewLog.Api.Auth;
using CrewLog.Domain.Reports;
using CrewLog.Domain.Sync;
using CrewLog.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace CrewLog.Api.Reports;

public static class ReportEndpoints
{
    // 并发竞争时最多处理 3 次。正常情况第 2 次就会通过重放或冲突判定得出结果
    private const int MaxAttempts = 3;

    public static RouteGroupBuilder MapReportEndpoints(this RouteGroupBuilder group)
    {
        group.MapPut("/reports/{id:guid}", PutReport);
        group.MapGet("/reports/{id:guid}", GetReport);
        return group;
    }

    private static async Task<IResult> GetReport(Guid id, CrewLogDbContext db, CancellationToken ct)
    {
        var report = await db.DailyReports.AsNoTracking().SingleOrDefaultAsync(r => r.Id == id, ct);
        return report is null ? Results.NotFound() : Results.Ok(ReportDto.From(report));
    }

    /// 创建或更新日报。幂等：同一个 Idempotency-Key 无论来多少次，只处理一次，
    /// 之后每次都原样重放第一次的响应
    private static async Task<IResult> PutReport(
        Guid id, ReportRequest request, HttpContext http,
        CrewLogDbContext db, TimeProvider clock, CancellationToken ct)
    {
        if (!Guid.TryParse(http.Request.Headers["Idempotency-Key"].ToString(), out var opId))
        {
            return Results.Problem(
                statusCode: StatusCodes.Status400BadRequest,
                title: "The Idempotency-Key header must be a GUID.");
        }

        var deviceId = DeviceKeyFilter.GetDeviceId(http);
        var content = request.ToContent();
        // 冲突时保存现场提交的原始内容，供办公室对比
        var requestJson = JsonSerializer.Serialize(request, JsonSerializerOptions.Web);

        for (var attempt = 1; ; attempt++)
        {
            try
            {
                var response = await ProcessOnce(
                    id, opId, request.BaseVersion, content, requestJson, deviceId, db, clock.GetUtcNow(), ct);
                return response.ToResult();
            }
            catch (DbUpdateException) when (attempt < MaxAttempts)
            {
                // 保存失败几乎都是并发竞争：同一 op_id 被抢先处理（主键）、
                // 日报被并发修改（并发令牌）、同班组同日被抢先创建（唯一索引）。
                // 丢弃本次的内存修改，下一轮重新读取最新状态再判定
                db.ChangeTracker.Clear();
            }
        }
    }

    private static async Task<StoredResponse> ProcessOnce(
        Guid id, Guid opId, int? baseVersion, ReportContent content, string requestJson,
        string deviceId, CrewLogDbContext db, DateTimeOffset now, CancellationToken ct)
    {
        // 1. 幂等：处理过就直接重放，不做任何写入
        var processed = await db.ProcessedOperations.AsNoTracking()
            .SingleOrDefaultAsync(o => o.OpId == opId, ct);
        if (processed is not null)
        {
            return new StoredResponse(processed.StatusCode, processed.ResponseJson);
        }

        // 2. 判定并在内存中准备好业务写入
        var response = await Decide(id, opId, baseVersion, content, requestJson, deviceId, db, now, ct);

        // 3. 响应记入账本，和业务写入在同一次 SaveChanges（同一个事务）里提交
        db.ProcessedOperations.Add(new ProcessedOperation
        {
            OpId = opId,
            ReportId = id,
            StatusCode = response.StatusCode,
            ResponseJson = response.Json,
            DeviceId = deviceId,
            ProcessedAt = now,
        });
        await db.SaveChangesAsync(ct);
        return response;
    }

    private static async Task<StoredResponse> Decide(
        Guid id, Guid opId, int? baseVersion, ReportContent content, string requestJson,
        string deviceId, CrewLogDbContext db, DateTimeOffset now, CancellationToken ct)
    {
        var errors = ReportValidator.Validate(content);
        if (errors.Count > 0)
        {
            return StoredResponse.ValidationFailed(errors);
        }
        if (!await db.Crews.AnyAsync(c => c.Id == content.CrewId, ct))
        {
            return StoredResponse.ValidationFailed(["Unknown crew."]);
        }

        var existing = await db.DailyReports.SingleOrDefaultAsync(r => r.Id == id, ct);
        var decision = ReportSyncPolicy.Decide(existing, baseVersion);

        if (decision is SyncDecision.Conflict)
        {
            // 判定为冲突时 existing 一定存在
            var server = existing!;
            var conflict = SyncConflict.Open(id, opId, baseVersion, server.Version, requestJson, deviceId, now);
            db.SyncConflicts.Add(conflict);
            return StoredResponse.VersionConflict(conflict, server);
        }

        // 同一班组同一天只能有一份（新建或修改了班组/日期时都要检查；数据库唯一索引兜底）
        var crewDayTaken = await db.DailyReports.AnyAsync(
            r => r.CrewId == content.CrewId && r.ReportDate == content.ReportDate && r.Id != id, ct);
        if (crewDayTaken)
        {
            return StoredResponse.DuplicateCrewDay();
        }

        if (existing is null)
        {
            db.DailyReports.Add(DailyReport.Create(id, content, deviceId, now));
            return StoredResponse.Accepted(id, version: 1, created: true);
        }

        existing.Apply(content, deviceId, now);
        return StoredResponse.Accepted(id, existing.Version, created: false);
    }
}