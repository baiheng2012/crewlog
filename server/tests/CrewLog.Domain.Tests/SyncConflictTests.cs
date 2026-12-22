using CrewLog.Domain.Sync;

namespace CrewLog.Domain.Tests;

public class SyncConflictTests
{
    private static SyncConflict OpenConflict() =>
        SyncConflict.Open(Guid.NewGuid(), Guid.NewGuid(), 1, 2, "{}", "device-1", Samples.Now);

    [Fact]
    public void Resolving_records_who_and_when()
    {
        var conflict = OpenConflict();

        conflict.MarkKeptServer("office", Samples.Now.AddMinutes(5));

        Assert.Equal(ConflictStatus.KeptServer, conflict.Status);
        Assert.Equal("office", conflict.ResolvedBy);
        Assert.Equal(Samples.Now.AddMinutes(5), conflict.ResolvedAt);
    }

    [Fact]
    public void A_conflict_cannot_be_resolved_twice()
    {
        var conflict = OpenConflict();
        conflict.MarkTookIncoming("office", Samples.Now);

        Assert.Throws<InvalidOperationException>(() => conflict.MarkKeptServer("office", Samples.Now));
    }
}