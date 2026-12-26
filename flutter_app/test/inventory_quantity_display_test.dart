import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/shared/utils/inventory_quantity_display.dart';

void main() {
  test('formats earliest inbound quantity as pieces, boxes, or boards', () {
    expect(
      formatInventoryQuantity(
        boxes: 100,
        piecesPerBox: 12,
        boxesPerBoard: 40,
        unit: InventoryQuantityUnit.pieces,
      ),
      '1200件',
    );
    expect(
      formatInventoryQuantity(
        boxes: 100,
        piecesPerBox: 12,
        boxesPerBoard: 40,
        unit: InventoryQuantityUnit.boxes,
      ),
      '100箱',
    );
    expect(
      formatInventoryQuantity(
        boxes: 100,
        piecesPerBox: 12,
        boxesPerBoard: 40,
        unit: InventoryQuantityUnit.boards,
      ),
      '2板＋20箱',
    );
    expect(
      formatInventoryQuantity(
        boxes: 80,
        piecesPerBox: 12,
        boxesPerBoard: 40,
        unit: InventoryQuantityUnit.boards,
      ),
      '2板',
    );
  });

  test('falls back to boxes for invalid packaging and clamps negative input', () {
    expect(
      formatInventoryQuantity(
        boxes: 8,
        piecesPerBox: 0,
        boxesPerBoard: 0,
        unit: InventoryQuantityUnit.boards,
      ),
      '8箱',
    );
    expect(
      formatInventoryQuantity(
        boxes: -1,
        piecesPerBox: 12,
        boxesPerBoard: 40,
        unit: InventoryQuantityUnit.pieces,
      ),
      '0件',
    );
  });
}
