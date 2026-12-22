using System.Globalization;
using CrewLog.Domain.Reports;

namespace CrewLog.Api.Office;

/// 页面上的统一格式。固定用 InvariantCulture：服务器的区域设置不同，小数点也不能变成逗号
public static class OfficeFormat
{
    public static string Date(DateOnly d) => d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    /// 服务器不知道浏览器的时区，统一显示 UTC 并注明
    public static string Time(DateTimeOffset t) =>
        t.UtcDateTime.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture) + " UTC";

    public static string Number(decimal n) => n.ToString("0.###", CultureInfo.InvariantCulture);

    public static string Text(string s) => string.IsNullOrWhiteSpace(s) ? "—" : s;

    public static string Equipment(IReadOnlyList<EquipmentLine> lines) => lines.Count == 0
        ? "—"
        : string.Join("\n", lines.Select(l =>
            $"{l.EquipmentCode} {Number(l.Hours)} h" + (l.OperatorName.Length > 0 ? $" ({l.OperatorName})" : "")));

    public static string Materials(IReadOnlyList<MaterialLine> lines) => lines.Count == 0
        ? "—"
        : string.Join("\n", lines.Select(l =>
            $"{l.Material} {Number(l.Quantity)} {l.Unit}" + (l.DeliveryTicket.Length > 0 ? $" · {l.DeliveryTicket}" : "")));
}