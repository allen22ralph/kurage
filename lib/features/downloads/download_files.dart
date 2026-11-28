import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// A download's file wherever it is: a path, or (a folder picked with
/// Android's own picker) a `content://` document, which is made, written
/// and read through Android (no storage permission needed).
abstract final class DownloadFiles {
  static const _saf = MethodChannel('jellyfin_client/saf');

  static bool isDocument(String location) => location.startsWith('content://');

  /// Where [name] goes in [folder] (a path, or an Android folder's address),
  /// inside [sub] (folders separated by `/`, made as needed).
  static Future<String> place(String folder, String sub, String name) async {
    if (isDocument(folder)) {
      return (await _saf.invokeMethod<String>('place', {'tree': folder, 'sub': sub, 'name': name}))!;
    }
    final dir = Directory([folder, ...sub.split('/').where((p) => p.isNotEmpty)].join(Platform.pathSeparator));
    await dir.create(recursive: true);
    return '${dir.path}${Platform.pathSeparator}$name';
  }

  /// Whether [location] is in [folder].
  static bool isIn(String location, String folder) =>
      isDocument(folder) ? location.startsWith(folder) : File(location).path.startsWith(folder);

  /// Its size; 0 when it isn't there.
  static Future<int> length(String location) async {
    if (isDocument(location)) return await _saf.invokeMethod<int>('length', location) ?? 0;
    final f = File(location);
    return await f.exists() ? f.length() : 0;
  }

  /// Without asking the disk (an Android document: taken as there).
  static bool existsSync(String location) => isDocument(location) || File(location).existsSync();

  static Future<DownloadWriter> open(String location, {required bool append}) async {
    if (!isDocument(location)) return _FileWriter(File(location).openWrite(mode: append ? FileMode.append : FileMode.write));
    final handle = await _saf.invokeMethod<int>('openWrite', {'uri': location, 'append': append});
    return _DocumentWriter(handle!);
  }

  static Future<void> delete(String location) async {
    if (isDocument(location)) {
      await _saf.invokeMethod<bool>('delete', location);
    } else {
      final f = File(location);
      if (await f.exists()) await f.delete();
    }
  }

  static Stream<List<int>> read(String location) async* {
    if (!isDocument(location)) {
      yield* File(location).openRead();
      return;
    }
    final handle = await _saf.invokeMethod<int>('openRead', location);
    try {
      while (true) {
        final bytes = await _saf.invokeMethod<Uint8List>('read', handle);
        if (bytes == null) break;
        yield bytes;
      }
    } finally {
      await _saf.invokeMethod<void>('closeRead', handle);
    }
  }

  /// Moves [from] to [to] (a rename when both are on the same disk, else a
  /// copy, then the old one goes), telling [onBytes] as it copies.
  static Future<void> move(String from, String to, {void Function(int bytes)? onBytes}) async {
    if (!isDocument(from) && !isDocument(to)) {
      try {
        await File(from).rename(to);
        onBytes?.call(await File(to).length());
        return;
      } on FileSystemException {
        // Another disk: copy below.
      }
    }
    final out = await open(to, append: false);
    try {
      await for (final chunk in read(from)) {
        await out.add(chunk);
        onBytes?.call(chunk.length);
      }
    } finally {
      await out.close();
    }
    await delete(from);
  }
}

/// Writes a download's bytes, in order.
abstract class DownloadWriter {
  Future<void> add(List<int> bytes);
  Future<void> close();
}

class _FileWriter implements DownloadWriter {
  _FileWriter(this._sink);

  final IOSink _sink;

  @override
  Future<void> add(List<int> bytes) async => _sink.add(bytes);

  @override
  Future<void> close() => _sink.close();
}

/// Gathers bytes and sends them to Android half a megabyte at a time (each
/// send crosses into Android's side, so not for every small piece).
class _DocumentWriter implements DownloadWriter {
  _DocumentWriter(this._handle);

  static const _saf = MethodChannel('jellyfin_client/saf');
  static const _chunk = 512 * 1024;

  final int _handle;
  final _buffer = BytesBuilder(copy: false);

  @override
  Future<void> add(List<int> bytes) async {
    _buffer.add(bytes);
    if (_buffer.length >= _chunk) await _flush();
  }

  Future<void> _flush() async {
    if (_buffer.isEmpty) return;
    await _saf.invokeMethod<void>('write', {'handle': _handle, 'bytes': _buffer.takeBytes()});
  }

  @override
  Future<void> close() async {
    try {
      await _flush();
    } finally {
      await _saf.invokeMethod<void>('closeWrite', _handle);
    }
  }
}

/// A name a folder accepts, from a title: no \ / : * ? " < > |, not too long.
String safeFileName(String name) {
  final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  final short = cleaned.length > 120 ? cleaned.substring(0, 120).trim() : cleaned;
  // Windows won't take a name ending in a dot or space.
  return short.replaceAll(RegExp(r'[. ]+$'), '');
}
