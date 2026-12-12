import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// File-system helpers shared by the V2 cache store.

final RegExp _safeSegment = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$');

/// Whether [value] can be used as one directory or file-name segment on
/// every platform: ASCII letters, digits, `.`, `_` and `-`, at most 128
/// characters, not starting with a dot.
bool isSafePathSegment(String value) =>
    _safeSegment.hasMatch(value) && !value.contains('..');

/// Returns [value] unchanged when it is a safe path segment, otherwise
/// throws [ArgumentError]. Keys reach the file system only through this.
String requireSafePathSegment(String value, String name) {
  if (!isSafePathSegment(value)) {
    throw ArgumentError.value(value, name, 'is not a safe path segment');
  }
  return value;
}

/// A safe title key for any media identity string (for example
/// `movie:tt0111161` or `series:1399:1:3`): a short readable prefix plus the
/// first 16 hex characters of its SHA-1.
String titleKeyFor(String mediaIdentity) {
  final digest = sha1.convert(utf8.encode(mediaIdentity)).toString();
  final readable = mediaIdentity
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final prefix = readable.length > 40 ? readable.substring(0, 40) : readable;
  return prefix.isEmpty
      ? 't-${digest.substring(0, 16)}'
      : '$prefix-${digest.substring(0, 16)}';
}

final Random _tempRandom = Random();

/// Writes [contents] to [target] atomically: the bytes go to a temporary
/// file in the same directory, are flushed, and the temporary file is then
/// renamed over [target]. A crash leaves either the old or the new file,
/// never a torn one. A stale temporary file may be left behind; it never
/// shadows [target]. [beforeWrite] runs on the empty temporary file before
/// any content is written (to restrict its permissions, for example).
Future<void> writeFileAtomically(
  File target,
  String contents, {
  Future<void> Function(File temp)? beforeWrite,
}) async {
  await target.parent.create(recursive: true);
  final suffix = '${DateTime.now().microsecondsSinceEpoch}-'
      '${_tempRandom.nextInt(1 << 32)}';
  final temp = File('${target.path}.tmp-$suffix');
  try {
    if (beforeWrite != null) {
      await temp.create(exclusive: true);
      await beforeWrite(temp);
    }
    final handle = await temp.open(mode: FileMode.write);
    try {
      await handle.writeFrom(utf8.encode(contents));
      await handle.flush();
    } finally {
      await handle.close();
    }
    await temp.rename(target.path);
  } catch (_) {
    try {
      if (await temp.exists()) await temp.delete();
    } catch (_) {
      // Best effort: the temporary file is ignored by readers anyway.
    }
    rethrow;
  }
}

/// Whether [name] is a temporary file left by [writeFileAtomically].
bool isAtomicTempFileName(String name) => name.contains('.tmp-');

/// Total size in bytes of the regular files under [directory], or 0 when it
/// does not exist.
Future<int> directorySizeBytes(Directory directory) async {
  if (!await directory.exists()) return 0;
  var total = 0;
  await for (final entity
      in directory.list(recursive: true, followLinks: false)) {
    if (entity is File) {
      try {
        total += await entity.length();
      } on FileSystemException {
        // Removed while scanning.
      }
    }
  }
  return total;
}
