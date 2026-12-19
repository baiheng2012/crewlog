using CrewLog.Domain.Reports;

namespace CrewLog.Domain.Tests;

public class ReportValidatorTests
{
    [Fact]
    public void Valid_report_has_no_errors() =>
        Assert.Empty(ReportValidator.Validate(Samples.Content()));

    [Fact]
    public void Hours_above_24_are_rejected_with_the_same_message_as_the_app()
    {
        var errors = ReportValidator.Validate(Samples.Content(hours: 30m));

        Assert.Contains("Equipment line 1: hours must be greater than 0 and at most 24.", errors);
    }

    [Fact]
    public void Blank_crew_is_rejected()
    {
        var errors = ReportValidator.Validate(Samples.Content() with { CrewId = " " });

        Assert.Contains("Crew is required.", errors);
    }

    [Fact]
    public void Duplicate_photo_ids_are_rejected()
    {
        var id = Guid.NewGuid();

        var errors = ReportValidator.Validate(Samples.Content() with { PhotoIds = [id, id] });

        Assert.Contains("Photo ids must be unique.", errors);
    }
}