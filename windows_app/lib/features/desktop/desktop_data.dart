import 'package:drift/drift.dart';
import 'package:flutter/material.dart' show DateTimeRange;
import 'desktop_dates.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';

enum DesktopOrderSort {
  unfinishedNewest('未完成优先 · 最新'),
  newest('创建时间 · 最新'),
  oldest('创建时间 · 最早'),
  modified('最近修改'),
  waybillDate('运单日期 · 最新');

  const DesktopOrderSort(this.label);
  final String label;
  String get sql => switch (this) {
        unfinishedNewest =>
          'CASE WHEN o.status = 2 THEN 1 ELSE 0 END ASC, o.created_at DESC, o.id DESC',
        newest => 'o.created_at DESC, o.id DESC',
        oldest => 'o.created_at ASC, o.id ASC',
        modified => 'COALESCE(o.updated_at,o.created_at) DESC, o.id DESC',
        waybillDate => 'o.order_date DESC, o.id DESC',
      };
}

enum DesktopOrderRule {
  all('全部商品条件'),
  partial('未拣齐'),
  ready('拣齐待确认'),
  empty('缺商品');

  const DesktopOrderRule(this.label);
  final String label;
}

class DesktopOverview {
  const DesktopOverview(
      {required this.inventoryPieces,
      required this.frozenBoxes,
      required this.todayOrders,
      required this.unfinishedOrders});
  final int inventoryPieces;
  final int frozenBoxes;
  final int todayOrders;
  final int unfinishedOrders;
}

class DesktopChartPoint {
  const DesktopChartPoint(
      {required this.start,
      required this.end,
      required this.label,
      this.orders = 0,
      this.inbound = 0,
      this.outbound = 0});
  final DateTime start;
  final DateTime end;
  final String label;
  final int orders;
  final int inbound;
  final int outbound;
}

class DesktopOrderRow {
  const DesktopOrderRow(
      {required this.id,
      required this.waybill,
      required this.merchant,
      required this.date,
      required this.status,
      required this.urgent,
      required this.boxes,
      required this.lines,
      DateTime? createdAt})
      : createdAt = createdAt ?? date;
  final int id;
  final String waybill;
  final String merchant;
  final DateTime date, createdAt;
  final OrderStatus status;
  final bool urgent;
  final int boxes;
  final int lines;
}

/// Read-only queries. The shell never owns, closes, or replaces this database.
class DesktopData {
  DesktopData(this.database);
  final AppDatabase database;

  Future<DesktopOverview> overview({DateTime? now}) async {
    final today = now ?? DateTime.now();
    final start = DateTime(today.year, today.month, today.day);
    final row = await database.customSelect('''
      SELECT COALESCE(SUM(CASE WHEN order_date >= ? AND order_date < ?
        THEN 1 ELSE 0 END), 0) AS today,
        COALESCE(SUM(CASE WHEN status != ? THEN 1 ELSE 0 END), 0) AS unfinished
      FROM orders
    ''', variables: [
      Variable.withDateTime(start),
      Variable.withDateTime(DateTime(start.year, start.month, start.day + 1)),
      Variable.withInt(OrderStatus.done.index),
    ], readsFrom: {
      database.orders
    }).getSingle();
    final stock = StockDao(database);
    return DesktopOverview(
      inventoryPieces: await stock.totalInventoryPiecesAt(today),
      frozenBoxes: await stock.totalFrozenBoxes(),
      todayOrders: row.read<int>('today'),
      unfinishedOrders: row.read<int>('unfinished'),
    );
  }

  /// Explicit local calendar boundaries passed through Drift's DateTime
  /// variables avoid SQLite UTC strftime changing a local day/month.
  Future<List<DesktopChartPoint>> chart(
      {DateTime? now, bool monthly = false, int count = 7}) async {
    if (count < 1 || count > 36) throw RangeError.range(count, 1, 36);
    final date = now ?? DateTime.now();
    final periods = List.generate(count, (index) {
      final offset = index - count + 1;
      final start = monthly
          ? DateTime(date.year, date.month + offset)
          : DateTime(date.year, date.month, date.day + offset);
      final end = monthly
          ? DateTime(start.year, start.month + 1)
          : DateTime(start.year, start.month, start.day + 1);
      return DesktopChartPoint(
          start: start,
          end: end,
          label: monthly
              ? '${start.year}-${start.month.toString().padLeft(2, '0')}'
              : '${start.month}/${start.day}');
    });
    final placeholders = List.filled(count, '(?, ?, ?)').join(', ');
    final variables = <Variable>[];
    for (var index = 0; index < periods.length; index++) {
      variables.addAll([
        Variable.withInt(index),
        Variable.withDateTime(periods[index].start),
        Variable.withDateTime(periods[index].end)
      ]);
    }
    // Separate aggregates prevent multiplying order counts by movement rows.
    final rows = await database
        .customSelect(
            '''
      WITH periods(position, starts, ends) AS (VALUES $placeholders),
      order_counts AS (
        SELECT p.position, COUNT(o.id) AS orders
        FROM periods p LEFT JOIN orders o
          ON o.order_date >= p.starts AND o.order_date < p.ends
        GROUP BY p.position
      ), flows AS (
        SELECT p.position,
          COALESCE(SUM(CASE WHEN m.type IN
            (${StockMovementType.initial.index}, ${StockMovementType.inAdjust.index})
            THEN m.boxes ELSE 0 END), 0) AS inbound,
          COALESCE(SUM(CASE WHEN m.type IN
            (${StockMovementType.orderOut.index}, ${StockMovementType.transferOut.index},
             ${StockMovementType.lossOut.index})
            THEN m.boxes ELSE 0 END), 0) AS outbound
        FROM periods p LEFT JOIN stock_movements m
          ON m.movement_date >= p.starts AND m.movement_date < p.ends
        GROUP BY p.position
      )
      SELECT p.position, o.orders, f.inbound, f.outbound
      FROM periods p JOIN order_counts o ON o.position = p.position
        JOIN flows f ON f.position = p.position
      ORDER BY p.position
    ''',
            variables: variables,
            readsFrom: {database.orders, database.stockMovements})
        .get();
    return List.unmodifiable(rows.map((row) {
      final period = periods[row.read<int>('position')];
      return DesktopChartPoint(
          start: period.start,
          end: period.end,
          label: period.label,
          orders: row.read<int>('orders'),
          inbound: row.read<int>('inbound'),
          outbound: row.read<int>('outbound'));
    }));
  }

  Stream<List<DesktopOrderRow>> watchOrders(
      {String search = '',
      DesktopOrderSort sort = DesktopOrderSort.unfinishedNewest,
      DesktopOrderRule rule = DesktopOrderRule.all,
      bool createdDate = false,
      OrderStatus? status,
      int offset = 0,
      int limit = 50,
      DateTimeRange? range,
      bool urgentOnly = false,
      bool exceptionOnly = false,
      bool pickedOnly = false,
      int? batchId,
      int? orderId}) {
    final conditions = <String>[];
    final variables = <Variable>[];
    if (orderId != null) {
      conditions.add('o.id = ?');
      variables.add(Variable.withInt(orderId));
    } else {
      if (search.trim().isNotEmpty) {
        conditions.add(
            "(instr(o.waybill_no, ?) > 0 OR instr(o.merchant_name, ?) > 0 OR instr(COALESCE(o.remark,''), ?) > 0 OR EXISTS (SELECT 1 FROM order_items si JOIN products p ON p.id=si.product_id JOIN batches b ON b.id=si.batch_id WHERE si.order_id=o.id AND (instr(p.name, ?) > 0 OR instr(p.code, ?) > 0 OR instr(b.actual_batch, ?) > 0 OR instr(b.date_batch, ?) > 0 OR instr(COALESCE(b.location,''), ?) > 0)))");
        variables.addAll(
            List.generate(8, (_) => Variable.withString(search.trim())));
      }
      if (status != null) {
        conditions.add('o.status = ?');
        variables.add(Variable.withInt(status.index));
      }
      if (range != null) {
        final field = createdDate ? 'o.created_at' : 'o.order_date';
        conditions.add('$field >= ? AND $field < ?');
        variables.addAll([
          Variable.withDateTime(desktopDay(range.start)),
          Variable.withDateTime(
              DateTime(range.end.year, range.end.month, range.end.day + 1))
        ]);
      }
      if (rule == DesktopOrderRule.partial) {
        conditions.add(
            'o.status=0 AND EXISTS (SELECT 1 FROM order_items r WHERE r.order_id=o.id AND r.is_picked=0)');
      }
      if (rule == DesktopOrderRule.ready) {
        conditions.add(
            'o.status=0 AND EXISTS (SELECT 1 FROM order_items r WHERE r.order_id=o.id) AND NOT EXISTS (SELECT 1 FROM order_items r WHERE r.order_id=o.id AND r.is_picked=0)');
      }
      if (rule == DesktopOrderRule.empty) {
        conditions.add(
            'NOT EXISTS (SELECT 1 FROM order_items r WHERE r.order_id=o.id)');
      }
      if (urgentOnly) conditions.add('o.is_urgent = 1');
      if (exceptionOnly) {
        conditions.add(
            'EXISTS (SELECT 1 FROM order_items e WHERE e.order_id=o.id AND e.is_exception=1)');
      }
      if (pickedOnly) {
        conditions.add(
            'EXISTS (SELECT 1 FROM order_items e WHERE e.order_id=o.id AND e.is_picked=1)');
      }
      if (batchId != null) {
        conditions.add(
            'EXISTS (SELECT 1 FROM order_items e WHERE e.order_id=o.id AND e.batch_id=?)');
        variables.add(Variable.withInt(batchId));
      }
    }
    variables.addAll([Variable.withInt(limit), Variable.withInt(offset)]);
    return database
        .customSelect(
            '''
      SELECT o.id, o.waybill_no, o.merchant_name, o.order_date, o.created_at, o.status,
        o.is_urgent, COUNT(i.id) AS lines, COALESCE(SUM(i.boxes), 0) AS boxes
      FROM orders o LEFT JOIN order_items i ON i.order_id = o.id
      ${conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}'}
      GROUP BY o.id
      ORDER BY ${sort.sql}
      LIMIT ? OFFSET ?
    ''',
            variables: variables,
            readsFrom: {
              database.orders,
              database.orderItems,
              database.products,
              database.batches
            })
        .watch()
        .map((rows) => rows
            .map((row) => DesktopOrderRow(
                  id: row.read<int>('id'),
                  waybill: row.read<String>('waybill_no'),
                  merchant: row.read<String>('merchant_name'),
                  date: row.read<DateTime>('order_date'),
                  createdAt: row.read<DateTime>('created_at'),
                  status: OrderStatus.values[row.read<int>('status')],
                  urgent: row.read<bool>('is_urgent'),
                  boxes: row.read<int>('boxes'),
                  lines: row.read<int>('lines'),
                ))
            .toList(growable: false));
  }
}
