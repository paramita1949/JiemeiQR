import 'board_calculator.dart';

enum InventoryQuantityUnit { pieces, boxes, boards }

String inventoryQuantityUnitLabel(InventoryQuantityUnit unit) {
  return switch (unit) {
    InventoryQuantityUnit.pieces => '件',
    InventoryQuantityUnit.boxes => '箱',
    InventoryQuantityUnit.boards => '板',
  };
}

String formatInventoryQuantity({
  required int boxes,
  required int piecesPerBox,
  required int boxesPerBoard,
  required InventoryQuantityUnit unit,
}) {
  final safeBoxes = boxes < 0 ? 0 : boxes;
  return switch (unit) {
    InventoryQuantityUnit.pieces =>
      piecesPerBox > 0 ? '${safeBoxes * piecesPerBox}件' : '$safeBoxes箱',
    InventoryQuantityUnit.boxes => '$safeBoxes箱',
    InventoryQuantityUnit.boards => boxesPerBoard <= 0
        ? '$safeBoxes箱'
        : BoardCalculator.format(
            boxes: safeBoxes,
            boxesPerBoard: boxesPerBoard,
          ).replaceAll('+', '＋'),
  };
}
