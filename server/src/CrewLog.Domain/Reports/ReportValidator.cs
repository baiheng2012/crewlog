namespace CrewLog.Domain.Reports;

/// 服务端校验。规则与手机端 DailyReport.validate() 一致，错误信息也一致；
/// 服务端必须再校验一次：永远不能信任客户端
public static class ReportValidator
{
    public const int MaxLines = 50;
    public const int MaxPhotos = 20;
    public const int MaxNotesLength = 2000;

    public static IReadOnlyList<string> Validate(ReportContent c)
    {
        var errors = new List<string>();

        if (string.IsNullOrWhiteSpace(c.CrewId))
            errors.Add("Crew is required.");
        if (c.Notes.Length > MaxNotesLength)
            errors.Add($"Notes must be at most {MaxNotesLength} characters.");
        if (c.Equipment.Count > MaxLines || c.Materials.Count > MaxLines)
            errors.Add($"A report can have at most {MaxLines} equipment lines and {MaxLines} material lines.");

        for (var i = 0; i < c.Equipment.Count; i++)
        {
            var line = c.Equipment[i];
            if (string.IsNullOrWhiteSpace(line.EquipmentCode))
                errors.Add($"Equipment line {i + 1}: equipment is required.");
            if (line.Hours <= 0 || line.Hours > 24)
                errors.Add($"Equipment line {i + 1}: hours must be greater than 0 and at most 24.");
        }

        for (var i = 0; i < c.Materials.Count; i++)
        {
            var line = c.Materials[i];
            if (string.IsNullOrWhiteSpace(line.Material))
                errors.Add($"Material line {i + 1}: material is required.");
            if (line.Quantity <= 0)
                errors.Add($"Material line {i + 1}: quantity must be greater than 0.");
            if (string.IsNullOrWhiteSpace(line.Unit))
                errors.Add($"Material line {i + 1}: unit is required.");
        }

        if (c.PhotoIds.Count > MaxPhotos)
            errors.Add($"A report can have at most {MaxPhotos} photos.");
        if (c.PhotoIds.Distinct().Count() != c.PhotoIds.Count)
            errors.Add("Photo ids must be unique.");

        return errors;
    }
}