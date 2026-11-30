import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:forui/forui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import 'app_identity.dart';
import 'notes/note_store.dart';
import 'ui/notebook_theme.dart';
import 'ui/notebook_preferences.dart';
import 'ui/workspace.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  var customTitleBar = false;
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    try {
      await windowManager.ensureInitialized();
      await windowManager.waitUntilReadyToShow(
        WindowOptions(
          minimumSize: const Size(540, 440),
          titleBarStyle: TitleBarStyle.hidden,
          windowButtonVisibility: Platform.isMacOS,
          title: appDisplayName,
        ),
      );
      customTitleBar = true;
    } on PlatformException catch (error) {
      debugPrint('$appDisplayName window: ${error.code}');
    } on MissingPluginException {
      // The platform runner still has its standard window decorations.
    }
  }
  runApp(WorkshopApp(customTitleBar: customTitleBar));
}

class WorkshopApp extends StatefulWidget {
  const WorkshopApp({super.key, this.customTitleBar = false});

  final bool customTitleBar;

  @override
  State<WorkshopApp> createState() => _WorkshopAppState();
}

class _WorkshopAppState extends State<WorkshopApp> {
  NotebookPreferences _preferences = const NotebookPreferences();
  late Future<({NoteStore store, String profile})> _initializing =
      _initialize();

  Future<({NoteStore store, String profile})> _initialize() async {
    final override = Platform.environment['MINOTE_DATA_DIR'];
    final Directory directory;
    if (override != null && override.isNotEmpty) {
      directory = Directory(override).absolute;
    } else {
      final support = await getApplicationSupportDirectory();
      directory = Directory(
        notebookDataPath(support.path, windows: Platform.isWindows),
      );
    }
    await directory.create(recursive: true);
    final store = NoteStore(p.join(directory.path, 'notes.sqlite3'));
    await store.initialize();
    final preferences = NotebookPreferences.decode(
      await store.preference('notebook'),
    );
    if (mounted) setState(() => _preferences = preferences);
    return (store: store, profile: p.join(directory.path, 'WebView2'));
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: appDisplayName,
    debugShowCheckedModeBanner: false,
    themeMode: _preferences.themeMode,
    theme: notebookTheme(Brightness.light, _preferences),
    darkTheme: notebookTheme(Brightness.dark, _preferences),
    builder: (context, child) =>
        FTheme(data: notebookComponents(Theme.of(context)), child: child!),
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: const [
      ...GlobalMaterialLocalizations.delegates,
      FlutterQuillLocalizations.delegate,
      FLocalizations.delegate,
    ],
    home: FutureBuilder(
      future: _initializing,
      builder: (context, snapshot) {
        if (snapshot.data case final setup?) {
          return Workspace(
            store: setup.store,
            profileDirectory: setup.profile,
            customTitleBar: widget.customTitleBar,
            preferences: _preferences,
            onPreferencesChanged: (preferences) async {
              await setup.store.savePreference(
                'notebook',
                preferences.encode(),
              );
              if (mounted) setState(() => _preferences = preferences);
            },
          );
        }
        return Scaffold(
          body: Center(
            child: snapshot.hasError
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('无法打开本机笔记库。请确认应用数据目录可写。'),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: () =>
                            setState(() => _initializing = _initialize()),
                        child: const Text('重试'),
                      ),
                    ],
                  )
                : const CircularProgressIndicator(),
          ),
        );
      },
    ),
  );
}
