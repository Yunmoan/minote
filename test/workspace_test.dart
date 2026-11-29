import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:mi_note/notes/note.dart';
import 'package:mi_note/notes/note_store.dart';
import 'package:mi_note/ui/notebook_theme.dart';
import 'package:mi_note/ui/workspace.dart';

void main() {
  testWidgets('formatting actions save a genuine checklist with the note', (
    tester,
  ) async {
    final store = _TestStore();
    tester.view.physicalSize = const Size(1160, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: notebookTheme(Brightness.dark),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          quill.FlutterQuillLocalizations.delegate,
        ],
        home: Workspace(store: store, profileDirectory: 'unused'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建笔记'));
    await tester.pumpAndSettle();

    final editor = tester.widget<quill.QuillEditor>(
      find.byType(quill.QuillEditor),
    );
    editor.controller.replaceText(
      0,
      0,
      '整理笔记',
      const TextSelection.collapsed(offset: 4),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('勾选清单'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(store.note?.body, '整理笔记');
    expect(store.note?.richText, contains('unchecked'));
    final reopened = quill.Document.fromJson(
      jsonDecode(store.note!.richText!) as List<dynamic>,
    );
    expect(reopened.toPlainText(), '整理笔记\n');
    reopened.close();

    tester.view.physicalSize = const Size(600, 540);
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回列表'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _TestStore extends NoteStore {
  _TestStore() : super('unused');

  Note? note;

  @override
  Future<CloudLibrary> cloudLibrary() async => const CloudLibrary(folders: []);

  @override
  Future<NotesPage> list({
    required NoteFilter filter,
    String search = '',
    int offset = 0,
  }) async => NotesPage([if (note case final current?) current.summary], false);

  @override
  Future<Note> createLocal({
    String title = '',
    String body = '',
    String? richText,
  }) async => note = Note.local(title: title, body: body, richText: richText);

  @override
  Future<Note> saveLocal(
    String id,
    String title,
    String body, {
    String? richText,
  }) async =>
      note = Note(summary: note!.summary, body: body, richText: richText);
}
