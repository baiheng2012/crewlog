import 'package:drift/drift.dart';

import '../../domain/report.dart';

/// 发件箱中一条操作的状态
enum OutboxState {
  queued, // 等待发送，可以被合并
  inFlight, // 已发出、等待响应，不可再修改
  done, // 服务器已确认（保留一段时间便于排查）
}


enum PhotoUploadStatus { pending, uploaded, failed }

// 用 @DataClassName 给生成的行类改名，避免和领域模型 DailyReport 重名

/// 日报表头：一份日报一行
@DataClassName('DailyReportRow')
class DailyReports extends Table {
  TextColumn get id => text()();
  TextColumn get crewId => text()();
  TextColumn get reportDate => text().withLength(min: 10, max: 10)();
  TextColumn get notes => text().withDefault(const Constant(''))();
  // textEnum：以枚举名字符串存储，数据库里直接可读
  TextColumn get syncStatus => textEnum<SyncStatus>()();
  IntColumn get serverVersion => integer().nullable()();
  DateTimeColumn get localUpdatedAt => dateTime()();

  // ---- 冲突信息（schema v3）：服务器返回 409 时写入，处理冲突后清空 ----
  // 'version-conflict' 或 'duplicate-crew-day'
  TextColumn get conflictKind => text().nullable()();
  // 冲突时服务器上的版本号：“保留我的”就以它为基准重新提交
  IntColumn get conflictServerVersion => integer().nullable()();
  // 服务器当前日报的 JSON 副本：对比页显示用，“采用服务器的”时用它覆盖本地
  TextColumn get conflictServerCopy => text().nullable()();


  @override
  Set<Column> get primaryKey => {id};
}

/// 设备工时行。主键是 (日报ID, 行序号)，不需要单独的行 ID
@DataClassName('EquipmentLineRow')
class ReportEquipment extends Table {
  TextColumn get reportId =>
      text().references(DailyReports, #id, onDelete: KeyAction.cascade)();
  IntColumn get sortOrder => integer()();
  TextColumn get equipmentCode => text()();
  RealColumn get hours => real()();
  TextColumn get operatorName => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {reportId, sortOrder};
}

/// 材料进场行
@DataClassName('MaterialLineRow')
class ReportMaterials extends Table {
  TextColumn get reportId =>
      text().references(DailyReports, #id, onDelete: KeyAction.cascade)();
  IntColumn get sortOrder => integer()();
  TextColumn get material => text()();
  RealColumn get quantity => real()();
  TextColumn get unit => text()();
  TextColumn get deliveryTicket => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {reportId, sortOrder};
}

/// 发件箱：每行是一次待发送的“提交日报”操作
@DataClassName('OutboxEntry')
class Outbox extends Table {
  // 自增序号决定发送顺序
  IntColumn get seq => integer().autoIncrement()();
  // 幂等键：服务器靠它识别重复请求
  TextColumn get opId => text().unique()();
  TextColumn get reportId => text().references(DailyReports, #id)();
  // 提交时的日报快照（JSON），不含 baseVersion
  TextColumn get payloadJson => text()();
  // 入队时已知的服务器版本号；null 表示新日报
  IntColumn get baseVersion => integer().nullable()();
  TextColumn get state => textEnum<OutboxState>()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  DateTimeColumn get nextAttemptAt => dateTime().nullable()();
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
}

/// 现场照片。文件在磁盘上，这里只存元数据
@DataClassName('PhotoRow')
class Photos extends Table {
  TextColumn get id => text()();
  TextColumn get reportId =>
      text().references(DailyReports, #id, onDelete: KeyAction.cascade)();
  // 只存文件名，运行时拼上照片目录（iOS 的沙盒绝对路径会变）
  TextColumn get fileName => text()();
  TextColumn get sha256 => text()();
  IntColumn get sizeBytes => integer()();
  IntColumn get sortOrder => integer()();
  TextColumn get uploadStatus => textEnum<PhotoUploadStatus>()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}