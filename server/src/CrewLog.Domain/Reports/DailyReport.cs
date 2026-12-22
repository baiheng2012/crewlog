namespace CrewLog.Domain.Reports;

/// 日报聚合根：表头 + 设备行 + 材料行 + 照片 ID。
/// 只能通过 Create / Apply 修改，保证每次接受的修改都会让版本号 +1
public sealed class DailyReport
{
    private readonly List<EquipmentLine> _equipment = [];
    private readonly List<MaterialLine> _materials = [];

    // 供 EF Core 从数据库读取时创建对象
    private DailyReport() { }

    /// 客户端生成的 ID，服务端沿用，不重新生成
    public Guid Id { get; private set; }
    public string CrewId { get; private set; } = "";
    public DateOnly ReportDate { get; private set; }
    public string Notes { get; private set; } = "";
    public List<Guid> PhotoIds { get; private set; } = [];

    /// 服务器版本号：新建为 1，每次接受修改 +1。客户端靠它做乐观并发
    public int Version { get; private set; }
    public DateTimeOffset UpdatedAt { get; private set; }
    public string UpdatedByDevice { get; private set; } = "";

    public IReadOnlyList<EquipmentLine> Equipment => _equipment;
    public IReadOnlyList<MaterialLine> Materials => _materials;

    public static DailyReport Create(Guid id, ReportContent content, string deviceId, DateTimeOffset now)
    {
        var report = new DailyReport { Id = id, Version = 0 };
        report.Apply(content, deviceId, now); // 0 → 1
        return report;
    }

    /// 用新内容整体替换（与手机端“整份日报”语义一致），版本号 +1
    public void Apply(ReportContent content, string deviceId, DateTimeOffset now)
    {
        // 先把新内容复制出来，再清空旧集合。
        // content 有可能就是用本对象自己的集合构造的（比如办公室只改备注），
        // 如果先 Clear，就会把要写入的内容也一起清空
        var equipment = content.Equipment
            .Select(l => new EquipmentLine(l.EquipmentCode, l.Hours, l.OperatorName))
            .ToList();
        var materials = content.Materials
            .Select(l => new MaterialLine(l.Material, l.Quantity, l.Unit, l.DeliveryTicket))
            .ToList();
        var photoIds = content.PhotoIds.ToList();

        CrewId = content.CrewId;
        ReportDate = content.ReportDate;
        Notes = content.Notes;
        PhotoIds = photoIds;
        _equipment.Clear();
        _equipment.AddRange(equipment);
        _materials.Clear();
        _materials.AddRange(materials);

        Version++;
        UpdatedAt = now;
        UpdatedByDevice = deviceId;
    }

}