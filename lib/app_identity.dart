import 'package:path/path.dart' as p;

const appDisplayName = 'MiNote Workshop';

String notebookDataPath(String supportPath, {required bool windows}) {
  const storageName = 'MiNote';
  final paths = windows ? p.windows : p.posix;
  // Windows derives its support directory from the executable's ProductName.
  // Keep the original data and WebView profile at their established paths.
  final base =
      windows && paths.equals(paths.basename(supportPath), appDisplayName)
      ? paths.join(paths.dirname(supportPath), storageName)
      : supportPath;
  return paths.join(base, storageName);
}
