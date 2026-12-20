// 领域模型：与数据库、网络都无关的纯 Dart 类。
// 界面、仓储、同步引擎之间传递的都是这些对象。

/// 日报在本机的同步状态
enum SyncStatus {
  draft, // 草稿：只在本机，未提交
  pending, // 已提交，等待同步
  synced, // 服务器已确认
  conflict, // 服务器返回版本冲突，等待人工处理
  failed, // 服务器拒绝（如校验失败），不会自动重试
}

/// 一行设备工时
class EquipmentLine {
  const EquipmentLine({
    required this.equipmentCode,
    required this.hours,
    this.operatorName = '',
  });

  final String equipmentCode;
  final double hours;
  final String operatorName;

  Map<String, Object?> toJson() => {
        'equipmentCode': equipmentCode,
        'hours': hours,
        'operatorName': operatorName,
      };
}

/// 一行材料进场
class MaterialLine {
  const MaterialLine({
    required this.material,
    required this.quantity,
    required this.unit,
    this.deliveryTicket = '',
  });

  final String material;
  final double quantity;
  final String unit;
  final String deliveryTicket;

  Map<String, Object?> toJson() => {
        'material': material,
        'quantity': quantity,
        'unit': unit,
        'deliveryTicket': deliveryTicket,
      };
}

/// 一张现场照片。fileName 是相对于照片目录的文件名，不是完整路径
class ReportPhoto {
  const ReportPhoto({
    required this.id,
    required this.fileName,
    required this.sha256,
    required this.sizeBytes,
  });

  /// 客户端生成的 UUID，也是上传时的幂等键
  final String id;
  final String fileName;
  final String sha256;
  final int sizeBytes;
}



/// 一份完整的日报（表头 + 明细行）
class DailyReport {
  const DailyReport({
    required this.id,
    required this.crewId,
    required this.reportDate,
    this.notes = '',
    this.equipment = const [],
    this.materials = const [],
    this.photos = const [],
    this.syncStatus = SyncStatus.draft,
    this.serverVersion,
    required this.localUpdatedAt,
  });

  /// 客户端生成的 UUID，离线时就能被照片、发件箱引用
  final String id;
  final String crewId;

  /// 日期字符串 YYYY-MM-DD，不带时区，避免跨时区时日期漂移
  final String reportDate;
  final String notes;
  final List<EquipmentLine> equipment;
  final List<MaterialLine> materials;
  final List<ReportPhoto> photos;

  final SyncStatus syncStatus;

  /// 服务器确认过的版本号；从未同步过则为 null
  final int? serverVersion;

  /// 只用于界面显示，不参与排序和冲突判断
  final DateTime localUpdatedAt;

  static final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// 只复制业务字段。同步相关字段（状态、版本号）不能从这里改，
  /// 防止界面代码误改同步状态。
  DailyReport copyWith({
    String? crewId,
    String? reportDate,
    String? notes,
    List<EquipmentLine>? equipment,
    List<MaterialLine>? materials,
    List<ReportPhoto>? photos,
  }) =>
      DailyReport(
        id: id,
        crewId: crewId ?? this.crewId,
        reportDate: reportDate ?? this.reportDate,
        notes: notes ?? this.notes,
        equipment: equipment ?? this.equipment,
        materials: materials ?? this.materials,
        syncStatus: syncStatus,
        serverVersion: serverVersion,
        localUpdatedAt: localUpdatedAt,
        photos: photos ?? this.photos,
      );

  /// 设置同步相关字段。只应由仓储和同步引擎调用。
  DailyReport withSyncState({
    required SyncStatus status,
    required int? serverVersion,
    required DateTime localUpdatedAt,
  }) =>
      DailyReport(
        id: id,
        crewId: crewId,
        reportDate: reportDate,
        notes: notes,
        equipment: equipment,
        materials: materials,
        syncStatus: status,
        serverVersion: serverVersion,
        localUpdatedAt: localUpdatedAt,
        photos: photos,
      );

  /// 提交前校验，返回英文错误信息；空列表表示通过。保存草稿时不调用。
  List<String> validate() {
    final errors = <String>[];
    if (crewId.trim().isEmpty) {
      errors.add('Crew is required.');
    }
    if (!_datePattern.hasMatch(reportDate)) {
      errors.add('Report date must be in YYYY-MM-DD format.');
    }
    for (var i = 0; i < equipment.length; i++) {
      final line = equipment[i];
      if (line.equipmentCode.trim().isEmpty) {
        errors.add('Equipment line ${i + 1}: equipment is required.');
      }
      if (line.hours <= 0 || line.hours > 24) {
        errors.add('Equipment line ${i + 1}: hours must be greater than 0 and at most 24.');
      }
    }
    for (var i = 0; i < materials.length; i++) {
      final line = materials[i];
      if (line.material.trim().isEmpty) {
        errors.add('Material line ${i + 1}: material is required.');
      }
      if (line.quantity <= 0) {
        errors.add('Material line ${i + 1}: quantity must be greater than 0.');
      }
      if (line.unit.trim().isEmpty) {
        errors.add('Material line ${i + 1}: unit is required.');
      }
    }
    return errors;
  }

  /// 发给服务器的日报内容。不含 baseVersion：它单独存在发件箱里，
  /// 由同步引擎在发送时补上（方便“变基”）。
  Map<String, Object?> toSyncPayload() => {
        'crewId': crewId,
        'reportDate': reportDate,
        'notes': notes,
        'equipment': [for (final e in equipment) e.toJson()],
        'materials': [for (final m in materials) m.toJson()],
        'photoIds': [for (final p in photos) p.id], // 照片在 12/21 接入
      };

  /// 把 DateTime 格式化为 YYYY-MM-DD（只取年月日）
  static String formatDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

/// 列表页只需要表头信息，不必加载明细行
class ReportSummary {
  const ReportSummary({
    required this.id,
    required this.crewId,
    required this.reportDate,
    required this.syncStatus,
    required this.localUpdatedAt,
  });

  final String id;
  final String crewId;
  final String reportDate;
  final SyncStatus syncStatus;
  final DateTime localUpdatedAt;
}

/// 提交时校验不通过
class ReportValidationException implements Exception {
  ReportValidationException(this.errors);

  final List<String> errors;

  @override
  String toString() => 'ReportValidationException: ${errors.join(' ')}';
}


/// 服务器在 409 冲突响应里发回的日报副本（对应服务端的 ReportDto）
class ServerReportCopy {
  const ServerReportCopy({
    required this.version,
    required this.crewId,
    required this.reportDate,
    required this.notes,
    required this.equipment,
    required this.materials,
    required this.photoIds,
    required this.updatedAt,
    required this.updatedByDevice,
  });

  /// 宽松解析：字段缺失时给默认值，不让一个异常的服务器响应把冲突页弄崩
  factory ServerReportCopy.fromJson(Map<String, dynamic> json) => ServerReportCopy(
        version: (json['version'] as num?)?.toInt() ?? 0,
        crewId: json['crewId'] as String? ?? '',
        reportDate: json['reportDate'] as String? ?? '',
        notes: json['notes'] as String? ?? '',
        equipment: [
          for (final e in (json['equipment'] as List? ?? const []))
            EquipmentLine(
              equipmentCode: e['equipmentCode'] as String? ?? '',
              hours: (e['hours'] as num?)?.toDouble() ?? 0,
              operatorName: e['operatorName'] as String? ?? '',
            ),
        ],
        materials: [
          for (final m in (json['materials'] as List? ?? const []))
            MaterialLine(
              material: m['material'] as String? ?? '',
              quantity: (m['quantity'] as num?)?.toDouble() ?? 0,
              unit: m['unit'] as String? ?? '',
              deliveryTicket: m['deliveryTicket'] as String? ?? '',
            ),
        ],
        photoIds: [for (final p in (json['photoIds'] as List? ?? const [])) p as String],
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
        updatedByDevice: json['updatedByDevice'] as String? ?? '',
      );

  final int version;
  final String crewId;
  final String reportDate;
  final String notes;
  final List<EquipmentLine> equipment;
  final List<MaterialLine> materials;
  final List<String> photoIds;
  final DateTime? updatedAt;
  final String updatedByDevice;
}

/// 一份处于冲突状态的日报：本地版本 + 服务器的答复
class ReportConflict {
  const ReportConflict({
    required this.local,
    required this.kind,
    this.serverVersion,
    this.server,
  });

  final DailyReport local;

  /// 'version-conflict'、'duplicate-crew-day'，或旧数据里的 'unknown'
  final String kind;
  final int? serverVersion;

  /// 只有版本冲突才有
  final ServerReportCopy? server;

  bool get isDuplicateCrewDay => kind == 'duplicate-crew-day';
}