import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:minote_workshop/cloud/cloud_sync.dart';
import 'package:minote_workshop/cloud/xiaomi_notes.dart';
import 'package:minote_workshop/notes/note.dart';
import 'package:minote_workshop/notes/note_store.dart';
import 'package:minote_workshop/ui/conflict_dialog.dart';
import 'package:path/path.dart' as p;

const _cloud = NoteFilter(NoteCollection.xiaomi);
const _local = NoteFilter(NoteCollection.local);

void main() {
  late Directory directory;
  late NoteStore store;
  late _CloudFixture server;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('minote-sync-test-');
    store = NoteStore(p.join(directory.path, 'notes.sqlite3'));
    await store.initialize();
    server = _CloudFixture(store);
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

  test('an imported note can write to its original remote id', () async {
    server.change();
    expect((await server.sync()).downloaded, 1);
    final note = (await store.list(filter: _cloud)).items.single;
    final detail = (await store.read(note.id))!;
    expect(detail.editable, isTrue);
    await store.saveLocal(
      note.id,
      '活动事项',
      '改自桌面。',
      expectedCloudTag: detail.cloud!.tag,
    );
    expect((await server.sync()).uploaded, 1);
    expect(server.remote['n1']?['content'], contains('改自桌面。'));
    expect((await store.pendingCloud()), isEmpty);
    expect((await store.read(note.id))?.cloud?.id, 'n1');
    expect((await server.sync()).downloaded, 0);
  });

  test(
    'conflict records both versions and a chosen local version can be queued',
    () async {
      server.change();
      await server.sync();
      await store.saveLocal(
        'xiaomi:n1',
        '活动事项',
        '本机更新。',
        expectedCloudTag: '1',
      );
      server.change(tag: '2', content: '手机上的修改。');
      expect((await server.sync()).conflicts, 1);
      expect(server.writes, 0);
      final copy = (await store.list(filter: _local)).items.single;
      final conflict = (await store.conflictFor(copy.id))!;
      expect(conflict.cloudBody, '手机上的修改。');
      expect((await store.read(copy.id))?.body, '本机更新。');
      expect(compareNoteLines('相同\n手机上的修改。', '相同\n本机更新。').last, (
        cloud: '手机上的修改。',
        local: '本机更新。',
        cloudLine: 2,
        localLine: 2,
        changed: true,
      ));
      expect(
        await store.resolveConflict(copy.id, ConflictResolution.useLocal),
        isTrue,
      );
      expect((await server.sync()).uploaded, 1);
      expect(await store.conflictFor(copy.id), isNull);
      expect(server.remote['n1']?['content'], contains('本机更新。'));
    },
  );

  test(
    'acknowledges an interrupted create by marker without a second POST',
    () async {
      await server.sync();
      final local = await store.createLocal(title: '便签', body: '保存一次。');
      await store.queueUpload(local.summary.id);
      server.loseCreateResponse = true;
      await expectLater(server.sync(), throwsA(isA<CloudImportException>()));
      expect(
        (await store.pendingCloud()).single.cloud?.pending,
        CloudPending.confirmCreate,
      );
      expect((await server.sync()).pending, 0);
      expect(server.writes, 1);
      expect((await store.read(local.summary.id))?.cloud?.id, 'created');
    },
  );

  test('rejects a different account before touching the transport', () async {
    await server.sync();
    await expectLater(
      server.sync(account: 'other'),
      throwsA(isA<CloudImportException>()),
    );
    expect(server.reads, 1);
    expect(server.writes, 0);
  });
}

class _CloudFixture {
  _CloudFixture(this.store);

  final NoteStore store;
  final remote = <String, Map<String, Object?>>{};
  bool loseCreateResponse = false;
  int reads = 0, writes = 0;

  void change({String tag = '1', String content = '初始版本。'}) => remote['n1'] = {
    'id': 'n1',
    'tag': tag,
    'type': 'mdNote',
    'content': content,
    'extraInfo': '{"title":"活动事项"}',
  };

  Future<CloudSyncReport> sync({String account = 'mine'}) => CloudSync(store)
      .run(
        account: account,
        read: read,
        write: write,
        cancelled: () => false,
        onProgress: (_) {},
      );

  Future<String> read(Uri route) async {
    reads++;
    if (route.path.endsWith('/page')) {
      return _response({'lastPage': true, 'entries': remote.values.toList()});
    }
    return _response({'entry': remote[route.pathSegments[3]]});
  }

  Future<String> write(Uri route, Map<String, String> fields) async {
    writes++;
    final entry = jsonDecode(fields['entry']!) as Map<String, Object?>;
    final create = route.path == '/note/v2/note';
    final id = create ? 'created' : route.pathSegments.last;
    final previous = remote[id];
    if (!create) expect(entry['tag'], previous?['tag']);
    final tag =
        '${(int.tryParse(previous?['tag'] as String? ?? '0') ?? 0) + 1}';
    remote[id] = {...?previous, ...entry, 'id': id, 'tag': tag};
    if (create && loseCreateResponse) {
      throw const CloudImportException('fixture lost response');
    }
    return _response(create ? {'entry': remote[id]} : {'tag': tag});
  }
}

String _response(Map<String, Object?> data) =>
    jsonEncode({'code': 0, 'data': data});
