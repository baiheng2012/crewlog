using CrewLog.Domain.Reports;
using CrewLog.Domain.Sync;
using CrewLog.Infrastructure.Persistence;

namespace CrewLog.Api.Office;

// 办公室页面用的只读视图模型

/// 一次操作的结果：成功与否 + 给办公室人员看的英文说明
public sealed record OfficeResult(bool Ok, string Message);

public sealed record ReportRow(
    Guid Id,
    DateOnly ReportDate,
    string CrewId,
    string CrewName,
    decimal EquipmentHours,
    int MaterialLines,
    int PhotoCount,
    int Version,
    string UpdatedByDevice,
    DateTimeOffset UpdatedAt,
    bool HasOpenConflict);

/// 按设备汇总的工时（办公室核对设备租赁和计费时最常用）
public sealed record EquipmentTotal(string EquipmentCode, decimal Hours, int Reports);

public sealed record ReportListView(
    IReadOnlyList<ReportRow> Rows,
    IReadOnlyList<EquipmentTotal> EquipmentTotals,
    IReadOnlyList<Crew> Crews);

/// 日报引用的一张照片：Uploaded 为 false 表示手机还没传上来
public sealed record PhotoView(Guid Id, bool Uploaded);

public sealed record ReportDetailView(
    DailyReport Report,
    string CrewName,
    IReadOnlyList<PhotoView> Photos,
    Guid? OpenConflictId);

public sealed record ConflictListItem(
    Guid Id,
    Guid ReportId,
    string CrewId,
    DateOnly ReportDate,
    string DeviceId,
    int? BaseVersion,
    int ServerVersion,
    DateTimeOffset CreatedAt);

public sealed record ConflictDetailView(SyncConflict Conflict, DailyReport Current, ReportContent Incoming);