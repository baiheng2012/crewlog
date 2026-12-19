using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using CrewLog.Domain.Sync;
using Microsoft.EntityFrameworkCore;

namespace CrewLog.Api.Tests;

[Collection(ApiCollection.Name)]
public class ReportSyncEndpointTests(CrewLogApiFactory factory)
{
    private readonly HttpClient _client = factory.CreateDeviceClient();

    private static int _dayCounter;

    // 所有测试共用一个数据库：每个测试用不同的日期，避免“同班组同日”规则互相干扰
    private static DateOnly NewDate() =>
        new DateOnly(2027, 1, 1).AddDays(Interlocked.Increment(ref _dayCounter));

    // 请求体，结构与手机端 toSyncPayload() + baseVersion 一致
    private static object Body(
        DateOnly date, int? baseVersion = null, string notes = "North pad excavation", decimal hours = 6.5m) => new
    {
        baseVersion,
        crewId = "CREW-07",
        reportDate = date.ToString("yyyy-MM-dd"),
        notes,
        equipment = new[] { new { equipmentCode = "EX-210", hours, operatorName = "J. Ortiz" } },
        materials = new[] { new { material = "Aggregate base", quantity = 18, unit = "ton", deliveryTicket = "T-55821" } },
        photoIds = Array.Empty<Guid>(),
    };

    private async Task<HttpResponseMessage> Put(Guid reportId, Guid opId, object body)
    {
        using var request = new HttpRequestMessage(HttpMethod.Put, $"/api/v1/reports/{reportId}")
        {
            Content = JsonContent.Create(body),
        };
        request.Headers.Add("Idempotency-Key", opId.ToString());
        return await _client.SendAsync(request);
    }

    private async Task<(Guid Id, DateOnly Date)> CreateReport()
    {
        var id = Guid.NewGuid();
        var date = NewDate();
        var response = await Put(id, Guid.NewGuid(), Body(date));
        Assert.Equal(HttpStatusCode.Created, response.StatusCode);
        return (id, date);
    }

    private sealed record Accepted(Guid Id, int Version);

    [Fact]
    public async Task New_report_is_created_at_version_1()
    {
        var id = Guid.NewGuid();

        var response = await Put(id, Guid.NewGuid(), Body(NewDate()));

        Assert.Equal(HttpStatusCode.Created, response.StatusCode);
        var body = await response.Content.ReadFromJsonAsync<Accepted>();
        Assert.Equal(1, body!.Version);

        var report = await _client.GetFromJsonAsync<JsonElement>($"/api/v1/reports/{id}");
        Assert.Equal("CREW-07", report.GetProperty("crewId").GetString());
        Assert.Equal(6.5m, report.GetProperty("equipment")[0].GetProperty("hours").GetDecimal());
        Assert.Equal(CrewLogApiFactory.DeviceId, report.GetProperty("updatedByDevice").GetString());
    }

    [Fact]
    public async Task Same_op_id_is_replayed_without_writing_twice()
    {
        var id = Guid.NewGuid();
        var opId = Guid.NewGuid();
        var date = NewDate();
        var first = await Put(id, opId, Body(date));
        var firstBody = await first.Content.ReadAsStringAsync();

        // 同一个 op_id 再发一次，即使内容不同：服务器只认 op_id，原样重放第一次的响应
        var second = await Put(id, opId, Body(date, notes: "Different content, same op"));

        Assert.Equal(HttpStatusCode.Created, second.StatusCode);
        Assert.Equal(firstBody, await second.Content.ReadAsStringAsync());

        await using var db = factory.CreateDbContext();
        var report = await db.DailyReports.SingleAsync(r => r.Id == id);
        Assert.Equal(1, report.Version);
        Assert.Equal("North pad excavation", report.Notes);
        Assert.Equal(1, await db.ProcessedOperations.CountAsync(o => o.OpId == opId));
    }

    [Fact]
    public async Task Update_based_on_latest_version_increments_version()
    {
        var (id, date) = await CreateReport();

        var response = await Put(id, Guid.NewGuid(), Body(date, baseVersion: 1, notes: "Rain after 2pm"));

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal(2, (await response.Content.ReadFromJsonAsync<Accepted>())!.Version);
    }

    [Fact]
    public async Task Stale_update_is_recorded_as_a_conflict()
    {
        var (id, date) = await CreateReport();
        await Put(id, Guid.NewGuid(), Body(date, baseVersion: 1, notes: "Office edit")); // 版本变为 2

        var response = await Put(id, Guid.NewGuid(), Body(date, baseVersion: 1, notes: "Field edit"));

        Assert.Equal(HttpStatusCode.Conflict, response.StatusCode);
        var problem = await response.Content.ReadFromJsonAsync<JsonElement>();
        Assert.Equal("version-conflict", problem.GetProperty("kind").GetString());
        Assert.Equal(2, problem.GetProperty("serverVersion").GetInt32());
        Assert.Equal("Office edit", problem.GetProperty("serverCopy").GetProperty("notes").GetString());

        await using var db = factory.CreateDbContext();
        var conflict = await db.SyncConflicts.SingleAsync(c => c.Id == problem.GetProperty("conflictId").GetGuid());
        Assert.Equal(ConflictStatus.Open, conflict.Status);
        Assert.Contains("Field edit", conflict.IncomingJson);
        // 服务器上的日报没有被覆盖
        Assert.Equal("Office edit", (await db.DailyReports.SingleAsync(r => r.Id == id)).Notes);
    }

    [Fact]
    public async Task Second_report_for_the_same_crew_and_day_is_rejected()
    {
        var (_, date) = await CreateReport();

        var response = await Put(Guid.NewGuid(), Guid.NewGuid(), Body(date));

        Assert.Equal(HttpStatusCode.Conflict, response.StatusCode);
        var problem = await response.Content.ReadFromJsonAsync<JsonElement>();
        Assert.Equal("duplicate-crew-day", problem.GetProperty("kind").GetString());
    }

    [Fact]
    public async Task Invalid_report_returns_422_with_the_same_messages_as_the_app()
    {
        var response = await Put(Guid.NewGuid(), Guid.NewGuid(), Body(NewDate(), hours: 30m));

        Assert.Equal(HttpStatusCode.UnprocessableEntity, response.StatusCode);
        var problem = await response.Content.ReadFromJsonAsync<JsonElement>();
        var errors = problem.GetProperty("errors").EnumerateArray().Select(e => e.GetString()).ToList();
        Assert.Contains("Equipment line 1: hours must be greater than 0 and at most 24.", errors);
    }

    [Fact]
    public async Task Missing_device_key_returns_401()
    {
        var anonymous = factory.CreateClient();

        var response = await anonymous.PutAsJsonAsync($"/api/v1/reports/{Guid.NewGuid()}", Body(NewDate()));

        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Fact]
    public async Task Missing_idempotency_key_returns_400()
    {
        var response = await _client.PutAsJsonAsync($"/api/v1/reports/{Guid.NewGuid()}", Body(NewDate()));

        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
    }

    [Fact]
    public async Task Same_op_id_sent_ten_times_concurrently_is_processed_once()
    {
        var id = Guid.NewGuid();
        var opId = Guid.NewGuid();
        var date = NewDate();

        // 模拟弱网下客户端重试风暴：同一个请求几乎同时到达 10 次
        var responses = await Task.WhenAll(Enumerable.Range(0, 10).Select(_ => Put(id, opId, Body(date))));

        Assert.All(responses, r => Assert.Equal(HttpStatusCode.Created, r.StatusCode));
        await using var db = factory.CreateDbContext();
        Assert.Equal(1, await db.DailyReports.CountAsync(r => r.Id == id));
        Assert.Equal(1, (await db.DailyReports.SingleAsync(r => r.Id == id)).Version);
        Assert.Equal(1, await db.ProcessedOperations.CountAsync(o => o.OpId == opId));
        Assert.Equal(0, await db.SyncConflicts.CountAsync(c => c.ReportId == id));
    }

    [Fact]
    public async Task Concurrent_edits_from_two_devices_produce_exactly_one_conflict()
    {
        var (id, date) = await CreateReport();

        // 两台设备都基于版本 1、同时提交
        var responses = await Task.WhenAll(
            Put(id, Guid.NewGuid(), Body(date, baseVersion: 1, notes: "Device A")),
            Put(id, Guid.NewGuid(), Body(date, baseVersion: 1, notes: "Device B")));

        var statuses = responses.Select(r => r.StatusCode).OrderBy(s => s).ToArray();
        Assert.Equal(new[] { HttpStatusCode.OK, HttpStatusCode.Conflict }, statuses);

        await using var db = factory.CreateDbContext();
        Assert.Equal(2, (await db.DailyReports.SingleAsync(r => r.Id == id)).Version);
        Assert.Equal(1, await db.SyncConflicts.CountAsync(c => c.ReportId == id));
    }
}