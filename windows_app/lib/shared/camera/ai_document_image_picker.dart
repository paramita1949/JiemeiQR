import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:qrscan_windows/shared/platform/platform_capabilities.dart';

Future<File?> pickAiDocumentImage(
  ImageSource source, {
  ImagePicker? imagePicker,
}) async {
  final picked = await (imagePicker ?? ImagePicker()).pickImage(
    source: isWindowsDesktop && source == ImageSource.camera
        ? ImageSource.gallery
        : source,
    preferredCameraDevice: CameraDevice.rear,
  );
  return picked == null ? null : File(picked.path);
}
