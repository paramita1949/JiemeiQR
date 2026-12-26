class BoardCalculator {
  const BoardCalculator._();

  static String format({
    required int boxes,
    required int boxesPerBoard,
    int? boxesPerLayer,
  }) {
    if (boxesPerBoard <= 0) {
      throw ArgumentError.value(boxesPerBoard, 'boxesPerBoard');
    }
    if (boxes < 0) throw ArgumentError.value(boxes, 'boxes');
    final boards = boxes ~/ boxesPerBoard;
    final remainingBoxes = boxes % boxesPerBoard;
    if (boards == 0) {
      return formatLoose(boxes: remainingBoxes, boxesPerLayer: boxesPerLayer);
    }
    if (remainingBoxes == 0) return '$boards板';
    final separator = boxesPerLayer == null ? '+' : '＋';
    final loose = formatLoose(
      boxes: remainingBoxes,
      boxesPerLayer: boxesPerLayer,
    );
    return '$boards板$separator$loose';
  }

  /// Layers describe only loose boxes, never the boxes inside whole boards.
  static String formatLoose({required int boxes, int? boxesPerLayer}) {
    if (boxes < 0) throw ArgumentError.value(boxes, 'boxes');
    if (boxesPerLayer == null || boxesPerLayer <= 0 || boxes < boxesPerLayer) {
      return '$boxes箱';
    }
    final layers = boxes ~/ boxesPerLayer;
    final tail = boxes % boxesPerLayer;
    final suffix = tail == 0 ? '$layers层' : '$layers层+$tail箱';
    return '$boxes箱（$suffix）';
  }

  static String formatQuantity({
    required int boxes,
    required int boxesPerBoard,
    int? boxesPerLayer,
  }) {
    final text = format(
      boxes: boxes,
      boxesPerBoard: boxesPerBoard,
      boxesPerLayer: boxesPerLayer,
    );
    return boxes >= boxesPerBoard ? '$boxes箱＝$text' : text;
  }
}
