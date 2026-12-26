import 'package:drift/drift.dart';

import 'products.dart';

@DataClassName('BatchRecord')
class Batches extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get productId => integer().references(Products, #id)();
  TextColumn get actualBatch => text()();
  TextColumn get dateBatch => text()();

  /// Business inbound date, unknown for legacy records until explicitly entered.
  DateTimeColumn get receivedAt => dateTime().nullable()();
  IntColumn get initialBoxes => integer()();
  IntColumn get frozenBoxes => integer().withDefault(const Constant(0))();
  IntColumn get boxesPerBoard => integer()();
  IntColumn get boxesPerLayer => integer().nullable()();
  TextColumn get stackingPattern => text().nullable()();
  TextColumn get location => text().nullable()();

  /// 有序的库位图片内容，随批号备份。
  TextColumn get locationImages => text().withDefault(const Constant('[]'))();
  BoolColumn get hasShipped => boolean().withDefault(const Constant(false))();
  BoolColumn get tsRequired => boolean().withDefault(const Constant(false))();
  TextColumn get remark => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
}
