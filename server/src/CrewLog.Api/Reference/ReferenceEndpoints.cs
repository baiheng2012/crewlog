using CrewLog.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace CrewLog.Api.Reference;

public sealed record CrewDto(string Id, string Name);

public sealed record ReferenceData(IReadOnlyList<CrewDto> Crews, IReadOnlyList<string> MaterialUnits);

public static class ReferenceEndpoints
{
    // 常用材料单位：变化很少，先写在代码里；需要可配置时再建表
    private static readonly string[] MaterialUnits = ["ton", "yd3", "m3", "each", "ft", "load"];

    public static RouteGroupBuilder MapReferenceEndpoints(this RouteGroupBuilder group)
    {
        group.MapGet("/reference", GetReference);
        return group;
    }

    /// 手机端下拉框用的参考数据
    private static async Task<IResult> GetReference(CrewLogDbContext db, CancellationToken ct)
    {
        var crews = await db.Crews.AsNoTracking()
            .OrderBy(c => c.Id)
            .Select(c => new CrewDto(c.Id, c.Name))
            .ToListAsync(ct);
        return Results.Ok(new ReferenceData(crews, MaterialUnits));
    }
}