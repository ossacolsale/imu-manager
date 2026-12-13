import 'package:flutter/material.dart';

import 'calculation_report.dart';
import 'presentation.dart';

/// The same column geometry is used for individual property sections.
class ResultGrid extends StatelessWidget {
  const ResultGrid({
    super.key,
    required this.headings,
    required this.rows,
    this.numericFrom = 2,
    this.showHeadings = true,
  });

  final List<String> headings;
  final List<List<Widget>> rows;
  final int numericFrom;
  final bool showHeadings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Table(
      columnWidths: {
        0: FlexColumnWidth(headings.length == 2 ? 1 : 2),
        if (headings.length > 2) 1: const FlexColumnWidth(.75),
      },
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      border: TableBorder(
        horizontalInside: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      children: [
        if (showHeadings)
          TableRow(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
            ),
            children: [
              for (final (i, label) in headings.indexed)
                _cell(
                  i,
                  Text(
                    label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        for (final row in rows)
          TableRow(
            children: [for (final (i, item) in row.indexed) _cell(i, item)],
          ),
      ],
    );
  }

  Widget _cell(int i, Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
    child: Align(
      alignment: i >= numericFrom
          ? Alignment.centerRight
          : Alignment.centerLeft,
      child: child,
    ),
  );
}

List<Widget> reportCells(ReportRow row, Widget title) => [
  title,
  Text(row.tribute ?? '—'),
  reportCell(row.amounts.advance),
  reportCell(row.amounts.balance),
  reportCell(row.amounts.annual),
];

Widget reportCell(int? amount) => amount == null
    ? Semantics(
        label: 'Importo non disponibile',
        excludeSemantics: true,
        child: Text('—'),
      )
    : Text(
        amountText(amount),
        textAlign: TextAlign.right,
        style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      );
