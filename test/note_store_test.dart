import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:minote_workshop/notes/note.dart';
import 'package:minote_workshop/notes/note_store.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory directory;
  late NoteStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('minote-store-test-');
    store = NoteStore(p.join(directory.path, 'notes.sqlite3'));
    await store.initialize();
  });

  tearDown(() async {
    for (final name in [
      'notes.sqlite3-wal',
      'notes.sqlite3-shm',
      'notes.sqlite3',
    ]) {
      final file = File(p.join(directory.path, name));
      if (await file.exists()) await file.delete();
    }
    await directory.delete();
  });

  const all = NoteFilter(NoteCollection.all);
  const trash = NoteFilter(NoteCollection.trash);

  test(
    'upgrades a text-only database and stores formatting independently',
    () async {
      final original = await store.createLocal(title: '旧笔记', body: '已有文字');
      final database = sqlite3.open(store.path);
      try {
        database.execute('''DROP INDEX notes_cloud_id;
          ALTER TABLE notes DROP COLUMN cloud_id; ALTER TABLE notes DROP COLUMN cloud_tag;
          ALTER TABLE notes DROP COLUMN cloud_format; ALTER TABLE notes DROP COLUMN cloud_extra;
          ALTER TABLE notes DROP COLUMN cloud_pending; ALTER TABLE notes DROP COLUMN cloud_revision;
          ALTER TABLE notes DROP COLUMN upload_key; ALTER TABLE notes DROP COLUMN upload_revision;
          ALTER TABLE cloud_state DROP COLUMN account_key;
          DROP TABLE preferences; DROP TABLE note_conflicts; DROP TABLE todos;
          ALTER TABLE notes DROP COLUMN rich_text; PRAGMA user_version = 1;''');
      } finally {
        database.close();
      }
      await store.initialize();
      expect((await store.read(original.summary.id))?.body, '已有文字');

      const richText =
          '[{"insert":"已有文字","attributes":{"bold":true}},{"insert":"\\n"}]';
      await store.saveLocal(
        original.summary.id,
        '旧笔记',
        '已有文字',
        richText: richText,
      );
      expect((await store.read(original.summary.id))?.richText, richText);
      expect(
        (await store.list(filter: all, search: '有文字')).items.single.id,
        original.summary.id,
      );
    },
  );

  test(
    'local edits survive reopen, short Chinese searches and pin/trash/restore',
    () async {
      final note = await store.createLocal();
      final id = note.summary.id;
      await store.saveLocal(id, '旅途记录', '周五带上相机，Code "A7"。');
      await store.createLocal(title: '采购清单', body: '耳机');
      final reopened = NoteStore(store.path);
      await reopened.initialize();
      expect((await reopened.read(id))?.body, '周五带上相机，Code "A7"。');

      for (final term in ['相机', '带上相机', 'code "a7"']) {
        final page = await reopened.list(filter: all, search: term);
        expect(page.items.map((row) => row.id), [id]);
      }

      await reopened.setPinned(id, true);
      expect((await reopened.list(filter: all)).items.first.id, id);
      await reopened.setTrashed(id, true);
      expect((await reopened.list(filter: all, search: '带上相机')).items, isEmpty);
      expect((await reopened.list(filter: trash)).items.single.id, id);
      await reopened.setTrashed(id, false);
      await reopened.saveLocal(id, '旅途记录', '拍摄设备已经收好。');
      expect((await reopened.list(filter: all, search: '带上相机')).items, isEmpty);
      expect(
        (await reopened.list(filter: all, search: '拍摄设备')).items.single.id,
        id,
      );
    },
  );

  test(
    'cloud refresh rolls back on failure and preserves local drafts',
    () async {
      final local = await store.createLocal(title: '本机草稿');
      const folder = NoteFolder('f1', '工作');
      await store.replaceCloud(
        notes: [_cloud('1', '云端旧正文')],
        folders: [folder],
      );

      await expectLater(
        store.replaceCloud(
          notes: [_cloud('2', '云端新正文')],
          folders: [folder, folder],
        ),
        throwsA(isA<Exception>()),
      );
      expect((await store.cloudLibrary()).folders.single.name, '工作');
      expect((await store.read('xiaomi:1'))?.body, '云端旧正文');
      expect(await store.read('xiaomi:2'), isNull);

      await store.replaceCloud(
        notes: [_cloud('2', '云端新正文')],
        folders: [folder],
      );
      const inFolder = NoteFilter(NoteCollection.xiaomi, folderId: 'f1');
      expect(
        (await store.list(filter: inFolder, search: '新正文')).items.single.id,
        'xiaomi:2',
      );
      expect(await store.read('xiaomi:1'), isNull);
      await store.clearCloud();
      expect((await store.cloudLibrary()).importedAt, isNull);
      expect((await store.list(filter: all)).items.single.id, local.summary.id);
    },
  );

  test('list reads summaries one page at a time', () async {
    final notes = List.generate(
      NoteStore.pageSize + 3,
      (index) => _cloud('$index', '$index'),
    );
    await store.replaceCloud(notes: notes, folders: []);
    final first = await store.list(filter: all);
    final second = await store.list(filter: all, offset: first.items.length);
    expect(first.hasMore, isTrue);
    expect(second.hasMore, isFalse);
    expect(
      {...first.items, ...second.items}.map((note) => note.id).toSet(),
      hasLength(notes.length),
    );
  });
}

Note _cloud(String id, String body) => Note(
  summary: NoteSummary(
    id: 'xiaomi:$id',
    source: NoteSource.xiaomi,
    title: '',
    preview: body,
    folderId: 'f1',
    createdAt: 1,
    modifiedAt: 1,
  ),
  body: body,
);
