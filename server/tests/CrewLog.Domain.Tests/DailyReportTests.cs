using CrewLog.Domain.Reports;

namespace CrewLog.Domain.Tests;

public class DailyReportTests
{
    [Fact]
    public void Create_starts_at_version_1()
    {
        var report = Samples.Existing();

        Assert.Equal(1, report.Version);
        Assert.Equal("CREW-07", report.CrewId);
        Assert.Single(report.Equipment);
    }

    [Fact]
    public void Apply_replaces_lines_and_increments_version()
    {
        var report = Samples.Existing();
        var updated = Samples.Content() with
        {
            Equipment = [new EquipmentLine("DZ-850", 3m, ""), new EquipmentLine("EX-210", 4m, "")],
        };

        report.Apply(updated, "device-2", Samples.Now.AddHours(1));

        Assert.Equal(2, report.Version);
        Assert.Equal(new[] { "DZ-850", "EX-210" }, report.Equipment.Select(l => l.EquipmentCode));
        Assert.Equal("device-2", report.UpdatedByDevice);
    }

    [Fact]
    public void Apply_with_content_built_from_the_report_itself_keeps_the_lines()
    {
        var report = Samples.Existing();
        // 办公室只改备注：其余内容直接用日报自己的集合
        var content = new ReportContent(
            report.CrewId, report.ReportDate, "Office note",
            report.Equipment, report.Materials, report.PhotoIds);

        report.Apply(content, "office", Samples.Now);

        Assert.Single(report.Equipment);
        Assert.Single(report.Materials);
        Assert.Equal("Office note", report.Notes);
    }

}