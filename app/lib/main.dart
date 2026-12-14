import 'dart:async';
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';

import 'assets/holdings.dart';
import 'imu/calculations.dart';
import 'imu/actions_menu.dart';
import 'imu/civil_input.dart';
import 'imu/presentation.dart';
import 'imu/municipal_help.dart';
import 'imu/ravvedimento.dart';
import 'people/people.dart';
import 'reports/batch_f24.dart';
import 'storage/db.dart';
import 'storage/fiscal_rules.dart';
import 'storage/location.dart';
import 'storage/settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final support = await getApplicationSupportDirectory();
  final location = ArchiveLocation(
    support,
    override: Platform.environment['IMU_DATA_DIR'],
  );
  runApp(ImuManager(location.open(), preferences: location));
}

class ImuManager extends StatelessWidget {
  const ImuManager(this.archive, {super.key, this.preferences});
  final ArchiveLocation? preferences;
  final Future<Archive> archive;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'IMU Manager',
    debugShowCheckedModeBanner: false,
    locale: const Locale('it'),
    supportedLocales: const [Locale('it')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff012d65)),
      scaffoldBackgroundColor: const Color(0xfff6f8fa),
      useMaterial3: true,
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
    ),
    home: FutureBuilder(
      future: archive,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return Scaffold(
            body: PageBody(
              title: 'Archivio non disponibile',
              action: preferences == null
                  ? null
                  : OutlinedButton(
                      onPressed: () async {
                        final reopened = await Navigator.push<Archive>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ArchiveSettings(preferences!, null),
                          ),
                        );
                        if (reopened != null && context.mounted) {
                          await Navigator.pushReplacement<void, void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  Home(reopened, preferences: preferences),
                            ),
                          );
                        }
                      },
                      child: const Text('Archivio dati'),
                    ),
              child: Text(
                snapshot.error is StateError
                    ? (snapshot.error as StateError).message
                    : 'Controlla che l’installazione sia completa e che la cartella dati sia accessibile.',
              ),
            ),
          );
        if (!snapshot.hasData)
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        return Home(snapshot.data!, preferences: preferences);
      },
    ),
  );
}

class Home extends StatefulWidget {
  const Home(this.archive, {super.key, this.preferences});
  final ArchiveLocation? preferences;
  final Archive archive;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  late final _appVersion = applicationVersion();
  late Archive archive = widget.archive;
  int selected = 0;
  bool busy = false;
  Timer? _yearTimer;
  late int _calendarYear;

  @override
  void initState() {
    super.initState();
    _calendarYear = DateTime.now().year;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.preferences == null) return;
      unawaited(_automaticCheck());
      _scheduleNewYear();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _yearTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.preferences != null) {
      _checkNewYear();
      _scheduleNewYear();
    }
  }

  void _scheduleNewYear() {
    _yearTimer?.cancel();
    final now = DateTime.now();
    _yearTimer = Timer(DateTime(now.year + 1).difference(now), () {
      _checkNewYear();
      _scheduleNewYear();
    });
  }

  void _checkNewYear() {
    final year = DateTime.now().year;
    if (_calendarYear == year) return;
    setState(() => _calendarYear = year);
    if (!archive.rules.supportsYear(year)) unawaited(_automaticCheck());
  }

  Future<void> _automaticCheck() async {
    final target = archive;
    try {
      final changed = await target.checkFiscalUpdates();
      if (changed != null && mounted && identical(target, archive)) {
        setState(() {});
        _notifyFiscalUpdate(changed);
      }
    } on Exception {
      // Startup remains usable when the official channel is offline.
    } on StateError {
      // An invalid update leaves the current signed rules active.
    }
  }

  void _notifyFiscalUpdate(FiscalRules rules) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Regole fiscali v${rules.version} · annualità ${rules.years.reversed.join(', ')}',
        ),
      ),
    );
  }

  static const labels = ['Inizio', 'Persone', 'Immobili', 'Calcolo', 'Storico'];
  static const icons = [
    Icons.space_dashboard_outlined,
    Icons.people_outline,
    Icons.home_outlined,
    Icons.calculate_outlined,
    Icons.receipt_long_outlined,
  ];

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 830;
    final page = KeyedSubtree(
      key: ValueKey('${archive.location.path}:$selected'),
      child: switch (selected) {
        1 => People(archive),
        2 => Holdings(archive),
        3 => Calculate(archive),
        4 => History(archive),
        _ => start(),
      },
    );
    return Scaffold(
      appBar: AppBar(
        title: Semantics(
          label: 'IMU Manager',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/brand/symbol.png',
                height: 22,
                excludeFromSemantics: true,
              ),
              const SizedBox(width: 8),
              Image.asset(
                'assets/brand/wordmark.png',
                height: 22,
                excludeFromSemantics: true,
              ),
              FutureBuilder(
                future: _appVersion,
                builder: (context, snapshot) => snapshot.data == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: Text(
                          'v${snapshot.data}',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
              ),
            ],
          ),
        ),
        actions: [
          ActionsMenu(
            label: 'Opzioni',
            icon: Icons.tune,
            enabled: !busy,
            onSelected: storage,
            groups: [
              [
                if (widget.preferences != null)
                  const ActionEntry(
                    'location',
                    'Archivio dati',
                    Icons.folder_open_outlined,
                  ),
                const ActionEntry(
                  'fiscal_rules',
                  'Aggiorna regole fiscali',
                  Icons.update,
                ),
                const ActionEntry(
                  'backup',
                  'Esporta backup',
                  Icons.download_outlined,
                ),
                const ActionEntry(
                  'restore',
                  'Ripristina backup',
                  Icons.settings_backup_restore,
                ),
              ],
              const [
                ActionEntry(
                  'payment',
                  'Registra un versamento',
                  Icons.receipt_long_outlined,
                ),
                ActionEntry(
                  'batch',
                  'Esporta più F24',
                  Icons.picture_as_pdf_outlined,
                ),
                ActionEntry(
                  'pdf_settings',
                  'Esportazione PDF',
                  Icons.settings_outlined,
                ),
                ActionEntry('rates', 'Aliquota manuale', Icons.percent),
                ActionEntry('ravvedimento', 'Ravvedimento', Icons.event_repeat),
              ],
            ],
          ),
        ],
      ),
      body: wide
          ? Row(
              children: [
                NavigationRail(
                  selectedIndex: selected,
                  onDestinationSelected: select,
                  minExtendedWidth: 168,
                  extended: true,
                  destinations: [
                    for (var i = 0; i < labels.length; i++)
                      NavigationRailDestination(
                        icon: Icon(icons[i]),
                        label: Text(labels[i]),
                      ),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: page),
              ],
            )
          : page,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: selected,
              onDestinationSelected: select,
              labelBehavior:
                  NavigationDestinationLabelBehavior.onlyShowSelected,
              destinations: [
                for (var i = 0; i < labels.length; i++)
                  NavigationDestination(icon: Icon(icons[i]), label: labels[i]),
              ],
            ),
    );
  }

  void select(int value) {
    if (!busy) setState(() => selected = value);
  }

  Future<void> startHolding() async {
    try {
      final draft = await archive.draft();
      if (!mounted) return;
      final saved = await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (_) => HoldingWizard(archive, draft: draft)),
      );
      if (saved == true && mounted) select(2);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    }
  }

  Widget start() => PageBody(
    title: 'La tua IMU, passo dopo passo',
    caption:
        'Annualità supportate · ${archive.rules.years.reversed.join(' · ')}. '
        'Persone, immobili e documenti restano sul dispositivo.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!archive.rules.supportsYear(DateTime.now().year)) ...[
          Card(
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(
                'Servono regole fiscali per il ${DateTime.now().year}',
              ),
              subtitle: const Text(
                'Le annualità già supportate sono disponibili.',
              ),
              trailing: TextButton(
                onPressed: busy ? null : updateFiscalRules,
                child: const Text('Aggiorna'),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Card(
          color: Theme.of(context).colorScheme.primaryContainer,
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: busy ? null : startHolding,
                icon: const Icon(Icons.add_home_outlined),
                label: const Text('Aggiungi un immobile'),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          children: [
            ListTile(
              leading: const Icon(Icons.calculate_outlined),
              title: const Text('Calcola l’IMU'),
              subtitle: const Text('Per gli immobili che hai già inserito'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => select(3),
            ),
            ListTile(
              leading: const Icon(Icons.receipt_long_outlined),
              title: const Text('Vedi lo storico'),
              subtitle: const Text('Calcoli, prospetti e versamenti'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => select(4),
            ),
          ],
        ),
      ],
    ),
  );

  Future<void> updateFiscalRules() async {
    var automatic = await archive.automaticFiscalUpdates();
    final previous = await archive.lastFiscalCheck();
    if (!mounted) return;
    final source = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SimpleDialog(
          title: const Text('Aggiorna regole fiscali'),
          children: [
            ListTile(
              title: Text('Versione attiva ${archive.rules.version}'),
              subtitle: Text(
                previous == null
                    ? 'Ultimo controllo riuscito · —'
                    : 'Ultimo controllo riuscito · ${displayDate(civil(DateTime.parse(previous).toLocal()))}',
              ),
            ),
            SwitchListTile(
              title: const Text('Aggiornamenti automatici'),
              value: automatic,
              onChanged: (enabled) async {
                await archive.setAutomaticFiscalUpdates(enabled);
                if (context.mounted) update(() => automatic = enabled);
              },
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'file'),
              child: const Text('Importa pacchetto JSON'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'github'),
              child: const Text('Cerca sul GitHub ufficiale'),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    setState(() => busy = true);
    try {
      final FiscalRules? changed;
      if (source == 'file') {
        final file = await openFile(
          acceptedTypeGroups: const [
            XTypeGroup(
              label: 'Pacchetto fiscale IMU Manager',
              extensions: ['json'],
            ),
          ],
        );
        if (file == null) return;
        if (await file.length() > FiscalRuleStore.maxBytes) {
          throw StateError('Pacchetto fiscale troppo grande.');
        }
        await archive.installFiscalRules(await file.readAsBytes());
        changed = archive.rules;
      } else {
        changed = await archive.checkFiscalUpdates(automatic: false);
      }
      if (!mounted) return;
      if (changed != null) {
        setState(() => selected = 0);
        _notifyFiscalUpdate(changed);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Nessun aggiornamento disponibile sul GitHub del progetto.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> confirm(String title, String message, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Annulla'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> storage(String action) async {
    if (action == 'pdf_settings') {
      var qr = await archive.f24QrEnabled();
      if (!mounted) return;
      final saved = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('Esportazione PDF'),
            content: SizedBox(
              width: 440,
              child: SwitchListTile(
                title: const Text('Allega pagina QR F24Q (sperimentale)'),
                subtitle: const Text(
                  'Il QR contiene i dati fiscali della delega e può essere letto da chiunque vi abbia accesso.',
                ),
                value: qr,
                onChanged: (v) => update(() => qr = v),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Annulla'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Salva'),
              ),
            ],
          ),
        ),
      );
      try {
        if (saved == true) await archive.setF24QrEnabled(qr);
      } catch (e) {
        if (mounted) await showProblem(context, e);
      }
      return;
    }
    if (action == 'fiscal_rules') {
      await updateFiscalRules();
      return;
    }
    if (action == 'location' && widget.preferences != null) {
      final next = await Navigator.push<Archive>(
        context,
        MaterialPageRoute(
          builder: (_) => ArchiveSettings(widget.preferences!, archive),
        ),
      );
      if (next != null && mounted) {
        setState(() {
          archive = next;
          selected = 0;
        });
        unawaited(_automaticCheck());
      }
      return;
    }
    if (action == 'batch') {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => BatchF24(archive)),
      );
      return;
    }
    if (action == 'ravvedimento') {
      await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (_) => Ravvedimento(archive)),
      );
      return;
    }
    if (action == 'payment') {
      await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              ActualPayment(archive, archive.rules.defaultYear(DateTime.now())),
        ),
      );
      return;
    }
    if (action == 'rates') {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              ManualRate(archive, archive.rules.defaultYear(DateTime.now())),
        ),
      );
      return;
    }
    setState(() => busy = true);
    try {
      if (action == 'backup') {
        if (!await confirm(
          'Esporta backup',
          'Il file contiene dati personali in chiaro. Scegli una cartella privata.',
          'Scegli cartella',
        ))
          return;
        final place = await getSaveLocation(
          suggestedName: 'imu-${civil(DateTime.now())}.imubackup',
        );
        if (place == null) return;
        await File(
          place.path,
        ).writeAsBytes(await archive.backup(), flush: true);
      } else {
        final file = await openFile(
          acceptedTypeGroups: const [
            XTypeGroup(label: 'Backup IMU Manager', extensions: ['imubackup']),
          ],
        );
        if (file == null || !mounted) return;
        if (!await confirm(
          'Ripristina archivio',
          'Il backup diventerà l’archivio attivo. La copia precedente resta nella cartella dati.',
          'Ripristina',
        ))
          return;
        if (await file.length() > 100 * 1024 * 1024)
          throw StateError('Backup troppo grande.');
        final next = await archive.restore(await file.readAsBytes());
        if (mounted) {
          setState(() {
            archive = next;
            selected = 0;
          });
          unawaited(_automaticCheck());
        }
      }
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              action == 'backup' ? 'Backup salvato.' : 'Archivio ripristinato.',
            ),
          ),
        );
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
