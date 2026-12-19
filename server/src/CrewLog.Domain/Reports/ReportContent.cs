namespace CrewLog.Domain.Reports;

/// 客户端一次提交的日报内容（不含版本号、不含 ID）。
/// API 层把请求 JSON 转成它，再交给领域逻辑
public sealed record ReportContent(
    string CrewId,
    DateOnly ReportDate,
    string Notes,
    IReadOnlyList<EquipmentLine> Equipment,
    IReadOnlyList<MaterialLine> Materials,
    IReadOnlyList<Guid> PhotoIds);