using CrewLog.Infrastructure.Persistence;
using CrewLog.Infrastructure.Photos;
using Microsoft.EntityFrameworkCore;

namespace CrewLog.Api.Office;

public static class OfficeEndpoints
{
    public static IEndpointRouteBuilder MapOfficeEndpoints(this IEndpointRouteBuilder app)
    {
        // 办公室页面里显示的照片。演示环境没有登录；生产环境这里和页面一样需要认证
        app.MapGet("/office/photos/{photoId:guid}", GetPhoto);
        return app;
    }

    private static async Task<IResult> GetPhoto(
        Guid photoId, CrewLogDbContext db, IPhotoStorage storage, CancellationToken ct)
    {
        var photo = await db.Photos.AsNoTracking().SingleOrDefaultAsync(p => p.Id == photoId, ct);
        if (photo is null) return Results.NotFound();

        var stream = storage.OpenRead(photo.StoragePath);
        return stream is null ? Results.NotFound() : Results.File(stream, photo.ContentType);
    }
}