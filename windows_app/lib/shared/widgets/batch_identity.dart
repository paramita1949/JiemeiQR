import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';

Set<int> batchDifferenceIndexes(String code, Iterable<String> variants) {
  final unique = variants.toSet();
  if (unique.length < 2) return {};
  final indexes = <int>{};
  for (var i = 0; i < code.length; i++) {
    if (unique.map((v) => i < v.length ? v[i] : '').toSet().length > 1) {
      indexes.add(i);
    }
  }
  return indexes;
}

class BatchCodeText extends StatelessWidget {
  const BatchCodeText(
      {super.key,
      required this.database,
      required this.productCode,
      required this.dateBatch,
      required this.batch,
      this.style,
      this.prefix = '',
      this.suffix = ''});
  final AppDatabase database;
  final String productCode, dateBatch, batch, prefix, suffix;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) => FutureBuilder<List<QueryRow>>(
      future: database.customSelect(
          'SELECT p.code,b.date_batch,b.actual_batch FROM batches b JOIN products p ON p.id=b.product_id WHERE p.code=? AND b.date_batch=?',
          variables: [
            Variable.withString(productCode),
            Variable.withString(dateBatch)
          ],
          readsFrom: {
            database.batches,
            database.products
          }).get(),
      builder: (context, snapshot) {
        final variants = (snapshot.data ?? [])
            .where((r) =>
                r.read<String>('code') == productCode &&
                r.read<String>('date_batch') == dateBatch)
            .map((r) => r.read<String>('actual_batch'));
        final indexes = batchDifferenceIndexes(batch, variants);
        final base = style ??
            const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                fontFamily: 'Consolas');
        return Text.rich(
            TextSpan(style: base, children: [
              if (prefix.isNotEmpty) TextSpan(text: prefix),
              for (var i = 0; i < batch.length; i++)
                TextSpan(
                    text: batch[i],
                    style: indexes.contains(i)
                        ? const TextStyle(
                            color: Color(0xFFDC2626),
                            fontWeight: FontWeight.w700)
                        : null),
              if (suffix.isNotEmpty) TextSpan(text: suffix)
            ]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis);
      });
}

class BatchIdentity extends StatelessWidget {
  const BatchIdentity(
      {super.key,
      required this.database,
      required this.code,
      required this.batch,
      required this.date,
      this.name = '',
      this.identityKey});
  final AppDatabase database;
  final String code, batch, date, name;
  final String? identityKey;
  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
        fontFamily: 'Consolas', fontSize: 16, fontWeight: FontWeight.w600);
    return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(spacing: 12, runSpacing: 2, children: [
            Tooltip(
                message: code,
                child: Text(code,
                    key: identityKey == null
                        ? null
                        : ValueKey('inventory-identity-code-$identityKey'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style)),
            BatchCodeText(
                key: identityKey == null
                    ? null
                    : ValueKey('inventory-identity-batch-$identityKey'),
                database: database,
                productCode: code,
                dateBatch: date,
                batch: batch,
                style: style),
            Tooltip(
                message: date,
                child: Text(date,
                    key: identityKey == null
                        ? null
                        : ValueKey('inventory-identity-date-$identityKey'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style))
          ]),
          if (name.isNotEmpty)
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant))
        ]);
  }
}
