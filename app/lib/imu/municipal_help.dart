import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../native/engine.dart';
import 'municipal_contribution.dart';
import 'presentation.dart';

Future<String> applicationVersion() async =>
    RegExp(
      r'^version:\s*([^+\s]+)',
      multiLine: true,
    ).firstMatch(await rootBundle.loadString('pubspec.yaml'))?.group(1) ??
    '—';

class MunicipalHelp extends StatefulWidget {
  const MunicipalHelp({
    super.key,
    required this.name,
    required this.code,
    required this.year,
    required this.gaps,
    required this.sources,
    required this.bundle,
    this.allowSimulation = false,
  });
  final String name, code;
  final int year;
  final List<String> gaps, sources;
  final Json bundle;
  final bool allowSimulation;

  @override
  State<MunicipalHelp> createState() => _MunicipalHelpState();
}

class _MunicipalHelpState extends State<MunicipalHelp> {
  late final report = applicationVersion().then(
    (version) => municipalReport(
      name: widget.name,
      code: widget.code,
      year: widget.year,
      version: version,
      gaps: widget.gaps,
      sources: widget.sources,
    ),
  );
  final answer = TextEditingController();
  MunicipalContribution? contribution;
  bool busy = false;

  @override
  void dispose() {
    answer.dispose();
    super.dispose();
  }

  Uri issue(String body) =>
      Uri.https('github.com', '/ossacolsale/imu-manager/issues/new', {
        'title': 'Regole IMU ${widget.name} (${widget.code}) · ${widget.year}',
        'body': body,
      });

  Future<void> copy(String text, String feedback) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(feedback)));
  }

  Future<void> launch(Uri url, String fallback) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The public report remains available without a browser or mail client.
    }
    await copy(fallback, 'Testo copiato.');
  }

  Future<void> validate({bool fromFile = false}) async {
    setState(() => busy = true);
    try {
      if (fromFile) {
        final file = await openFile(
          acceptedTypeGroups: const [
            XTypeGroup(label: 'Contributo JSON', extensions: ['json']),
          ],
        );
        if (file == null) return;
        if (await file.length() > 512 * 1024)
          throw StateError('Contributo troppo grande.');
        final body = await file.readAsString();
        if (!mounted) return;
        answer.text = body;
      }
      final verified = await MunicipalContribution.validate(
        answer.text,
        widget.bundle,
        expectedCode: widget.code,
        expectedYear: widget.year,
      );
      if (mounted) setState(() => contribution = verified);
    } catch (error) {
      if (mounted) {
        setState(() => contribution = null);
        await showProblem(
          context,
          error is FormatException
              ? StateError('Inserisci il solo oggetto JSON del contributo.')
              : error,
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> export(MunicipalContribution data) async {
    final path = await getSaveLocation(
      suggestedName: '${data.code}-${data.year}.json',
    );
    if (path == null) return;
    await File(path.path).writeAsString(data.text, flush: true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Segnala o proponi regole')),
    body: FutureBuilder(
      future: report,
      builder: (context, snapshot) {
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final publicReport = snapshot.data!;
        return PageBody(
          title: '${widget.name} · ${widget.year}',
          caption:
              'Il messaggio comprende i dati del Comune, le lacune e le fonti pubbliche.',
          child: Panel(
            children: [
              SelectableText(publicReport),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => launch(
                      Uri(
                        scheme: 'mailto',
                        path: municipalContributionEmail,
                        query: Uri(
                          queryParameters: {
                            'subject':
                                'Regole IMU ${widget.code} ${widget.year}',
                            'body': publicReport,
                          },
                        ).query.replaceAll('+', '%20'),
                      ),
                      publicReport,
                    ),
                    child: const Text('Segnala via email'),
                  ),
                  OutlinedButton(
                    onPressed: () => launch(issue(publicReport), publicReport),
                    child: const Text('Apri segnalazione su GitHub'),
                  ),
                  TextButton(
                    onPressed: () =>
                        copy(publicReport, 'Segnalazione copiata.'),
                    child: const Text('Copia segnalazione'),
                  ),
                ],
              ),
              const Divider(),
              Text(
                'Contributo assistito',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Text(
                'Verifica gli atti prima di proporre il contributo. I contributi validati sono utilizzabili in simulazione.',
              ),
              OutlinedButton(
                onPressed: () async {
                  final example = await rootBundle.loadString(
                    'assets/municipal-example.json',
                  );
                  final known = (widget.bundle['rates'] as List)
                      .cast<Json>()
                      .where(
                        (row) =>
                            row['comune'] == widget.code &&
                            row['year'] == widget.year,
                      )
                      .toList();
                  await copy(
                    municipalPrompt(publicReport, known, example),
                    'Prompt copiato.',
                  );
                },
                child: const Text('Copia prompt per un assistente AI'),
              ),
              TextField(
                controller: answer,
                minLines: 5,
                maxLines: 12,
                decoration: const InputDecoration(
                  labelText: 'Incolla la risposta JSON',
                ),
                onChanged: (_) {
                  if (contribution != null) setState(() => contribution = null);
                },
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: busy ? null : () => validate(fromFile: true),
                    child: const Text('Importa file JSON'),
                  ),
                  FilledButton(
                    onPressed: busy ? null : validate,
                    child: const Text('Verifica contributo'),
                  ),
                ],
              ),
              if (contribution case final MunicipalContribution data) ...[
                Text(
                  '${data.passed} casi sintetici verificati · ${data.document['license']}',
                ),
                for (final entry in (data.document['coverage'] as Json).entries)
                  ListTile(
                    title: Text(entry.key),
                    subtitle: Text(entry.value as String),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => export(data),
                      child: const Text('Esporta JSON'),
                    ),
                    TextButton(
                      onPressed: () => launch(
                        issue(
                          '$publicReport\n\nAllega il file JSON verificato.',
                        ),
                        publicReport,
                      ),
                      child: const Text('Proponi su GitHub'),
                    ),
                    TextButton(
                      onPressed: () => launch(
                        Uri(
                          scheme: 'mailto',
                          path: municipalContributionEmail,
                          query: Uri(
                            queryParameters: {
                              'subject':
                                  'Contributo IMU ${widget.code} ${widget.year}',
                              'body':
                                  '$publicReport\n\nAllega il file JSON verificato.',
                            },
                          ).query.replaceAll('+', '%20'),
                        ),
                        publicReport,
                      ),
                      child: const Text('Proponi via email'),
                    ),
                    if (widget.allowSimulation)
                      FilledButton(
                        onPressed: () => Navigator.pop(context, data),
                        child: const Text('Usa in simulazione'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    ),
  );
}
