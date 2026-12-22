// ignore_for_file: avoid_print
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('PNG decode and ZIP round trip share compatible image archive APIs', () {
    final source = img.Image(width: 2, height: 2);
    source.setPixelRgba(0, 0, 11, 22, 33, 255);
    source.setPixelRgba(1, 1, 77, 88, 99, 255);
    final png = img.encodePng(source);
    final files = Archive()..addFile(ArchiveFile('location.png', png.length, png));
    final zip = ZipEncoder().encode(files);
    final extracted = ZipDecoder().decodeBytes(zip, verify: true);
    final decoded = img.decodePng(extracted.findFile('location.png')!.content);
    expect(decoded, isNotNull);
    expect(decoded!.width, 2);
    expect(decoded.height, 2);
    expect(decoded.getPixel(0, 0).r, 11);
    expect(decoded.getPixel(0, 0).g, 22);
    expect(decoded.getPixel(1, 1).b, 99);
    print('IMAGE_ARCHIVE PNG2x2 ZIP_CRC=true pixels=11,22,33;77,88,99 roundTrip=true');
  });
}
