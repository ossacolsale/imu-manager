import 'package:flutter/material.dart';

String euro(int cents) {
  final whole = (cents.abs() ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => '.',
  );
  return '${cents < 0 ? '−' : ''}€ $whole,${(cents.abs() % 100).toString().padLeft(2, '0')}';
}

int? decimal(String raw, {int precision = 2}) {
  final match = RegExp(r'^(\d+)(?:[,.](\d+))?$').firstMatch(raw.trim());
  if (match == null || (match[2]?.length ?? 0) > precision) return null;
  final parts = '${match[1]}${(match[2] ?? '').padRight(precision, '0')}';
  return int.tryParse(parts);
}

String phaseLabel(String? value) => switch (value) {
  'acconto' => 'Acconto',
  'saldo' => 'Saldo',
  _ => 'Imposta annuale',
};

const usages = {
  'available': 'A disposizione',
  'main_home': 'Abitazione principale',
  'agreed_rent': 'Locazione a canone concordato',
  'free_rent': 'Locazione a canone libero',
  'other': 'Altro o non so',
};

Future<void> showProblem(
  BuildContext context,
  Object error,
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Controlla i dati'),
    content: Text(
      error is StateError
          ? error.message
          : 'Operazione non riuscita. Controlla il file o i dati e riprova.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Chiudi'),
      ),
    ],
  ),
);

class PageBody extends StatelessWidget {
  const PageBody({
    super.key,
    required this.title,
    required this.child,
    this.caption,
    this.action,
  });
  final String title;
  final String? caption;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
          children: [
            Text(
              title,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (caption != null) ...[
              const SizedBox(height: 8),
              Text(caption!, style: theme.textTheme.bodyLarge),
            ],
            const SizedBox(height: 24),
            child,
            if (action != null) ...[
              const SizedBox(height: 24),
              Align(alignment: Alignment.centerLeft, child: action!),
            ],
          ],
        ),
      ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

Widget info(String text) {
  final key = GlobalKey<TooltipState>();
  return Focus(
    skipTraversal: true,
    onFocusChange: (focused) {
      if (focused) key.currentState?.ensureTooltipVisible();
    },
    child: Tooltip(
      key: key,
      message: text,
      triggerMode: TooltipTriggerMode.manual,
      child: IconButton(
        onPressed: () => key.currentState?.ensureTooltipVisible(),
        icon: const Icon(Icons.info_outline, size: 20),
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      ),
    ),
  );
}

TextFormField input(
  String label, {
  String? value,
  required ValueChanged<String> set,
  bool required = false,
  bool number = false,
  String? help,
  Key? key,
}) => TextFormField(
  key: key,
  initialValue: value,
  onChanged: set,
  validator: required
      ? (s) => (s ?? '').trim().isEmpty ? 'Inserisci un valore' : null
      : null,
  keyboardType: number
      ? const TextInputType.numberWithOptions(decimal: true)
      : TextInputType.text,
  decoration: InputDecoration(
    labelText: label,
    suffixIcon: help == null ? null : info(help),
  ),
);
