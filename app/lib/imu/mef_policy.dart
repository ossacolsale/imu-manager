import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../civil_date.dart';
import '../native/engine.dart';

class MefPolicy {
  MefPolicy(this.data);
  final Json data;

  DateTime get approveBy => DateTime.parse(data['approve_by'] as String);
  DateTime get publishBy => DateTime.parse(data['publish_by'] as String);
  DateTime? get safeguardBy =>
      DateTime.tryParse(data['safeguard_by'] as String? ?? '');
  Json? safeguard(String code, String digest) =>
      (data['safeguards'] as List? ?? [])
          .cast<Json>()
          .where((e) => e['comune'] == code && e['prospect_sha256'] == digest)
          .firstOrNull;
  Json? reviewed(String code) => (data['reviewed'] as Json?)?[code] as Json?;
  DateTime? get deferredApproveBy =>
      DateTime.tryParse(data['deferred_approve_by'] as String? ?? '');
  List<String> get deferredProvinces =>
      (data['deferred_provinces'] as List? ?? []).cast<String>();
  int? get carryFrom => data['carry_from'] as int?;
  Json? get baseRates => data['base_rates'] as Json?;
  String? get fallbackSource => data['fallback_source'] as String?;
  String get digest => sha256.convert(utf8.encode(jsonEncode(data))).toString();

  static Map<int, MefPolicy> parse(Json values, Iterable<int> years) {
    final policies = <int, MefPolicy>{};
    Never invalid() =>
        throw StateError('Politica di acquisizione MEF non valida.');
    for (final entry in values.entries) {
      final year = int.tryParse(entry.key);
      final value = entry.value;
      if (year == null || !years.contains(year) || value is! Json) invalid();
      for (final key in [
        'approve_by',
        'publish_by',
        'deferred_approve_by',
        'safeguard_by',
      ]) {
        final date = value[key];
        if (['deferred_approve_by', 'safeguard_by'].contains(key) &&
            date == null)
          continue;
        if (date is! String ||
            parseDate(date) != date ||
            !date.startsWith('$year-'))
          invalid();
      }
      final policy = MefPolicy(value);
      final carry = value['carry_from'];
      final base = value['base_rates'];
      final fallback = value['fallback_source'];
      final link = fallback is String ? Uri.tryParse(fallback) : null;
      final provinces = value['deferred_provinces'];
      final safeguards = value['safeguards'];
      final reviewed = value['reviewed'];
      if (reviewed != null &&
          (reviewed is! Json ||
              reviewed.entries.any((item) {
                final entry = item.value;
                if (!RegExp(r'^[A-Z][0-9]{3}$').hasMatch(item.key) ||
                    entry is! Json)
                  return true;
                final checked = entry['checked_on'];
                final source = Uri.tryParse('${entry['source']}');
                final reviews = entry['restrictions'];
                final reviewedCarry = entry['carry_from'];
                return checked is! String ||
                    parseDate(checked) != checked ||
                    !DateTime.parse(checked).isAfter(policy.publishBy) ||
                    source?.host != 'www1.finanze.gov.it' ||
                    source?.scheme != 'https' ||
                    (reviewedCarry != null &&
                        (reviewedCarry != carry || reviewedCarry is! int)) ||
                    !RegExp(r'^[a-f0-9]{64}$').hasMatch('${entry['sha256']}') ||
                    reviews is! List ||
                    reviews.any(
                      (r) =>
                          r is! Json ||
                          ![
                            '*',
                            'ordinary',
                            'agreed_rent',
                            'free_rent',
                            'loan',
                            'main_home',
                            'rural',
                            'productive_d',
                            'farmland',
                            'building_land',
                          ].contains(r['scenario']) ||
                          r['reason'] is! String ||
                          (r['condition'] != null &&
                              ![
                                'retired_care',
                                'reception_provider',
                                'entity_owner',
                                'public_housing',
                                'commercial_works_zone',
                              ].contains(r['condition'])) ||
                          (r['assimilates_home'] != null &&
                              (r['assimilates_home'] is! bool ||
                                  r['condition'] != 'retired_care' ||
                                  r['scenario'] != 'ordinary' ||
                                  r['categories'] is! List)) ||
                          (r['categories'] != null &&
                              (r['categories'] is! List ||
                                  (r['categories'] as List).any(
                                    (c) => c is! String,
                                  ))),
                    );
              })))
        invalid();
      if (safeguards != null &&
          (policy.safeguardBy == null ||
              safeguards is! List ||
              safeguards.any(
                (e) =>
                    e is! Json ||
                    !RegExp(r'^[A-Z][0-9]{3}$').hasMatch('${e['comune']}') ||
                    !RegExp(
                      r'^[a-f0-9]{64}$',
                    ).hasMatch('${e['prospect_sha256']}') ||
                    e['title'] != 'tuel_193_3' ||
                    e['source'] is! String ||
                    Uri.tryParse(e['source'] as String)?.scheme != 'https',
              ))) {
        invalid();
      }
      if (policy.approveBy.isAfter(policy.publishBy) ||
          (value.containsKey('deferred_approve_by') != (provinces != null)) ||
          (policy.deferredApproveBy?.isAfter(policy.publishBy) ?? false) ||
          (provinces != null &&
              (provinces is! List ||
                  provinces.isEmpty ||
                  provinces.any(
                    (p) => p is! String || !RegExp(r'^[A-Z]{2}$').hasMatch(p),
                  ))) ||
          (carry != null &&
              (carry != year - 1 || !values.containsKey('$carry'))) ||
          (carry != null && base != null) ||
          (base != null &&
              (base is! Json ||
                  base.isEmpty ||
                  base.values.any((r) => r is! int || r < 0 || r > 1140))) ||
          ((carry != null || base != null) &&
              (link?.scheme != 'https' ||
                  link?.host != 'www.finanze.gov.it'))) {
        invalid();
      }
      policies[year] = policy;
    }
    if (!policies.keys.toSet().containsAll(years)) invalid();
    return policies;
  }
}
