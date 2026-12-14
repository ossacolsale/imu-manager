import '../native/engine.dart';
import 'shares.dart';

typedef TitleVariation = ({
  Json asset,
  Json? before,
  Json? after,
  String effective,
  bool transferOut,
});

typedef CadastralVariation = ({
  Json before,
  Json after,
  String event,
  String? effective,
});

typedef ShareTransfer = ({
  Json asset,
  Json? seller,
  String? buyer,
  Share share,
});

const rentalUses = {'agreed_rent', 'free_rent', 'loan'};

Json withoutContractConfirmation(Json title) => {
  ...title,
  for (final field in [
    'agreed_contract',
    'agreed_documented',
    'contract_registered',
    'tenant_main_confirmed',
    'reception_provider',
  ])
    field: null,
  'facts': (title['facts'] as List? ?? const [])
      .where((fact) => fact != 'tenant_main' && fact != 'qualified_loan')
      .toList(),
  'confirmed': 0,
  'usage_declared': false,
};

Json titleWithUsage(Json title, String? usage) {
  if (title['usage'] == usage) return {...title};
  final next = withoutContractConfirmation(title);
  return {
    ...next,
    'usage': usage,
    'main_home': null,
    'included_appurtenances': <String>[],
    'occupants': null,
    'residence_date': null,
    'dwelling_date': null,
    'retired_care': null,
    if (usage != 'available')
      'facts': (next['facts'] as List)
          .where((fact) => fact != 'pension_abroad')
          .toList(),
  };
}

Json titleWithRight(Json title, String? right) {
  if (title['right_type'] == right) return {...title};
  return {
    ...title,
    'right_type': right,
    'farmland_exemption': null,
    'retired_care': null,
    'facts': (title['facts'] as List? ?? const [])
        .where(
          (fact) => ![
            'agricultural_exemption',
            'pension_abroad',
            'qualified_loan',
          ].contains(fact),
        )
        .toList(),
  };
}

TitleVariation reviseTitle(
  Json asset,
  Json before,
  Json changes,
  String effective,
) {
  Object? next(String field) =>
      changes.containsKey(field) ? changes[field] : before[field];
  final usage = titleWithUsage(before, next('usage') as String?);
  return (
    asset: asset,
    before: before,
    after: {
      ...titleWithRight(usage, next('right_type') as String?),
      ...changes,
    },
    effective: effective,
    transferOut: false,
  );
}

List<TitleVariation> planTransfers(
  List<ShareTransfer> transfers,
  Map<String, List<Json>> titles,
  String effective, {
  bool changed = false,
}) {
  final outgoing = <(String, String), Share>{};
  final incoming = <(String, String), Share>{};
  final rights = <(String, String), String>{};
  final ends = <(String, String), String?>{};
  final assets = <String, Json>{};
  final buyers = <(String, String), Json?>{};
  for (final transfer in transfers) {
    final id = transfer.asset['id'] as String;
    assets[id] = transfer.asset;
    final seller = transfer.seller;
    final buyer = transfer.buyer;
    final share = transfer.share;
    if (share.d <= BigInt.zero ||
        share.compareTo(Share.zero) <= 0 ||
        share.compareTo(Share.one) > 0 ||
        (seller == null && buyer == null) ||
        (seller != null &&
            (seller['persona'] == buyer ||
                seller['bene'] != id ||
                !activeOn(seller, effective)))) {
      throw StateError('Verifica titolari, periodi e quote da trasferire.');
    }
    final right = seller?['right_type'] as String? ?? 'ownership';
    if (right == 'other' || seller?['complement_group'] != null) {
      throw StateError(
        'Per i diritti collegati usa la variazione dei diritti reali.',
      );
    }
    if (seller != null) {
      final key = (id, seller['id'] as String);
      outgoing[key] = (outgoing[key] ?? Share.zero) + share;
    }
    if (buyer != null) {
      final key = (id, buyer);
      final end = seller?['valid_to'] as String?;
      if (rights[key] != null && (rights[key] != right || ends[key] != end)) {
        throw StateError(
          'Attribuisci separatamente quote con diritti o scadenze diversi.',
        );
      }
      rights[key] = right;
      ends[key] = end;
      incoming[key] = (incoming[key] ?? Share.zero) + share;
    }
  }
  for (final key in incoming.keys) {
    final candidates = (titles[key.$1] ?? [])
        .where((row) => row['persona'] == key.$2 && activeOn(row, effective))
        .toList();
    if (candidates.length > 1 ||
        (candidates.isNotEmpty &&
            (candidates.single['valid_to'] != ends[key] ||
                candidates.single['right_type'] != rights[key] ||
                candidates.single['complement_group'] != null ||
                outgoing.containsKey((key.$1, candidates.single['id']))))) {
      throw StateError(
        'Il destinatario ha un diritto o un periodo da verificare.',
      );
    }
    buyers[key] = candidates.firstOrNull;
  }
  Json quota(Share share) {
    if (share.compareTo(Share.zero) < 0 ||
        share.compareTo(Share.one) > 0 ||
        share.d > BigInt.from(0xFFFFFFFF)) {
      throw StateError(
        'La quota risultante supera la quota disponibile o il limite di precisione.',
      );
    }
    return {'numerator': share.n.toInt(), 'denominator': share.d.toInt()};
  }

  final plan = <TitleVariation>[];
  for (final entry in outgoing.entries) {
    final (asset, title) = entry.key;
    final before = titles[asset]
        ?.where((row) => row['id'] == title)
        .firstOrNull;
    if (before == null) throw StateError('Il periodo del cedente è cambiato.');
    final retained = Share.of(before) - entry.value;
    final data = quota(retained);
    plan.add((
      asset: assets[asset]!,
      before: {...before, if (changed) 'changed': 1},
      after: retained.n == BigInt.zero
          ? null
          : {
              ...before,
              ...data,
              'changed': changed || before['changed'] == 1 ? 1 : 0,
            },
      effective: effective,
      transferOut: true,
    ));
  }
  for (final entry in incoming.entries) {
    final key = entry.key;
    final before = buyers[key];
    final acquired =
        (before == null ? Share.zero : Share.of(before)) + entry.value;
    plan.add((
      asset: assets[key.$1]!,
      before: before,
      after: {
        ...?before,
        ...quota(acquired),
        'persona': key.$2,
        'right_type': rights[key],
        'valid_to': ends[key],
        'confirmed': before?['confirmed'] ?? 0,
        'changed': changed || before?['changed'] == 1 ? 1 : 0,
        'transfer_in': true,
      },
      effective: effective,
      transferOut: false,
    ));
  }
  return plan;
}
