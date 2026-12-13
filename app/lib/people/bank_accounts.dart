import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../imu/presentation.dart';
import '../native/engine.dart';
import '../storage/db.dart';
import 'picker.dart';

class BankAccounts extends StatefulWidget {
  const BankAccounts(this.archive, this.person, {super.key});
  final Archive archive;
  final Json person;

  @override
  State<BankAccounts> createState() => _BankAccountsState();
}

class _BankAccountsState extends State<BankAccounts> {
  String get id => widget.person['id'] as String;
  late Future<List<Json>> accounts = widget.archive.bankAccounts(id);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(personName(widget.person))),
    body: PageBody(
      title: 'Conti bancari',
      action: FilledButton.icon(
        onPressed: () => edit(),
        icon: const Icon(Icons.add),
        label: const Text('Aggiungi conto'),
      ),
      child: FutureBuilder(
        future: accounts,
        builder: (context, snap) {
          if (snap.hasError) return const Text('Impossibile leggere i conti.');
          if (!snap.hasData) return const LinearProgressIndicator();
          return Panel(
            children: [
              if (snap.data!.isEmpty) const Text('Nessun conto associato.'),
              for (final account in snap.data!)
                ListTile(
                  title: Text(account['label'] as String? ?? 'Conto'),
                  subtitle: Text(account['iban'] as String),
                  onTap: () => edit(account),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: account['preferred'] == 1
                            ? 'Conto preferito'
                            : 'Imposta come preferito',
                        icon: Icon(
                          account['preferred'] == 1
                              ? Icons.star
                              : Icons.star_border,
                        ),
                        onPressed: account['preferred'] == 1
                            ? null
                            : () => prefer(account),
                      ),
                      IconButton(
                        tooltip: 'Copia IBAN',
                        icon: const Icon(Icons.copy),
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: account['iban'] as String),
                          );
                          if (context.mounted)
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('IBAN copiato.')),
                            );
                        },
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );

  Future<void> prefer(Json account) async {
    try {
      await widget.archive.preferBankAccount(id, account['id'] as String);
      if (mounted) setState(() => accounts = widget.archive.bankAccounts(id));
    } catch (e) {
      if (mounted) await showProblem(context, e);
    }
  }

  Future<void> edit([Json? account]) async {
    final people = await widget.archive.people();
    if (!mounted) return;
    var label = account?['label'] as String? ?? '';
    var iban = account?['iban'] as String? ?? '';
    final holders = (account?['holders'] as List<String>? ?? [id]).toSet();
    var busy = false;
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(account == null ? 'Aggiungi conto' : 'Modifica conto'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  input(
                    'Denominazione facoltativa',
                    value: label,
                    set: (v) => label = v.trim(),
                  ),
                  const SizedBox(height: 12),
                  input(
                    'IBAN',
                    value: iban,
                    set: (v) => iban = v,
                    error: error,
                  ),
                  for (final person in people)
                    CheckboxListTile(
                      title: Text(personName(person)),
                      value: holders.contains(person['id']),
                      onChanged: busy
                          ? null
                          : (on) => update(() {
                              final holder = person['id'] as String;
                              if (on == true) {
                                holders.add(holder);
                              } else {
                                holders.remove(holder);
                              }
                            }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(context, false),
              child: const Text('Annulla'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      update(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        await widget.archive.saveBankAccount(
                          account,
                          label.isEmpty ? null : label,
                          iban,
                          holders,
                        );
                        if (context.mounted) Navigator.pop(context, true);
                      } catch (e) {
                        if (context.mounted)
                          update(() {
                            busy = false;
                            error = e is StateError
                                ? e.message
                                : 'Impossibile salvare il conto.';
                          });
                      }
                    },
              child: const Text('Salva conto'),
            ),
          ],
        ),
      ),
    );
    if (saved == true && mounted)
      setState(() => accounts = widget.archive.bankAccounts(id));
  }
}
