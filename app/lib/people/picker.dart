import 'package:flutter/material.dart';

import '../imu/civil_input.dart';
import '../imu/presentation.dart';
import '../native/engine.dart';
import '../storage/db.dart';
import 'people.dart';

String personName(Json? p) =>
    p == null ? 'Scegli una persona' : '${p['first']} ${p['last']}';

List<Json> personGroups(Json p) => (p['groups'] as List? ?? []).cast<Json>();

String personSubtitle(Json p) => [
  if (p['born'] != null) displayDate(p['born'] as String),
  if (p['birth_place'] case final String place when place.isNotEmpty) place,
  if (p['cf'] case final String cf when cf.isNotEmpty) cf,
  ...personGroups(p).map((g) => g['label'] as String),
].join(' · ');

bool matchesText(String query, Iterable<Object?> fields) {
  final haystack = fields.whereType<Object>().join(' ').toLowerCase();
  return query
      .toLowerCase()
      .trim()
      .split(RegExp(r'\s+'))
      .every(haystack.contains);
}

bool matchesPerson(Json p, String query) => matchesText(query, [
  p['first'],
  p['last'],
  p['cf'],
  p['born'],
  p['birth_place'],
  p['residence'],
  displayDate(p['born'] as String?),
  ...personGroups(p).map((g) => g['label']),
]);

Future<Json?> choosePerson(
  BuildContext context,
  Archive archive, {
  List<Json>? people,
  bool all = false,
  Set<String> exclude = const {},
}) => showDialog<Json>(
  context: context,
  builder: (_) => _Picker(archive, people: people, all: all, exclude: exclude),
);

class _Picker extends StatefulWidget {
  const _Picker(
    this.archive, {
    this.people,
    this.all = false,
    required this.exclude,
  });
  final Archive archive;
  final List<Json>? people;
  final bool all;
  final Set<String> exclude;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  late Future<List<Json>> people = widget.people == null
      ? widget.archive.people()
      : Future.value(widget.people);
  String query = '';
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Scegli una persona'),
    content: SizedBox(
      width: 520,
      height: 360,
      child: Column(
        children: [
          input(
            'Cerca per nome, codice fiscale o gruppo',
            set: (v) => setState(() => query = v),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: FutureBuilder(
              future: people,
              builder: (context, snap) {
                if (snap.hasError)
                  return const Text('Impossibile leggere le persone.');
                if (!snap.hasData) return const LinearProgressIndicator();
                final rows = snap.data!
                    .where((p) => !widget.exclude.contains(p['id']))
                    .toList();
                final groups = <String, Json>{
                  for (final person in rows)
                    for (final group in personGroups(person))
                      group['id'] as String: group,
                };
                return ListView(
                  children: [
                    if (widget.all && query.trim().isEmpty)
                      ListTile(
                        leading: const Icon(Icons.people_outline),
                        title: const Text('Tutti i contribuenti'),
                        onTap: () => Navigator.pop(context, {
                          'id': '*',
                          'label': 'Tutti i contribuenti',
                        }),
                      ),
                    if (widget.all)
                      for (final group in groups.values)
                        if (matchesText(query, [group['label']]))
                          ListTile(
                            leading: const Icon(Icons.group_outlined),
                            title: Text(group['label'] as String),
                            onTap: () => Navigator.pop(context, {
                              'id': "group:${group['id']}",
                              'label': group['label'],
                            }),
                          ),
                    for (final p in rows.where((p) => matchesPerson(p, query)))
                      ListTile(
                        title: Text(personName(p)),
                        subtitle: Text(personSubtitle(p)),
                        onTap: () => Navigator.pop(context, p),
                      ),
                    if (rows.isEmpty)
                      const ListTile(
                        title: Text('Nessuna persona da scegliere.'),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      if (widget.people == null)
        TextButton(onPressed: add, child: const Text('Aggiungi una persona')),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Chiudi'),
      ),
    ],
  );

  Future<void> add() async {
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => PersonEditor(widget.archive)),
    );
    if (added == true && mounted)
      setState(() {
        people = widget.archive.people();
      });
  }
}
