import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../domain/report.dart';

/// 照片文件的读写。只管磁盘，不碰数据库。
class PhotoStore {
  PhotoStore(this.directory, {String Function()? newId})
      : _newId = newId ?? const Uuid().v4;

  /// 照片目录（App 里是 应用支持目录/photos，测试里是临时目录）
  final Directory directory;
  final String Function() _newId;

  /// 保存一张已经压缩好的图片，返回照片元数据（此时还没有写数据库）
  Future<ReportPhoto> save(Uint8List bytes) async {
    await directory.create(recursive: true);
    final id = _newId();
    final fileName = '$id.jpg';
    // flush: true 确保写到磁盘再返回，避免断电后得到半个文件
    await fileFor(fileName).writeAsBytes(bytes, flush: true);
    return ReportPhoto(
      id: id,
      fileName: fileName,
      sha256: crypto.sha256.convert(bytes).toString(),
      sizeBytes: bytes.length,
    );
  }

  /// 由文件名得到文件对象
  File fileFor(String fileName) => File(p.join(directory.path, fileName));

  /// 删除文件；文件不存在也不报错（重复删除是安全的）
  Future<void> delete(String fileName) async {
    final file = fileFor(fileName);
    if (await file.exists()) {
      await file.delete();
    }
  }
}