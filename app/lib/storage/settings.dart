import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../imu/presentation.dart';
import 'db.dart';
import 'location.dart';

class ArchiveSettings extends StatefulWidget {
  const ArchiveSettings(this.preferences, this.archive, {super.key});
  final ArchiveLocation preferences;
  final Archive? archive;
  @override
  State<ArchiveSettings> createState() => _ArchiveSettingsState();
}

class _ArchiveSettingsState extends State<ArchiveSettings> {
  bool busy = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Archivio dati')),
    body: PageBody(
      title: 'Dove sono i tuoi dati?',
      child: Panel(
        children: [
          if (widget.archive case final Archive archive) ...[
            SelectableText(archive.root.absolute.path),
            TextButton.icon(
              onPressed: busy ? null : () => openFolder(archive.root),
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Apri cartella'),
            ),
          ],
          if (widget.preferences.override != null)
            const Text('Il percorso è impostato tramite IMU_DATA_DIR.')
          else ...[
            const Text(
              'Puoi usare una cartella locale, sincronizzata o rimovibile. Aprila su un solo dispositivo alla volta e chiudi l’app prima della sincronizzazione.',
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: busy ? null : () => select('existing'),
              child: const Text('Apri un archivio esistente'),
            ),
            OutlinedButton(
              onPressed: busy ? null : () => select('new'),
              child: const Text('Crea un archivio separato'),
            ),
            if (widget.archive != null)
              OutlinedButton(
                onPressed: busy ? null : () => select('move'),
                child: const Text('Sposta l’archivio attivo'),
              ),
            OutlinedButton(
              onPressed: busy ? null : () => select('restore'),
              child: const Text('Ripristina un backup in un’altra cartella'),
            ),
          ],
          if (busy) const LinearProgressIndicator(),
        ],
      ),
    ),
  );

  Future<void> openFolder(Directory root) async {
    try {
      if (!await launchUrl(
        Uri.directory(root.absolute.path),
        mode: LaunchMode.externalApplication,
      )) {
        throw StateError('Apri il percorso mostrato con il tuo file manager.');
      }
    } catch (e) {
      if (mounted) await showProblem(context, e);
    }
  }

  Future<void> select(String action) async {
    setState(() => busy = true);
    try {
      XFile? file;
      if (action == 'restore') {
        file = await openFile(
          acceptedTypeGroups: const [
            XTypeGroup(label: 'Backup IMU Manager', extensions: ['imubackup']),
          ],
        );
        if (file == null) return;
        if (await file.length() > 100 * 1024 * 1024)
          throw StateError('Il backup supera la dimensione supportata.');
      }
      final directory = await getDirectoryPath();
      if (directory == null || !mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Usare questa cartella?'),
          content: Text(
            action == 'move'
                ? '$directory\nLa cartella di origine resta disponibile come copia.'
                : directory,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Annulla'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Usa cartella'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      final backup = switch (action) {
        'move' => await widget.archive!.backup(),
        'restore' => await file!.readAsBytes(),
        _ => null,
      };
      final updated = await widget.preferences.switchTo(
        Directory(directory),
        current: widget.archive,
        existing: action == 'existing',
        backup: backup,
      );
      if (mounted) Navigator.pop(context, updated);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
