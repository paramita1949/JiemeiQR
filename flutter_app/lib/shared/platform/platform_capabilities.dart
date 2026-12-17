import 'package:flutter/foundation.dart';

// Use Flutter's platform (not the test host OS) so Android overrides keep
// exercising the original Android channels in widget/unit tests.
bool get isWindowsDesktop =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

bool get supportsAndroidChannels =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
