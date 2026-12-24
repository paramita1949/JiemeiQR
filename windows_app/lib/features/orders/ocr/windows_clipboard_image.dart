import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

const _maxImageBytes = 64 * 1024 * 1024;

/// Read image content, not copied paths, and leave the clipboard untouched.
Future<Uint8List?> readWindowsClipboardImage() async {
  if (!Platform.isWindows) return null;
  final pngFormat = using((arena) =>
      RegisterClipboardFormat('PNG'.toNativeUtf16(allocator: arena)));
  if ((pngFormat == 0 || IsClipboardFormatAvailable(pngFormat) == 0) &&
      IsClipboardFormatAvailable(CF_DIB) == 0 &&
      IsClipboardFormatAvailable(CF_DIBV5) == 0 &&
      IsClipboardFormatAvailable(CF_BITMAP) == 0) {
    return null;
  }
  if (OpenClipboard(0) == 0) throw StateError('Clipboard is busy');
  try {
    if (pngFormat != 0) {
      final png = _readGlobalImage(pngFormat);
      if (png != null) return png;
    }
    for (final format in [CF_DIBV5, CF_DIB]) {
      final dib = _readGlobalImage(format);
      if (dib != null) {
        final bmp = _wrapDib(dib);
        if (bmp != null) return bmp;
      }
    }
    final bitmap = GetClipboardData(CF_BITMAP);
    return bitmap == 0 ? null : using((arena) => _readBitmap(bitmap, arena));
  } finally {
    CloseClipboard();
  }
}

Uint8List? _readGlobalImage(int format) {
  final handle = Pointer<Void>.fromAddress(GetClipboardData(format));
  if (handle == nullptr) return null;
  final size = GlobalSize(handle);
  if (size <= 0) return null;
  if (size > _maxImageBytes) throw StateError('Clipboard image too large');
  final bytes = GlobalLock(handle).cast<Uint8>();
  if (bytes == nullptr) return null;
  try {
    return Uint8List.fromList(bytes.asTypedList(size));
  } finally {
    GlobalUnlock(handle);
  }
}

// Clipboard DIBs lack the 14-byte file header required by BMP decoders.
Uint8List? _wrapDib(Uint8List dib) {
  if (dib.length < 40) return null;
  final data = ByteData.sublistView(dib);
  final header = data.getUint32(0, Endian.little);
  if (header < 40 || header > dib.length) return null;
  final width = data.getInt32(4, Endian.little);
  final height = data.getInt32(8, Endian.little).abs();
  final bpp = data.getUint16(14, Endian.little);
  final compression = data.getUint32(16, Endian.little);
  if (width <= 0 ||
      height <= 0 ||
      !const [1, 4, 8, 16, 24, 32].contains(bpp) ||
      !const [BI_RGB, BI_BITFIELDS].contains(compression)) {
    return null;
  }
  final colorsUsed = data.getUint32(32, Endian.little);
  final palette = colorsUsed != 0 ? colorsUsed : (bpp <= 8 ? 1 << bpp : 0);
  final masks = header == 40 && compression == BI_BITFIELDS ? 12 : 0;
  final offset = header + masks + palette * 4;
  final rowSize = ((width * bpp + 31) ~/ 32) * 4;
  if (offset > dib.length || height > (dib.length - offset) ~/ rowSize) {
    return null;
  }
  const fileHeader = 14;
  final bmp = Uint8List(fileHeader + dib.length);
  ByteData.sublistView(bmp)
    ..setUint16(0, 0x4d42, Endian.little)
    ..setUint32(2, bmp.length, Endian.little)
    ..setUint32(10, fileHeader + offset, Endian.little);
  bmp.setAll(fileHeader, dib);
  return bmp;
}

// Fallback for clipboard owners exposing an HBITMAP instead of packed DIB.
Uint8List _readBitmap(int bitmap, Arena arena) {
  final header = arena<BITMAP>();
  if (GetObject(bitmap, sizeOf<BITMAP>(), header) == 0) {
    throw StateError('Clipboard bitmap could not be read');
  }
  final width = header.ref.bmWidth, height = header.ref.bmHeight.abs();
  final stride = (width * 3 + 3) & ~3;
  final size = stride * height;
  if (width <= 0 || height <= 0 || size > _maxImageBytes) {
    throw StateError('Unsupported clipboard bitmap dimensions');
  }
  final info = arena<BITMAPINFO>();
  info.ref.bmiHeader
    ..biSize = sizeOf<BITMAPINFOHEADER>()
    ..biWidth = width
    ..biHeight = height
    ..biPlanes = 1
    ..biBitCount = 24
    ..biCompression = BI_RGB;
  final pixels = arena<Uint8>(size);
  final dc = CreateCompatibleDC(0);
  if (dc == 0) throw StateError('Clipboard bitmap context unavailable');
  try {
    if (GetDIBits(dc, bitmap, 0, height, pixels, info, 0) != height) {
      throw StateError('Clipboard bitmap pixels could not be read');
    }
  } finally {
    DeleteDC(dc);
  }
  const fileHeaderSize = 14, pixelOffset = fileHeaderSize + 40;
  final bmp = Uint8List(pixelOffset + size);
  ByteData.sublistView(bmp)
    ..setUint16(0, 0x4d42, Endian.little)
    ..setUint32(2, bmp.length, Endian.little)
    ..setUint32(10, pixelOffset, Endian.little);
  bmp.setRange(fileHeaderSize, pixelOffset,
      info.cast<Uint8>().asTypedList(pixelOffset - fileHeaderSize));
  bmp.setRange(pixelOffset, bmp.length, pixels.asTypedList(size));
  return bmp;
}
