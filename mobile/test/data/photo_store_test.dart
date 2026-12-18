import 'dart:io';
import 'dart:typed_data';

import 'package:crewlog/data/photos/photo_store.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;
  late PhotoStore store;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('crewlog_photos_');
    store = PhotoStore(Directory('${tempDir.path}/photos'), newId: () => 'photo-1');
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  test('saves bytes to disk and records hash and size', () async {
    final bytes = Uint8List.fromList(List.generate(1000, (i) => i % 256));

    final photo = await store.save(bytes);

    expect(photo.fileName, 'photo-1.jpg');
    expect(photo.sizeBytes, 1000);
    expect(photo.sha256, crypto.sha256.convert(bytes).toString());
    expect(await store.fileFor(photo.fileName).readAsBytes(), bytes);
  });

  test('delete removes the file and tolerates a missing file', () async {
    final photo = await store.save(Uint8List.fromList([1, 2, 3]));

    await store.delete(photo.fileName);
    await store.delete(photo.fileName); // 第二次删除不应报错

    expect(await store.fileFor(photo.fileName).exists(), isFalse);
  });
}