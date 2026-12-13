import 'package:flutter/material.dart';

import '../imu/presentation.dart';
import '../imu/civil_input.dart';
import '../people/picker.dart';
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
  bool busy = false, changed = false, outside = false;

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
                    outside = false;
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
                    outside = false;
                  }),
          ),
          if (transfers) ...[
            const SizedBox(height: 12),
            FutureBuilder(
              future: people,
              builder: (_, snapshot) => OutlinedButton.icon(
                onPressed: busy ? null : chooseBuyer,
                icon: const Icon(Icons.person_search_outlined),
                label: Text(
                  buyer == null
                      ? 'Scegli chi acquista'
                      : personName(
                          snapshot.data
                              ?.where((p) => p['id'] == buyer)
                              .firstOrNull,
                        ),
                ),
              ),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      buyer = null;
                      outside = true;
                    }),
              child: Text(
                outside
                    ? 'Persona fuori dall’archivio selezionata'
                    : 'Persona fuori dall’archivio',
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
              displayDate(
                date == null ? null : civil(date!),
                empty: 'Scegli la data di effetto',
              ),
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

  Future<void> chooseBuyer() async {
    final current = period?['persona'];
    final selected = await choosePerson(
      context,
      widget.archive,
      exclude: {if (current is String) current},
    );
    if (selected != null && mounted)
      setState(() {
        buyer = selected['id'] as String;
        outside = false;
      });
  }

  Future<void> chooseDate() async {
    final p = period!;
    final from = DateTime.parse(offsetCivil(p['valid_from'] as String, 1));
    final until = p['valid_to'] == null
        ? DateTime(9999, 12, 31)
        : DateTime.parse(offsetCivil(p['valid_to'] as String, -1));
    if (until.isBefore(from)) return;
    final selected = await askDate(
      context,
      'Data di effetto',
      date == null ? null : civil(date!),
      first: from,
      last: until,
    );
    if (selected != null && mounted)
      setState(() => date = DateTime.parse(selected));
  }

  (int, int)? share() {
    final match = RegExp(r'^([0-9]+)/([0-9]+)$').firstMatch(fraction);
    if (match != null) {
      final n = int.tryParse(match[1]!);
      final d = int.tryParse(match[2]!);
      if (n != null && d != null) return (n, d);
    }
    final value = percentageUnits(fraction);
    return value == null ? null : (value, 100000000);
  }

  Future<void> save() async {
    setState(() => busy = true);
    try {
      final day = civil(date!);
      if (transfers) {
        if (buyer == null && !outside)
          throw StateError('Indica chi acquisisce il diritto.');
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
