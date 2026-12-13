import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../civil_date.dart';
import '../native/engine.dart';

class MefPolicy {
  MefPolicy(this.data);
  final Json data;

  DateTime get approveBy => DateTime.parse(data['approve_by'] as String);
  DateTime get publishBy => DateTime.parse(data['publish_by'] as String);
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
      for (final key in ['approve_by', 'publish_by', 'deferred_approve_by']) {
        final date = value[key];
        if (key == 'deferred_approve_by' && date == null) continue;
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
    return policies;
  }
}
