using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Cryptography;
using Microsoft.EntityFrameworkCore;

namespace CrewLog.Api.Tests;

[Collection(ApiCollection.Name)]
public class PhotoUploadTests(CrewLogApiFactory factory)
{
    private readonly HttpClient _client = factory.CreateDeviceClient();

    private static int _dayCounter;

    // 用另一个班组和另一个年份，避免和日报测试的“同班组同日”数据互相影响
    private static DateOnly NewDate() =>
        new DateOnly(2028, 1, 1).AddDays(Interlocked.Increment(ref _dayCounter));

    private async Task<Guid> CreateReport()
    {
        var id = Guid.NewGuid();
        using var request = new HttpRequestMessage(HttpMethod.Put, $"/api/v1/reports/{id}")
        {
            Content = JsonContent.Create(new
            {
                crewId = "CREW-12",
                reportDate = NewDate().ToString("yyyy-MM-dd"),
                notes = "",
                equipment = Array.Empty<object>(),
                materials = Array.Empty<object>(),
                photoIds = Array.Empty<Guid>(),
            }),
        };
        request.Headers.Add("Idempotency-Key", Guid.NewGuid().ToString());
        var response = await _client.SendAsync(request);
        Assert.Equal(HttpStatusCode.Created, response.StatusCode);
        return id;
    }

    // 内容不需要是真的 JPEG：服务器只校验哈希和大小，不解码图片
    private static byte[] RandomBytes(int size = 4096)
    {
        var bytes = new byte[size];
        Random.Shared.NextBytes(bytes);
        return bytes;
    }

    private static string Sha(byte[] bytes) => Convert.ToHexStringLower(SHA256.HashData(bytes));

    private async Task<HttpResponseMessage> Upload(
        Guid reportId, Guid photoId, byte[] bytes, string? sha = null, string contentType = "image/jpeg")
    {
        var content = new ByteArrayContent(bytes);
        content.Headers.ContentType = new MediaTypeHeaderValue(contentType);
        using var request = new HttpRequestMessage(HttpMethod.Put, $"/api/v1/reports/{reportId}/photos/{photoId}")
        {
            Content = content,
        };
        request.Headers.Add("X-Content-SHA256", sha ?? Sha(bytes));
        return await _client.SendAsync(request);
    }

    [Fact]
    public async Task Upload_stores_the_file_and_its_metadata()
    {
        var reportId = await CreateReport();
        var photoId = Guid.NewGuid();
        var bytes = RandomBytes();

        var response = await Upload(reportId, photoId, bytes);

        Assert.Equal(HttpStatusCode.Created, response.StatusCode);
        await using var db = factory.CreateDbContext();
        var record = await db.Photos.SingleAsync(p => p.Id == photoId);
        Assert.Equal(Sha(bytes), record.Sha256);
        Assert.Equal(bytes.Length, record.SizeBytes);
        var storedBytes = await File.ReadAllBytesAsync(Path.Combine(factory.PhotoRoot, record.StoragePath));
        Assert.Equal(bytes, storedBytes);
    }

    [Fact]
    public async Task Repeated_upload_of_the_same_photo_is_idempotent()
    {
        var reportId = await CreateReport();
        var photoId = Guid.NewGuid();
        var bytes = RandomBytes();

        var first = await Upload(reportId, photoId, bytes);
        var second = await Upload(reportId, photoId, bytes);

        Assert.Equal(HttpStatusCode.Created, first.StatusCode);
        Assert.Equal(HttpStatusCode.OK, second.StatusCode);
        await using var db = factory.CreateDbContext();
        Assert.Equal(1, await db.Photos.CountAsync(p => p.Id == photoId));
    }

    [Fact]
    public async Task Corrupted_upload_is_rejected_by_hash_check()
    {
        var reportId = await CreateReport();
        var photoId = Guid.NewGuid();

        // 声明的哈希属于另一份内容：模拟传输过程中数据损坏
        var response = await Upload(reportId, photoId, RandomBytes(), sha: Sha(RandomBytes()));

        Assert.Equal(HttpStatusCode.UnprocessableEntity, response.StatusCode);
        await using var db = factory.CreateDbContext();
        Assert.False(await db.Photos.AnyAsync(p => p.Id == photoId));
    }

    [Fact]
    public async Task Photo_for_an_unknown_report_returns_404()
    {
        var response = await Upload(Guid.NewGuid(), Guid.NewGuid(), RandomBytes());

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    [Fact]
    public async Task Same_photo_id_with_different_content_is_a_conflict()
    {
        var reportId = await CreateReport();
        var photoId = Guid.NewGuid();
        await Upload(reportId, photoId, RandomBytes());

        var response = await Upload(reportId, photoId, RandomBytes());

        Assert.Equal(HttpStatusCode.Conflict, response.StatusCode);
    }

    [Fact]
    public async Task Oversized_photo_is_rejected()
    {
        var reportId = await CreateReport();

        var response = await Upload(reportId, Guid.NewGuid(), new byte[10 * 1024 * 1024 + 1]);

        Assert.Equal(HttpStatusCode.RequestEntityTooLarge, response.StatusCode);
    }

    [Fact]
    public async Task Non_jpeg_upload_is_rejected()
    {
        var reportId = await CreateReport();

        var response = await Upload(reportId, Guid.NewGuid(), RandomBytes(), contentType: "image/png");

        Assert.Equal(HttpStatusCode.UnsupportedMediaType, response.StatusCode);
    }
}