import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'notes/note_store.dart';
import 'ui/notebook_theme.dart';
import 'ui/workspace.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MiNoteApp());
}

class MiNoteApp extends StatefulWidget {
  const MiNoteApp({super.key});

  @override
  State<MiNoteApp> createState() => _MiNoteAppState();
}

class _MiNoteAppState extends State<MiNoteApp> {
  late Future<({NoteStore store, String profile})> _initializing =
      _initialize();

  Future<({NoteStore store, String profile})> _initialize() async {
    final override = Platform.environment['MINOTE_DATA_DIR'];
    final Directory directory;
    if (override != null && override.isNotEmpty) {
      directory = Directory(override).absolute;
    } else {
      final support = await getApplicationSupportDirectory();
      directory = Directory(p.join(support.path, 'MiNote'));
    }
    await directory.create(recursive: true);
    final store = NoteStore(p.join(directory.path, 'notes.sqlite3'));
    await store.initialize();
    return (store: store, profile: p.join(directory.path, 'WebView2'));
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'MiNote',
    debugShowCheckedModeBanner: false,
    theme: notebookTheme(Brightness.light),
    darkTheme: notebookTheme(Brightness.dark),
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: const [
      ...GlobalMaterialLocalizations.delegates,
      FlutterQuillLocalizations.delegate,
    ],
    home: FutureBuilder(
      future: _initializing,
      builder: (context, snapshot) {
        if (snapshot.data case final setup?) {
          return Workspace(store: setup.store, profileDirectory: setup.profile);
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
