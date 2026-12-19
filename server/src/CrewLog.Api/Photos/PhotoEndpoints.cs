using System.Security.Cryptography;
using CrewLog.Infrastructure.Persistence;
using CrewLog.Infrastructure.Photos;
using Microsoft.EntityFrameworkCore;

namespace CrewLog.Api.Photos;

public sealed record PhotoUploaded(Guid Id, string Sha256, long SizeBytes);

public static class PhotoEndpoints
{
    public const int MaxPhotoBytes = 10 * 1024 * 1024;

    public static RouteGroupBuilder MapPhotoEndpoints(this RouteGroupBuilder group)
    {
        group.MapPut("/reports/{reportId:guid}/photos/{photoId:guid}", PutPhoto);
        return group;
    }

    /// 上传一张照片。photoId 就是幂等键：同样的内容重复上传返回 200，不会重复存储
    private static async Task<IResult> PutPhoto(
        Guid reportId, Guid photoId, HttpRequest request,
        CrewLogDbContext db, IPhotoStorage storage, TimeProvider clock, CancellationToken ct)
    {
        // ---- 便宜的检查放在前面：不读请求体就能拒绝 ----
        if (!string.Equals(request.ContentType, "image/jpeg", StringComparison.OrdinalIgnoreCase))
        {
            return Problem(StatusCodes.Status415UnsupportedMediaType, "Photos must be uploaded as image/jpeg.");
        }
        if (request.ContentLength > MaxPhotoBytes)
        {
            return TooLarge();
        }

        var expectedSha = request.Headers["X-Content-SHA256"].ToString().Trim().ToLowerInvariant();
        if (expectedSha.Length != 64)
        {
            return Problem(StatusCodes.Status400BadRequest, "The X-Content-SHA256 header must be a SHA-256 hex string.");
        }

        if (!await db.DailyReports.AnyAsync(r => r.Id == reportId, ct))
        {
            return Problem(StatusCodes.Status404NotFound, "Report not found. Sync the report before uploading its photos.");
        }

        // ---- 读取并校验内容 ----
        var bytes = await ReadBodyAsync(request.Body, MaxPhotoBytes, ct);
        if (bytes is null)
        {
            return TooLarge();
        }

        var actualSha = Convert.ToHexStringLower(SHA256.HashData(bytes));
        if (actualSha != expectedSha)
        {
            return Problem(StatusCodes.Status422UnprocessableEntity,
                "Photo content does not match X-Content-SHA256. The upload may have been corrupted.");
        }

        // ---- 幂等：这张照片已经存在 ----
        var existing = await db.Photos.AsNoTracking().SingleOrDefaultAsync(p => p.Id == photoId, ct);
        if (existing is not null)
        {
            return SameOrConflict(existing, reportId, actualSha);
        }

        // ---- 先写文件，再写数据库行（反过来可能留下指向不存在文件的记录） ----
        var storagePath = await storage.SaveAsync(photoId, bytes, ct);
        db.Photos.Add(new PhotoRecord
        {
            Id = photoId,
            ReportId = reportId,
            Sha256 = actualSha,
            ContentType = "image/jpeg",
            SizeBytes = bytes.Length,
            StoragePath = storagePath,
            UploadedAt = clock.GetUtcNow(),
        });

        try
        {
            await db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException)
        {
            // 同一张照片的并发上传：另一个请求先写入了记录，按幂等规则返回
            db.ChangeTracker.Clear();
            existing = await db.Photos.AsNoTracking().SingleOrDefaultAsync(p => p.Id == photoId, ct);
            if (existing is null)
            {
                throw;
            }
            return SameOrConflict(existing, reportId, actualSha);
        }

        return Results.Created(
            $"/api/v1/reports/{reportId}/photos/{photoId}",
            new PhotoUploaded(photoId, actualSha, bytes.Length));
    }

    /// 同一个 photoId 已存在：内容相同是重复上传（200），内容不同是客户端错误（409）
    private static IResult SameOrConflict(PhotoRecord existing, Guid reportId, string sha) =>
        existing.Sha256 == sha && existing.ReportId == reportId
            ? Results.Ok(new PhotoUploaded(existing.Id, existing.Sha256, existing.SizeBytes))
            : Problem(StatusCodes.Status409Conflict, "A different photo with this id already exists.");

    /// 读取请求体，超过上限立即停止。不信任 Content-Length：客户端可以不发，也可以发假的
    private static async Task<byte[]?> ReadBodyAsync(Stream body, int maxBytes, CancellationToken ct)
    {
        using var buffer = new MemoryStream();
        var chunk = new byte[81920];
        int read;
        while ((read = await body.ReadAsync(chunk, ct)) > 0)
        {
            if (buffer.Length + read > maxBytes)
            {
                return null;
            }
            buffer.Write(chunk, 0, read);
        }
        return buffer.ToArray();
    }

    private static IResult TooLarge() =>
        Problem(StatusCodes.Status413PayloadTooLarge, $"Photos must be at most {MaxPhotoBytes / 1024 / 1024} MB.");

    private static IResult Problem(int status, string title) =>
        Results.Problem(statusCode: status, title: title);
}