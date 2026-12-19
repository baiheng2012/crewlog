namespace CrewLog.Infrastructure.Photos;

/// 照片文件存储的抽象。本地磁盘实现用于开发和演示；生产环境换成 Azure Blob 只需替换实现
public interface IPhotoStorage
{
    /// 保存照片，返回相对存储路径（存进数据库）。同一 photoId 再次保存会覆盖
    Task<string> SaveAsync(Guid photoId, byte[] content, CancellationToken cancellationToken);

    /// 打开照片读取；文件不存在返回 null
    Stream? OpenRead(string storagePath);
}

public sealed class LocalPhotoStorage(string rootPath) : IPhotoStorage
{
    public async Task<string> SaveAsync(Guid photoId, byte[] content, CancellationToken cancellationToken)
    {
        // 按 ID 的前两个字符分子目录，避免单个目录下堆积几万个文件
        var id = photoId.ToString("N");
        var relativePath = $"{id[..2]}/{id}.jpg";
        var fullPath = Path.Combine(rootPath, relativePath);
        Directory.CreateDirectory(Path.GetDirectoryName(fullPath)!);

        // 先写临时文件再改名：改名是原子操作，读取方永远看不到写了一半的文件
        var tempPath = $"{fullPath}.{Guid.NewGuid():N}.tmp";
        await File.WriteAllBytesAsync(tempPath, content, cancellationToken);
        File.Move(tempPath, fullPath, overwrite: true);

        return relativePath; // 统一用正斜杠，数据库里的路径与操作系统无关
    }

    public Stream? OpenRead(string storagePath)
    {
        var fullPath = Path.Combine(rootPath, storagePath);
        return File.Exists(fullPath) ? File.OpenRead(fullPath) : null;
    }
}