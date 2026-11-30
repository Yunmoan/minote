import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:minote_workshop/cloud/xiaomi_todos.dart';
import 'package:minote_workshop/notes/note_store.dart';
import 'package:minote_workshop/notes/todo.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'offline task edits sync and stale changes keep both task versions',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'minote-todo-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = NoteStore(p.join(directory.path, 'tasks.sqlite3'));
      await store.initialize();
      await store.mergeCloud(
        accountKey: 'test',
        cloudIds: {},
        changed: [],
        folders: [],
      );
      final server = _Tasks();
      final service = XiaomiTodos(store, server.read, server.write);
      Future<TodoSyncReport> sync() =>
          service.sync(account: 'test', cancelled: () => false);

      final created = await store.createTodo(
        const TodoText(title: '打包', steps: [(text: '拿上钥匙', done: false)]),
        sync: true,
      );
      expect((await sync()).uploaded, 1);
      final linked = (await store.listTodos()).single;
      expect(linked.id, created.id);
      expect(linked.remoteId, isNotNull);
      expect(linked.pending, TodoPending.clean);
      expect(
        await store.saveTodo(linked, linked.text.toggleStep(0, 12345)),
        isNotNull,
      );
      expect((await sync()).uploaded, 1);
      expect((await store.listTodos()).single.text.done, isTrue);

      final finished = (await store.listTodos()).single;
      await store.saveTodo(finished, finished.text.complete(false, 0));
      server.changeRemotely();
      expect((await sync()).conflicts, 1);
      final conflict = (await store.listTodos()).single;
      expect(conflict.text.done, isFalse);
      expect(conflict.serverText?.title, '手机上的更新');
      expect(server.writes, 2);
      expect(
        await store.resolveTodo(conflict, ConflictResolution.keepBoth),
        isTrue,
      );
      final resolved = await store.listTodos();
      expect(
        resolved.where((item) => item.isCloud).single.text.title,
        '手机上的更新',
      );
      expect(resolved.where((item) => !item.isCloud).single.text.title, '打包');
    },
  );
}

class _Tasks {
  Map<String, Object?>? _record;
  int writes = 0;

  Future<String> read(Uri uri) async => _envelope(
    uri.path == XiaomiTodos.path
        ? {
            'records': [?_record],
            'hasMore': false,
          }
        : {'record': _record},
  );

  Future<String> write(Uri uri, Map<String, String> values) async {
    writes++;
    final entry = jsonDecode(values['record']!) as Map<String, Object?>;
    final fields = entry['contentJson'] as Map<String, Object?>;
    final id = (_record?['id'] ?? fields['id']).toString();
    if (uri.path.endsWith('/update')) {
      expect(values['previousETag'], _record?['eTag']);
      expect(fields['remindTime'], 0);
    }
    final entity = {...fields};
    final assets = entity.remove('assets');
    _record = {
      'id': id,
      'eTag': writes.toString(),
      'status': 'normal',
      'type': 'entity',
      'contentJson': {'assets': assets, 'entity': entity},
    };
    return _envelope({'record': _record});
  }

  void changeRemotely() {
    final payload = _record!['contentJson'] as Map<String, Object?>;
    final entity = payload['entity'] as Map<String, Object?>;
    entity['listType'] = 0;
    entity['content'] = '手机上的更新';
    entity['plainText'] = '手机上的更新';
    _record!['eTag'] = 'remote-update';
  }
}

String _envelope(Map<String, Object?> data) =>
    jsonEncode({'code': 0, 'data': data});
