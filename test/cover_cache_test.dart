import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:still/services/cover_cache.dart';

void main() {
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('still-cover-'));
  tearDown(() async => root.delete(recursive: true));

  test('identical content reuses the existing file without rewriting', () async {
    final bytes = [0xff, 0xd8, 0xff, 1, 2, 3];
    final path = await CoverCache.store(root, bytes);
    final file = File(path);
    final before = await file.lastModified();
    expect(await CoverCache.store(root, bytes), path);
    expect(await file.lastModified(), before);
    expect(await file.readAsBytes(), bytes);
    expect(path.endsWith('.jpg'), isTrue);
  });

  test('changed content gets a new path and preserves the old image', () async {
    final old = await CoverCache.store(root, [0x89, 0x50, 0x4e, 0x47, 1]);
    final next = await CoverCache.store(root, [0x89, 0x50, 0x4e, 0x47, 2]);
    expect(next, isNot(old));
    expect(await File(old).readAsBytes(), [0x89, 0x50, 0x4e, 0x47, 1]);
    expect(next.endsWith('.png'), isTrue);
  });

  test('concurrent writers share one complete result and leave no staging files', () async {
    final results = await Future.wait(List.generate(20,
        (_) => CoverCache.store(root, [1, 2, 3, 4])));
    expect(results.toSet(), hasLength(1));
    expect(await File(results.first).readAsBytes(), [1, 2, 3, 4]);
    expect(await root.list().length, 1);
  });

  test('write failure does not poison subsequent attempts', () async {
    final obstruction = File('${root.path}/covers');
    await obstruction.writeAsString('not a directory');
    final dir = Directory(obstruction.path);
    await expectLater(CoverCache.store(dir, [1, 2, 3]), throwsA(isA<FileSystemException>()));
    await obstruction.delete();
    final path = await CoverCache.store(dir, [1, 2, 3]);
    expect(await File(path).readAsBytes(), [1, 2, 3]);
  });
}
