using CrewLog.Domain.Reports;

namespace CrewLog.Api.Reports;

// 请求/响应的 JSON 结构，字段名与手机端 toSyncPayload() 一致（camelCase）。
// 和领域模型分开：API 的形状可以独立演进，领域对象也不会被序列化细节污染

public sealed record EquipmentLineDto(string? EquipmentCode, decimal Hours, string? OperatorName);

public sealed record MaterialLineDto(string? Material, decimal Quantity, string? Unit, string? DeliveryTicket);

/// PUT 请求体。字符串和列表都允许为 null：客户端可能漏传，由校验统一报错，而不是在反序列化时崩溃
public sealed record ReportRequest(
    int? BaseVersion,
    string? CrewId,
    DateOnly ReportDate,
    string? Notes,
    IReadOnlyList<EquipmentLineDto>? Equipment,
    IReadOnlyList<MaterialLineDto>? Materials,
    IReadOnlyList<Guid>? PhotoIds)
{
    public ReportContent ToContent() => new(
        CrewId: CrewId?.Trim() ?? "",
        ReportDate: ReportDate,
        Notes: Notes?.Trim() ?? "",
        Equipment: [.. (Equipment ?? []).Select(l =>
            new EquipmentLine(l.EquipmentCode?.Trim() ?? "", l.Hours, l.OperatorName?.Trim() ?? ""))],
        Materials: [.. (Materials ?? []).Select(l =>
            new MaterialLine(l.Material?.Trim() ?? "", l.Quantity, l.Unit?.Trim() ?? "", l.DeliveryTicket?.Trim() ?? ""))],
        PhotoIds: PhotoIds ?? []);
}

/// 200/201 的响应体：手机端只需要知道新版本号
public sealed record ReportAccepted(Guid Id, int Version);

/// 完整日报：GET 的响应，以及 409 冲突响应里的 serverCopy
public sealed record ReportDto(
    Guid Id,
    int Version,
    string CrewId,
    DateOnly ReportDate,
    string Notes,
    IReadOnlyList<EquipmentLineDto> Equipment,
    IReadOnlyList<MaterialLineDto> Materials,
    IReadOnlyList<Guid> PhotoIds,
    DateTimeOffset UpdatedAt,
    string UpdatedByDevice)
{
    public static ReportDto From(DailyReport r) => new(
        r.Id,
        r.Version,
        r.CrewId,
        r.ReportDate,
        r.Notes,
        [.. r.Equipment.Select(l => new EquipmentLineDto(l.EquipmentCode, l.Hours, l.OperatorName))],
        [.. r.Materials.Select(l => new MaterialLineDto(l.Material, l.Quantity, l.Unit, l.DeliveryTicket))],
        [.. r.PhotoIds],
        r.UpdatedAt,
        r.UpdatedByDevice);
}