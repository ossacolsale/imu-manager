import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'db.dart';

class ArchiveLocation {
  ArchiveLocation(this.support, {this.override});
  final Directory support;
  final String? override;
  RandomAccessFile? _lock;

  File get preference => File(p.join(support.path, 'active-archive.txt'));
  Directory get defaultRoot => Directory(p.join(support.path, 'imu-manager'));

  Future<Archive> open() async {
    if (override != null) return _load(Directory(override!), existing: false);
    if (!await preference.exists()) return _load(defaultRoot, existing: false);
    final path = await preference.readAsString();
    if (!p.isAbsolute(path))
      throw StateError('Il percorso configurato non è valido.');
    return _load(Directory(path), existing: true);
  }

  Future<Archive> switchTo(
    Directory target, {
    required bool existing,
    Archive? current,
    Uint8List? backup,
  }) async {
    if (override != null)
      throw StateError('Il percorso è impostato tramite IMU_DATA_DIR.');
    final absolute = target.absolute;
    if (current != null &&
        p.equals(
          await current.root.resolveSymbolicLinks(),
          await absolute.resolveSymbolicLinks(),
        )) {
      throw StateError('Questa cartella è già l’archivio attivo.');
    }
    if (!existing && !(await absolute.list(followLinks: false).isEmpty)) {
      throw StateError('Scegli una cartella vuota per il nuovo archivio.');
    }
    final originalLock = _lock;
    _lock = null;
    Archive? loaded;
    try {
      loaded = await _load(absolute, existing: existing);
      if (backup != null) loaded = await loaded.restore(backup);
      await support.create(recursive: true);
      final staging = File('${preference.path}.${newId()}.stage');
      try {
        await staging.writeAsString(absolute.path, flush: true);
        await staging.rename(preference.path);
      } finally {
        if (await staging.exists()) await staging.delete();
      }
    } catch (_) {
      await loaded?.close();
      await _lock?.close();
      _lock = originalLock;
      rethrow;
    }
    await current?.close();
    await originalLock?.close();
    return loaded;
  }

  Future<Archive> _load(Directory root, {required bool existing}) async {
    if (existing && !await root.exists())
      throw StateError('La cartella scelta non è disponibile.');
    await root.create(recursive: true);
    final lock = await File(
      p.join(root.path, '.imu-manager.lock'),
    ).open(mode: FileMode.append);
    try {
      try {
        await lock.lock(FileLock.exclusive);
      } on FileSystemException {
        throw StateError(
          'La cartella è già in uso o il supporto non consente il blocco del database.',
        );
      }
      final archive = await Archive.open(root, existingOnly: existing);
      _lock = lock;
      return archive;
    } catch (_) {
      await lock.close();
      rethrow;
    }
  }

  Future<void> close() async {
    await _lock?.close();
    _lock = null;
  }
}
