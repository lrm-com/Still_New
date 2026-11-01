import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Immutable, content-addressed covers. Never truncate an image used by Windows.
class CoverCache {
  static final Map<String, Future<String>> _writes = {};

  static Future<String> store(Directory dir, List<int> bytes) {
    final ext = bytes.length > 3 && bytes[0] == 0xff && bytes[1] == 0xd8
        ? 'jpg' : bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50
        ? 'png' : 'img';
    final path = p.join(dir.path, '${sha256.convert(bytes)}.$ext');
    return _writes.putIfAbsent(path, () async {
      Directory? staging;
      try {
        final target = File(path);
        if (await target.exists()) return path;
        await dir.create(recursive: true);
        staging = await dir.createTemp('.cover-');
        final temp = File(p.join(staging.path, 'image'));
        await temp.writeAsBytes(bytes, flush: true);
        if (!await target.exists()) {
          try {
            await temp.rename(path);
          } on FileSystemException {
            // Another process may have published the identical content first.
            if (!await target.exists()) rethrow;
          }
        }
        return path;
      } finally {
        try {
          if (staging != null && await staging.exists()) {
            await staging.delete(recursive: true);
          }
        } finally {
          _writes.remove(path);
        }
      }
    });
  }
}
