import 'package:flutter_test/flutter_test.dart';
import 'package:minote_workshop/app_identity.dart';

void main() {
  test(
    'the renamed Windows executable uses the original notebook directory',
    () {
      const support = r'C:\Users\reader\AppData\Roaming\app.minote';
      expect(
        notebookDataPath('$support\\$appDisplayName', windows: true),
        r'C:\Users\reader\AppData\Roaming\app.minote\MiNote\MiNote',
      );
      expect(
        notebookDataPath('$support\\MiNote', windows: true),
        r'C:\Users\reader\AppData\Roaming\app.minote\MiNote\MiNote',
      );
    },
  );

  test('the bundle identifier still determines the macOS data directory', () {
    expect(
      notebookDataPath(
        '/Users/reader/Library/Application Support/app.minote.miNote',
        windows: false,
      ),
      '/Users/reader/Library/Application Support/app.minote.miNote/MiNote',
    );
  });
}
