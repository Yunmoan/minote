import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:minote_workshop/notes/note.dart';
import 'package:minote_workshop/notes/note_store.dart';
import 'package:minote_workshop/notes/todo.dart';
import 'package:minote_workshop/ui/conflict_dialog.dart';
import 'package:minote_workshop/ui/notebook_theme.dart';
import 'package:minote_workshop/ui/notebook_preferences.dart';
import 'package:minote_workshop/ui/todo_pane.dart';
import 'package:minote_workshop/ui/workspace.dart';
import 'package:minote_workshop/ui/workspace_panes.dart';

void main() {
  testWidgets('formatting actions save a genuine checklist with the note', (
    tester,
  ) async {
    final store = _TestStore();
    NotebookPreferences? chosen;
    await _mountWorkspace(
      tester,
      store,
      onPreferencesChanged: (prefs) async => chosen = prefs,
    );
    await tester.tap(find.text('新建笔记'));
    await tester.pumpAndSettle();
    expect(store.note, isNull);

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
    await tester.pump(const Duration(milliseconds: 2800));
    expect(store.note, isNull);
    await tester.pump(const Duration(milliseconds: 200));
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

    await tester.tap(find.byTooltip('格式预览'));
    await tester.pumpAndSettle();
    expect(find.text('排版预览'), findsOneWidget);
    await tester.tap(find.text('原文'));
    await tester.pumpAndSettle();
    expect(find.textContaining('- [ ] 整理笔记'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('湖蓝'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(chosen?.accent, NotebookAccent.blue);

    final context = tester.element(find.byType(Workspace));
    final resolution = showDialog<ConflictResolution>(
      context: context,
      builder: (_) => ConflictDialog(
        local: Note.local(title: '活动事项', body: '本机更新。'),
        conflict: const NoteConflict(
          copyId: 'local',
          remoteId: 'xiaomi:n1',
          cloudTag: '2',
          cloudTitle: '活动事项',
          cloudBody: '手机上的修改。',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('手机上的修改。'), findsOneWidget);
    expect(find.text('本机更新。'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('保留两份'));
    await tester.pumpAndSettle();
    expect(await resolution, ConflictResolution.keepBoth);
  });

  testWidgets(
    'navigation keeps the visible page until the latest result is ready',
    (tester) async {
      final store = _NavigationStore();
      final all = Note.local(title: '原列表');
      final pinned = Note.local(title: '目标笔记');
      store.note = all;
      await _mountWorkspace(tester, store);

      NotesListPane list() => tester.widget(find.byType(NotesListPane));
      FButton createButton() =>
          tester.widget(find.widgetWithText(FButton, '新建笔记'));

      await tester.tap(find.text('本机笔记'));
      await tester.pump();
      expect(list().filter.collection, NoteCollection.all);
      expect(list().notes.single.id, all.summary.id);
      expect(createButton().onPress, isNotNull);

      await tester.tap(find.text('置顶笔记'));
      await tester.pump();
      expect(list().filter.collection, NoteCollection.all);
      store.pinned.complete(NotesPage([pinned.summary], false));
      await tester.pumpAndSettle();
      expect(list().filter.collection, NoteCollection.pinned);
      expect(list().notes.single.id, pinned.summary.id);
      store.local.complete(const NotesPage([], false));
      await tester.pumpAndSettle();
      expect(list().filter.collection, NoteCollection.pinned);

      await tester.tap(find.text('未完成'));
      await tester.pump();
      expect(list().filter.collection, NoteCollection.pinned);
      expect(createButton().onPress, isNotNull);
      store.todos.complete(const [
        TodoItem(
          id: 'todo-1',
          text: TodoText(title: '这里有一条待办'),
          modifiedAt: 0,
          pending: TodoPending.clean,
          revision: 0,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('这里有一条待办'), findsOneWidget);
      await tester.tap(find.text('全部笔记'));
      await tester.pumpAndSettle();
      expect(find.byType(TodoPane), findsNothing);
      await tester.tap(find.text('未完成'));
      await tester.pumpAndSettle();
      expect(find.text('这里有一条待办'), findsOneWidget);
      expect(store.todoReads, 1);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _mountWorkspace(
  WidgetTester tester,
  NoteStore store, {
  Future<void> Function(NotebookPreferences)? onPreferencesChanged,
}) async {
  tester.view.physicalSize = const Size(1160, 740);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: notebookTheme(Brightness.dark),
      builder: (context, child) =>
          FTheme(data: notebookComponents(Theme.of(context)), child: child!),
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: const [
        ...GlobalMaterialLocalizations.delegates,
        quill.FlutterQuillLocalizations.delegate,
        FLocalizations.delegate,
      ],
      home: Workspace(
        store: store,
        profileDirectory: 'unused',
        onPreferencesChanged: onPreferencesChanged,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _NavigationStore extends _TestStore {
  final local = Completer<NotesPage>();
  final pinned = Completer<NotesPage>();
  final todos = Completer<List<TodoItem>>();
  int todoReads = 0;

  @override
  Future<NotesPage> list({
    required NoteFilter filter,
    String search = '',
    int offset = 0,
  }) => switch (filter.collection) {
    NoteCollection.local => local.future,
    NoteCollection.pinned => pinned.future,
    _ => super.list(filter: filter, search: search, offset: offset),
  };

  @override
  Future<List<TodoItem>> listTodos() {
    todoReads++;
    return todos.future;
  }
}

class _TestStore extends NoteStore {
  _TestStore() : super('unused');

  Note? note;

  @override
  Future<CloudLibrary> cloudLibrary() async => const CloudLibrary(folders: []);

  @override
  Future<CloudCacheState> syncCache() async => const CloudCacheState(null, {});

  @override
  Future<NoteConflict?> conflictFor(String id) async => null;

  @override
  Future<NotesPage> list({
    required NoteFilter filter,
    String search = '',
    int offset = 0,
  }) async => NotesPage([if (note case final current?) current.summary], false);

  @override
  Future<Note> createLocal({
    String? draftId,
    String title = '',
    String body = '',
    String? richText,
    bool sync = false,
  }) async => note = Note.local(
    id: draftId,
    title: title,
    body: body,
    richText: richText,
  );

  @override
  Future<Note> saveLocal(
    String id,
    String title,
    String body, {
    String? richText,
    String? expectedCloudTag,
    int? expectedCloudRevision,
  }) async =>
      note = Note(summary: note!.summary, body: body, richText: richText);
}
