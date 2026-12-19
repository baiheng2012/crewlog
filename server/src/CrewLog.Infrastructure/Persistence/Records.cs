namespace CrewLog.Infrastructure.Persistence;

/// 幂等账本：每个处理过的 op_id 一行，连同当时的响应。
/// 同一个 op_id 再来时直接返回这里存的响应，不再执行任何写入
public sealed class ProcessedOperation
{
    public Guid OpId { get; set; }
    public Guid ReportId { get; set; }
    public int StatusCode { get; set; }
    public string ResponseJson { get; set; } = "";
    public string DeviceId { get; set; } = "";
    public DateTimeOffset ProcessedAt { get; set; }
}

/// 照片元数据；文件本身存在磁盘卷上（以后可换成 Azure Blob）
public sealed class PhotoRecord
{
    public Guid Id { get; set; }
    public Guid ReportId { get; set; }
    public string Sha256 { get; set; } = "";
    public string ContentType { get; set; } = "";
    public long SizeBytes { get; set; }
    public string StoragePath { get; set; } = "";
    public DateTimeOffset UploadedAt { get; set; }
}

/// 班组参考数据
public sealed class Crew(string id, string name)
{
    public string Id { get; private set; } = id;
    public string Name { get; private set; } = name;
}

/// 已登记的设备。只存 API Key 的 SHA-256 哈希，不存明文
public sealed class Device
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string ApiKeyHash { get; set; } = "";
    public DateTimeOffset CreatedAt { get; set; }
}