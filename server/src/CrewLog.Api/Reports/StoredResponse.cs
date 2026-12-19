using System.Text;
using System.Text.Json;
using CrewLog.Domain.Reports;
using CrewLog.Domain.Sync;
using Microsoft.AspNetCore.Mvc;

namespace CrewLog.Api.Reports;

/// 一个可以原样重放的响应：状态码 + JSON 文本
internal sealed record StoredResponse(int StatusCode, string Json)
{
    public IResult ToResult() => Results.Text(
        Json,
        StatusCode >= 400 ? "application/problem+json" : "application/json",
        Encoding.UTF8,
        StatusCode);

    public static StoredResponse Accepted(Guid id, int version, bool created) =>
        new(created ? StatusCodes.Status201Created : StatusCodes.Status200OK,
            Serialize(new ReportAccepted(id, version)));

    public static StoredResponse ValidationFailed(IReadOnlyList<string> errors) =>
        Problem(StatusCodes.Status422UnprocessableEntity, "The report is invalid.",
            new() { ["errors"] = errors });

    public static StoredResponse DuplicateCrewDay() =>
        Problem(StatusCodes.Status409Conflict, "This crew already has a report for that day.",
            new() { ["kind"] = "duplicate-crew-day" });

    /// 附带服务器当前副本，手机端可以直接画出“我的 / 服务器的”对比界面
    public static StoredResponse VersionConflict(SyncConflict conflict, DailyReport serverCopy) =>
        Problem(StatusCodes.Status409Conflict, "The report was changed by someone else.",
            new()
            {
                ["kind"] = "version-conflict",
                ["conflictId"] = conflict.Id,
                ["serverVersion"] = serverCopy.Version,
                ["serverCopy"] = ReportDto.From(serverCopy),
            });

    // 所有错误都使用 RFC 9457 Problem Details 格式，自定义字段放在扩展里
    private static StoredResponse Problem(int status, string title, Dictionary<string, object?> extensions)
    {
        var problem = new ProblemDetails { Status = status, Title = title };
        foreach (var (key, value) in extensions)
        {
            problem.Extensions[key] = value;
        }
        return new StoredResponse(status, Serialize(problem));
    }

    private static string Serialize<T>(T value) => JsonSerializer.Serialize(value, JsonSerializerOptions.Web);
}