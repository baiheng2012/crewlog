using CrewLog.Domain.Reports;

namespace CrewLog.Domain.Tests;

/// 测试数据
internal static class Samples
{
    public static readonly DateTimeOffset Now = new(2026, 12, 21, 15, 30, 0, TimeSpan.Zero);

    public static ReportContent Content(string notes = "North pad excavation", decimal hours = 6.5m) => new(
        CrewId: "CREW-07",
        ReportDate: new DateOnly(2026, 12, 21),
        Notes: notes,
        Equipment: [new EquipmentLine("EX-210", hours, "J. Ortiz")],
        Materials: [new MaterialLine("Aggregate base", 18m, "ton", "T-55821")],
        PhotoIds: []);

    public static DailyReport Existing() =>
        DailyReport.Create(Guid.NewGuid(), Content(), "device-1", Now);
}