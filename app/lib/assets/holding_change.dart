import 'package:flutter/material.dart';

import '../imu/presentation.dart';
import '../native/engine.dart';
import '../storage/db.dart';
import 'holdings.dart';

class HoldingChange extends StatefulWidget {
  const HoldingChange(this.archive, this.asset, this.periods, {super.key});
  final Archive archive;
  final Json asset;
  final List<Json> periods;

  @override
  State<HoldingChange> createState() => _HoldingChangeState();
}

class _HoldingChangeState extends State<HoldingChange> {
  late final people = widget.archive.people();
  late String? selected = widget.periods.length == 1
      ? widget.periods.single['id'] as String
      : null;
  String event = 'sale';
  String? buyer, right, usage;
  String fraction = '';
  DateTime? date;
  bool busy = false, changed = false;

  bool get transfers => ['sale', 'donation', 'inheritance'].contains(event);
  Json? get period =>
      widget.periods.where((t) => t['id'] == selected).firstOrNull;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Registra variazione')),
    body: PageBody(
      title: 'Cosa è cambiato?',
      child: Panel(
        children: [
          DropdownButtonFormField<String>(
            initialValue: event,
            decoration: const InputDecoration(labelText: 'Evento'),
            items: const [
              DropdownMenuItem(
                value: 'sale',
                child: Text('Vendita o acquisto di una quota'),
              ),
              DropdownMenuItem(value: 'donation', child: Text('Donazione')),
              DropdownMenuItem(
                value: 'inheritance',
                child: Text('Successione con quote già definite'),
              ),
              DropdownMenuItem(
                value: 'right',
                child: Text('Variazione del diritto'),
              ),
              DropdownMenuItem(
                value: 'use',
                child: Text('Cambio di residenza o utilizzo'),
              ),
            ],
            onChanged: busy
                ? null
                : (v) => setState(() {
                    event = v!;
                    buyer = null;
                  }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: selected,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: transfers
                  ? 'Chi cede la quota?'
                  : 'Quale periodo cambia?',
            ),
            items: [
              for (final p in widget.periods)
                DropdownMenuItem(
                  value: p['id'] as String,
                  child: Text(
                    '${p['first']} ${p['last']} · dal ${p['valid_from']}',
                  ),
                ),
            ],
            onChanged: busy
                ? null
                : (v) => setState(() {
                    selected = v;
                    date = null;
                    buyer = null;
                  }),
          ),
          if (transfers) ...[
            const SizedBox(height: 12),
            FutureBuilder(
              future: people,
              builder: (_, snapshot) => DropdownButtonFormField<String>(
                key: ValueKey(selected),
                initialValue: buyer ?? '',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Chi acquista?'),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('Persona fuori dall’archivio'),
                  ),
                  for (final p in snapshot.data ?? <Json>[])
                    if (p['id'] != period?['persona'])
                      DropdownMenuItem(
                        value: p['id'] as String,
                        child: Text('${p['first']} ${p['last']}'),
                      ),
                ],
                onChanged: busy
                    ? null
                    : (v) => setState(() => buyer = v == '' ? null : v),
              ),
            ),
            const SizedBox(height: 12),
            input(
              'Quota trasferita',
              help:
                  'Inserisci 1/2 oppure 50%. La quota si riferisce all’intero immobile.',
              set: (v) => fraction = v.trim(),
            ),
          ],
          if (event == 'right')
            DropdownButtonFormField<String>(
              initialValue: right,
              decoration: const InputDecoration(
                labelText: 'Qual è il nuovo diritto?',
              ),
              items: [
                for (final r in rights.entries)
                  DropdownMenuItem(value: r.key, child: Text(r.value)),
              ],
              onChanged: busy ? null : (v) => right = v,
            ),
          if (event == 'use')
            DropdownButtonFormField<String>(
              initialValue: usage,
              decoration: const InputDecoration(
                labelText: 'Come è utilizzato ora?',
              ),
              items: [
                for (final u in usages.entries)
                  DropdownMenuItem(value: u.key, child: Text(u.value)),
              ],
              onChanged: busy ? null : (v) => usage = v,
            ),
          ListTile(
            title: const Text('Da quale giorno?'),
            subtitle: Text(
              date == null ? 'Scegli la data di effetto' : civil(date!),
            ),
            trailing: const Icon(Icons.calendar_today_outlined),
            onTap: busy || period == null ? null : chooseDate,
          ),
          CheckboxListTile(
            value: changed,
            title: const Text('La variazione richiede dichiarazione IMU'),
            onChanged: busy ? null : (v) => setState(() => changed = v == true),
          ),
          FilledButton(
            onPressed: busy || date == null || period == null ? null : save,
            child: const Text('Registra variazione'),
          ),
        ],
      ),
    ),
  );

  Future<void> chooseDate() async {
    final p = period!;
    final from = DateTime.parse(offsetCivil(p['valid_from'] as String, 1));
    final until = p['valid_to'] == null
        ? DateTime(2100)
        : DateTime.parse(offsetCivil(p['valid_to'] as String, -1));
    if (until.isBefore(from)) return;
    final now = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      firstDate: from,
      lastDate: until,
      initialDate:
          date ??
          (now.isBefore(from)
              ? from
              : now.isAfter(until)
              ? until
              : now),
    );
    if (selected != null && mounted) setState(() => date = selected);
  }

  (int, int)? share() {
    final match = RegExp(r'^([0-9]+)/([0-9]+)$').firstMatch(fraction);
    if (match != null) {
      final n = int.tryParse(match[1]!);
      final d = int.tryParse(match[2]!);
      if (n != null && d != null) return (n, d);
    }
    if (fraction.endsWith('%')) {
      final n = decimal(
        fraction.substring(0, fraction.length - 1).trim(),
        precision: 6,
      );
      if (n != null) return (n, 100000000);
    }
    return null;
  }

  Future<void> save() async {
    setState(() => busy = true);
    try {
      final day = civil(date!);
      if (transfers) {
        final quota = share();
        if (quota == null)
          throw StateError('Indica la quota trasferita, per esempio 1/2.');
        await widget.archive.transferHolding(
          widget.asset,
          period!,
          day,
          buyer,
          quota.$1,
          quota.$2,
          event,
          changed: changed,
        );
      } else {
        if ((event == 'right' ? right : usage) == null)
          throw StateError('Scegli il nuovo valore.');
        await widget.archive.changeHolding(widget.asset, period!, day, {
          if (event == 'right') 'right_type': right,
          if (event == 'use') ...{
            'usage': usage,
            'facts': <String>[],
            'main_home': null,
            'included_appurtenances': <String>[],
            'occupants': null,
            'local_case': null,
          },
          'confirmed': 0,
          if (changed) 'changed': 1,
        }, event);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
