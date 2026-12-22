import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';

Map<String, Object?> releaseAt(String repository) => {
      'tag_name': 'windows-v4.7.99',
      'assets': [
        {
          'name': 'Jiemei-Windows-v4.7.99-x64.zip',
          'browser_download_url':
              'https://github.com/$repository/releases/download/windows-v4.7.99/Jiemei-Windows-v4.7.99-x64.zip',
          'size': 100,
        }
      ],
    };

void main() {
  test('accepts JIEMEI Windows ZIP and generates destination release page', () {
    final release = selectWindowsRelease([releaseAt('Booyong/JIEMEI')]);
    expect(release, isNotNull);
    expect(release!.page.toString(),
        'https://github.com/Booyong/JIEMEI/releases/tag/windows-v4.7.99');
  });
  test('rejects old repository and unrelated repository ZIPs', () {
    expect(selectWindowsRelease([releaseAt('paramita1949/JiemeiQR')]), isNull);
    expect(selectWindowsRelease([releaseAt('other/JIEMEI')]), isNull);
  });
  test('ignores Android releases in the shared release repository', () {
    final android = releaseAt('Booyong/JIEMEI');
    android['tag_name'] = 'auto-v4.7.99-r1';
    expect(selectWindowsRelease([android]), isNull);
  });
}
