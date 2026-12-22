using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using CrewLog.Api.Office;
using CrewLog.Domain.Sync;
using CrewLog.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace CrewLog.Api.Tests;

[Collection(ApiCollection.Name)]
public class OfficeServiceTests(CrewLogApiFactory factory)
{
    private readonly HttpClient _device = factory.CreateDeviceClient();

    private static int _dayCounter;

    // 用 CREW-21 和 2029 年，避免和其他测试类的数据互相影响
    private static DateOnly NewDate() =>
        new DateOnly(2029, 1, 1).AddDays(Interlocked.Increment(ref _dayCounter));

    // 和应用里一样，用 DbContext 工厂创建服务：每个方法内部使用自己的 DbContext
    private OfficeService Office() => new(
        factory.Services.GetRequiredService<IDbContextFactory<CrewLogDbContext>>(),
        TimeProvider.System);

    private static object Body(DateOnly date, int? baseVersion = null, string notes = "Field note", decimal hours = 6.5m) => new
    {
        baseVersion,
        crewId = "CREW-21",
        reportDate = date.ToString("yyyy-MM-dd"),
        notes,
        equipment = new[] { new { equipmentCode = "EX-210", hours, operatorName = "J. Ortiz" } },
        materials = new[] { new { material = "Asphalt", quantity = 12, unit = "ton", deliveryTicket = "" } },
        photoIds = Array.Empty<Guid>(),
    };

    private async Task<HttpResponseMessage> Put(Guid id, object body)
    {
        using var request = new HttpRequestMessage(HttpMethod.Put, $"/api/v1/reports/{id}")
        {
            Content = JsonContent.Create(body),
        };
        request.Headers.Add("Idempotency-Key", Guid.NewGuid().ToString());
        return await _device.SendAsync(request);
    }

    private async Task<(Guid Id, DateOnly Date)> CreateReport(decimal hours = 6.5m)
    {
        var id = Guid.NewGuid();
        var date = NewDate();
        var response = await Put(id, Body(date, hours: hours));
        Assert.Equal(HttpStatusCode.Created, response.StatusCode);
        return (id, date);
    }

    /// 办公室改了备注（版本 1 → 2），然后现场设备基于版本 1 提交 → 产生冲突
    private async Task<Guid> CreateConflict(Guid id, DateOnly date)
    {
        var edit = await Office().UpdateNotesAsync(id, 1, "Office note");
        Assert.True(edit.Ok, edit.Message);

        var response = await Put(id, Body(date, baseVersion: 1, notes: "Field note"));
        Assert.Equal(HttpStatusCode.Conflict, response.StatusCode);
        var problem = await response.Content.ReadFromJsonAsync<JsonElement>();
        return problem.GetProperty("conflictId").GetGuid();
    }

    [Fact]
    public async Task Report_list_filters_by_date_and_totals_equipment_hours()
    {
        var (_, first) = await CreateReport(hours: 6.5m);
        var (_, second) = await CreateReport(hours: 3m);

        var view = await Office().GetReportsAsync(first, second, "CREW-21");

        Assert.Equal(2, view.Rows.Count);
        var total = Assert.Single(view.EquipmentTotals);
        Assert.Equal("EX-210", total.EquipmentCode);
        Assert.Equal(9.5m, total.Hours);
        Assert.Equal(2, total.Reports);
    }

    [Fact]
    public async Task Office_note_edit_bumps_version_and_rejects_a_stale_page()
    {
        var (id, _) = await CreateReport();

        var result = await Office().UpdateNotesAsync(id, 1, "Office note");
        Assert.True(result.Ok, result.Message);

        // 另一个更早打开的页面，仍然以版本 1 提交
        var stale = await Office().UpdateNotesAsync(id, 1, "From an older page");
        Assert.False(stale.Ok);

        await using var db = factory.CreateDbContext();
        var report = await db.DailyReports.SingleAsync(r => r.Id == id);
        Assert.Equal(2, report.Version);
        Assert.Equal("Office note", report.Notes);
        Assert.Single(report.Equipment); // 只改了备注，设备行和材料行都还在
        Assert.Single(report.Materials);
        Assert.Equal(OfficeService.OfficeUser, report.UpdatedByDevice);
    }

    [Fact]
    public async Task Taking_the_field_version_applies_it_and_closes_the_conflict()
    {
        var (id, date) = await CreateReport();
        var conflictId = await CreateConflict(id, date);

        Assert.Contains(await Office().GetOpenConflictsAsync(), c => c.Id == conflictId);
        var result = await Office().TakeIncomingAsync(conflictId);
        Assert.True(result.Ok, result.Message);

        await using (var db = factory.CreateDbContext())
        {
            var report = await db.DailyReports.SingleAsync(r => r.Id == id);
            Assert.Equal("Field note", report.Notes);
            Assert.Equal(3, report.Version);

            var conflict = await db.SyncConflicts.SingleAsync(c => c.Id == conflictId);
            Assert.Equal(ConflictStatus.TookIncoming, conflict.Status);
        }

        // 同一个冲突不能处理两次
        var again = await Office().KeepServerAsync(conflictId);
        Assert.False(again.Ok);
    }

    [Fact]
    public async Task Keeping_the_server_version_leaves_the_report_unchanged()
    {
        var (id, date) = await CreateReport();
        var conflictId = await CreateConflict(id, date);

        var result = await Office().KeepServerAsync(conflictId);

        Assert.True(result.Ok, result.Message);
        await using var db = factory.CreateDbContext();
        var report = await db.DailyReports.AsNoTracking().SingleAsync(r => r.Id == id);
        Assert.Equal("Office note", report.Notes);
        Assert.Equal(2, report.Version);
    }

    [Fact]
    public async Task Office_pages_render()
    {
        var browser = factory.CreateClient(); // 办公室页面不需要设备 Key

        foreach (var path in new[] { "/office/reports", "/office/conflicts" })
        {
            var response = await browser.GetAsync(path);

            Assert.Equal(HttpStatusCode.OK, response.StatusCode);
            Assert.Contains("CrewLog Office", await response.Content.ReadAsStringAsync());
        }
    }
}