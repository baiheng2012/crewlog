using CrewLog.Domain.Reports;
using CrewLog.Domain.Sync;
using Microsoft.EntityFrameworkCore;

namespace CrewLog.Infrastructure.Persistence;

public sealed class CrewLogDbContext(DbContextOptions<CrewLogDbContext> options) : DbContext(options)
{
    public DbSet<DailyReport> DailyReports => Set<DailyReport>();
    public DbSet<ProcessedOperation> ProcessedOperations => Set<ProcessedOperation>();
    public DbSet<SyncConflict> SyncConflicts => Set<SyncConflict>();
    public DbSet<PhotoRecord> Photos => Set<PhotoRecord>();
    public DbSet<Crew> Crews => Set<Crew>();
    public DbSet<Device> Devices => Set<Device>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.Entity<Crew>(e =>
        {
            e.HasKey(c => c.Id);
            e.Property(c => c.Id).HasMaxLength(32);
            e.Property(c => c.Name).HasMaxLength(100);
            // 演示用参考数据，随迁移写入；ID 与手机端 kDemoCrews 一致
            e.HasData(
                new Crew("CREW-07", "North Pad Earthworks"),
                new Crew("CREW-12", "Underground Utilities"),
                new Crew("CREW-21", "Paving and Curb"));
        });

        modelBuilder.Entity<DailyReport>(e =>
        {
            e.HasKey(r => r.Id);
            e.Property(r => r.Id).ValueGeneratedNever(); // 客户端生成
            e.Property(r => r.CrewId).HasMaxLength(32);
            e.Property(r => r.Notes).HasMaxLength(ReportValidator.MaxNotesLength);
            e.Property(r => r.UpdatedByDevice).HasMaxLength(64);

            // 并发令牌：UPDATE 自动带 WHERE Version = 原值，防止并发请求互相覆盖
            e.Property(r => r.Version).IsConcurrencyToken();

            // 一个班组一天只能有一份日报，由数据库强制保证
            e.HasIndex(r => new { r.CrewId, r.ReportDate }).IsUnique();
            e.HasOne<Crew>().WithMany().HasForeignKey(r => r.CrewId).OnDelete(DeleteBehavior.Restrict);

            // List<Guid> 是“基元集合”，EF Core 自动存成一个 JSON 列

            // 明细行是日报的一部分（Owned），没有独立身份，随日报一起读写
            e.OwnsMany(r => r.Equipment, line =>
            {
                line.ToTable("ReportEquipmentLines");
                line.WithOwner().HasForeignKey("ReportId");
                line.Property(l => l.EquipmentCode).HasMaxLength(32);
                line.Property(l => l.Hours).HasPrecision(5, 2);
                line.Property(l => l.OperatorName).HasMaxLength(100);
            });
            e.OwnsMany(r => r.Materials, line =>
            {
                line.ToTable("ReportMaterialLines");
                line.WithOwner().HasForeignKey("ReportId");
                line.Property(l => l.Material).HasMaxLength(100);
                line.Property(l => l.Quantity).HasPrecision(12, 3);
                line.Property(l => l.Unit).HasMaxLength(16);
                line.Property(l => l.DeliveryTicket).HasMaxLength(50);
            });
        });

        modelBuilder.Entity<ProcessedOperation>(e =>
        {
            e.HasKey(o => o.OpId);
            e.Property(o => o.OpId).ValueGeneratedNever();
            e.Property(o => o.DeviceId).HasMaxLength(64);
            e.HasIndex(o => o.ReportId);
        });

        modelBuilder.Entity<SyncConflict>(e =>
        {
            e.HasKey(c => c.Id);
            e.Property(c => c.Id).ValueGeneratedNever();
            // 枚举存成字符串：直接查库时可读，以后调整枚举顺序也不会出错
            e.Property(c => c.Status).HasConversion<string>().HasMaxLength(20);
            e.Property(c => c.DeviceId).HasMaxLength(64);
            e.Property(c => c.ResolvedBy).HasMaxLength(100);
            e.HasIndex(c => new { c.Status, c.CreatedAt });
        });

        modelBuilder.Entity<PhotoRecord>(e =>
        {
            e.ToTable("Photos");
            e.HasKey(p => p.Id);
            e.Property(p => p.Id).ValueGeneratedNever();
            e.Property(p => p.Sha256).HasMaxLength(64).IsFixedLength();
            e.Property(p => p.ContentType).HasMaxLength(100);
            e.Property(p => p.StoragePath).HasMaxLength(260);
            e.HasIndex(p => p.ReportId);
        });

        modelBuilder.Entity<Device>(e =>
        {
            e.HasKey(d => d.Id);
            e.Property(d => d.Id).HasMaxLength(64);
            e.Property(d => d.Name).HasMaxLength(100);
            e.Property(d => d.ApiKeyHash).HasMaxLength(64).IsFixedLength();
        });
    }
}