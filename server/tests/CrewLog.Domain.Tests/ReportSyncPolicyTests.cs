using CrewLog.Domain.Sync;

namespace CrewLog.Domain.Tests;

public class ReportSyncPolicyTests
{
    [Fact]
    public void Missing_report_is_inserted() =>
        Assert.IsType<SyncDecision.Insert>(ReportSyncPolicy.Decide(null, null));

    [Fact]
    public void Missing_report_is_inserted_even_with_a_base_version() =>
        Assert.IsType<SyncDecision.Insert>(ReportSyncPolicy.Decide(null, 3));

    [Fact]
    public void Matching_version_is_an_update() =>
        Assert.IsType<SyncDecision.Update>(ReportSyncPolicy.Decide(Samples.Existing(), 1));

    [Fact]
    public void Stale_version_is_a_conflict_carrying_the_server_version()
    {
        var report = Samples.Existing();
        report.Apply(Samples.Content(notes: "Office edit"), "office", Samples.Now); // 版本变成 2

        var decision = Assert.IsType<SyncDecision.Conflict>(ReportSyncPolicy.Decide(report, 1));

        Assert.Equal(2, decision.ServerVersion);
    }

    [Fact]
    public void Missing_base_version_for_an_existing_report_is_a_conflict() =>
        Assert.IsType<SyncDecision.Conflict>(ReportSyncPolicy.Decide(Samples.Existing(), null));
}