import 'dart:convert';
import 'dart:math';

import '../notes/note_store.dart';
import '../notes/todo.dart';
import 'xiaomi_notes.dart';
import 'xiaomi_web_session.dart';

class TodoSyncReport {
  const TodoSyncReport({
    required this.uploaded,
    required this.conflicts,
    required this.pending,
  });

  final int uploaded, conflicts, pending;
}

class XiaomiTodos {
  const XiaomiTodos(this.store, this.read, this.write);

  final NoteStore store;
  final XiaomiRead read;
  final XiaomiWrite write;
  static const path = '/todo/v1/user/records';

  Future<TodoSyncReport> sync({
    required String account,
    required bool Function() cancelled,
    bool allowWrites = true,
  }) async {
    final records = await _fetch(cancelled);
    var conflicts = await store.mergeTodos(account, records);
    var uploaded = 0;
    if (allowWrites) {
      var nextId = DateTime.now().microsecondsSinceEpoch;
      var order = 0;
      for (final remote in records.values) {
        final id = int.tryParse(remote.id);
        if (id != null && id < 9007199254740991) nextId = max(nextId, id + 1);
        final entity = _object(
          _object(remote.record['contentJson'])?['entity'],
        );
        final sortId = _number(entity?['customSortId']);
        if (sortId < 9007199253000000) order = max(order, sortId);
      }
      for (final item in await store.pendingTodos()) {
        if (cancelled()) break;
        try {
          if (item.pending == TodoPending.create) {
            order += 1048576;
            if (await _create(item, nextId++, order)) uploaded++;
          } else if (item.pending == TodoPending.edit ||
              item.pending == TodoPending.delete) {
            await _update(item);
            uploaded++;
          }
        } on XiaomiVersionConflict {
          conflicts += await store.mergeTodos(account, await _fetch(cancelled));
          break;
        }
      }
    }
    return TodoSyncReport(
      uploaded: uploaded,
      conflicts: conflicts,
      pending: (await store.pendingTodos()).length,
    );
  }

  Future<Map<String, TodoRemote>> _fetch(bool Function() cancelled) async {
    final records = <String, TodoRemote>{};
    final seen = <String>{};
    String? cursor;
    while (true) {
      if (cancelled()) throw const CloudImportException('待办同步已取消。');
      final data = _data(
        await read(
          Uri(
            path: path,
            queryParameters: {'limit': '200', 'syncToken': ?cursor},
          ),
        ),
      );
      final entries = data['records'];
      final hasMore = data['hasMore'];
      if (entries is! List || hasMore is! bool) throw _invalidTodo;
      for (final entry in entries) {
        final map = _object(entry);
        if (map == null) throw _invalidTodo;
        if (map['type'] != 'entity') continue;
        final record = _remote(map);
        records[record.id] = record;
      }
      if (!hasMore) return records;
      final token = data['syncToken'];
      if (token == null) throw _invalidTodo;
      cursor = jsonEncode(token);
      if (!seen.add(cursor)) throw _invalidTodo;
    }
  }

  Future<bool> _create(TodoItem item, int clientId, int order) async {
    if (!await store.beginTodoCreate(item, clientId)) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = {
      'type': 'entity',
      'contentJson': {
        'id': clientId,
        'customSortId': order,
        'createTime': now,
        'remindTime': 0,
        'firstRemindTime': 0,
        'remindType': 0,
        'remindRepeatType': 0,
        'expireTime': 0,
        'hideType': 0,
        'folderId': 0,
        'colorLabel': 0,
        'source': 0,
        'localStatus': 0,
        'serverStatus': 0,
        'is_finish': false,
        'inputType': 0,
        'audioFileField': '',
        'audioFileName': '',
        'audioFileSize': 0,
        'assets': [],
        ..._fields(item.text, now),
      },
    };
    final result = _data(
      await write(Uri(path: path), {'record': jsonEncode(entry)}),
    );
    if (result['conflictType'] == 'uniqueKey') {
      await store.retryTodoCreate(item.id);
      return false;
    }
    final value = _object(result['record']);
    if (value == null) throw _invalidTodo;
    final remote = _remote(value);
    if (remote.text == null) throw _invalidTodo;
    await store.acceptTodo(item, remote);
    return true;
  }

  Future<void> _update(TodoItem item) async {
    final id = item.remoteId;
    final tag = item.eTag;
    if (id == null || tag == null) throw const XiaomiVersionConflict();
    final endpoint = '$path/$id';
    final current = _object(_data(await read(Uri(path: endpoint)))['record']);
    if (current == null) throw const XiaomiVersionConflict();
    final remote = _remote(current);
    if (remote.id != id ||
        remote.eTag != tag ||
        remote.text == null ||
        remote.readOnly) {
      throw const XiaomiVersionConflict();
    }
    if (item.pending == TodoPending.delete) {
      final result = _data(
        await write(Uri(path: '$endpoint/delete'), {'prevETag': tag}),
      );
      if (result['conflictType'] == 'eTag') throw const XiaomiVersionConflict();
      await store.acceptTodoDeletion(item.id);
      return;
    }
    final data = _object(current['contentJson'])!;
    final entity = _object(data['entity'])!;
    final entry = {
      'type': 'entity',
      'id': current['id'],
      'eTag': current['eTag'],
      'contentJson': {
        ...entity,
        'assets': data['assets'] ?? [],
        ..._fields(item.text, DateTime.now().millisecondsSinceEpoch),
      },
    };
    final result = _data(
      await write(Uri(path: '$endpoint/update'), {
        'previousETag': tag,
        'record': jsonEncode(entry),
      }),
    );
    if (result['conflictType'] == 'eTag') throw const XiaomiVersionConflict();
    final value = _object(result['record']);
    if (value == null) throw _invalidTodo;
    final updated = _remote(value);
    if (updated.id != id || updated.text == null) throw _invalidTodo;
    await store.acceptTodo(item, updated);
  }
}

Map<String, Object?> _fields(TodoText text, int timestamp) {
  final list = text.steps.isNotEmpty;
  return {
    'listType': list ? 1 : 0,
    'content': list
        ? jsonEncode({
            'title': text.title,
            'isExpand': true,
            'subTodoEntities': [
              for (final step in text.steps)
                {'content': step.text, 'isFinish': step.done},
            ],
          })
        : text.title,
    'plainText': [
      text.title,
      ...text.steps.map((step) => step.text),
    ].join('\n'),
    'isFinish': text.done ? 1 : 0,
    'markFinishTime': text.completedAt,
    'lastModifiedTime': timestamp,
  };
}

TodoRemote _remote(Map<String, Object?> record) {
  final id = _scalar(record['id']);
  final tag = _scalar(record['eTag']);
  if (id == null ||
      !_idPattern.hasMatch(id) ||
      tag == null ||
      record['type'] != 'entity') {
    throw _invalidTodo;
  }
  final content = _object(record['contentJson']);
  final entity = _object(content?['entity']);
  final status = record['status'];
  final encryption = entity?['encryptInfo'];
  if (status == 'deleted' ||
      status == 'purged' ||
      _number(entity?['hideType']) != 0 ||
      (encryption != null &&
          encryption != false &&
          encryption != '' &&
          (encryption is! Map || encryption.isNotEmpty))) {
    return TodoRemote(id: id, eTag: tag, record: const {});
  }
  if (entity == null || status != 'normal') throw _invalidTodo;
  var readOnly =
      _number(entity['inputType']) != 0 ||
      _number(entity['remindRepeatType']) != 0;
  final raw = entity['content'];
  var title = entity['plainText'] is String
      ? entity['plainText'] as String
      : raw is String
      ? raw
      : '';
  var steps = <TodoStep>[];
  if (_number(entity['listType']) == 1 && raw is String) {
    try {
      final list = _object(jsonDecode(raw));
      if (list?['title'] is! String || list?['subTodoEntities'] is! List) {
        throw const FormatException();
      }
      title = list!['title'] as String;
      steps = [
        for (final step in list['subTodoEntities'] as List)
          (
            text: step['content'] as String,
            done: step['isFinish'] == true || step['isFinish'] == 1,
          ),
      ];
    } catch (_) {
      readOnly = true;
    }
  }
  final modified = _date(entity['lastModifiedTime']);
  final completedAt = _number(entity['isFinish']) == 1
      ? max(
          1,
          _date(entity['markFinishTime']) == 0
              ? modified
              : _date(entity['markFinishTime']),
        )
      : 0;
  return TodoRemote(
    id: id,
    eTag: tag,
    record: record,
    text: TodoText(title: title, steps: steps, completedAt: completedAt),
    clientId: int.tryParse(_scalar(entity['id']) ?? ''),
    modifiedAt: modified,
    reminderAt: _date(entity['remindTime']),
    readOnly: readOnly,
  );
}

final _idPattern = RegExp(r'^[1-9][0-9]{0,19}$');
const _invalidTodo = CloudImportException('小米云返回了无法识别的待办数据。');

Map<String, Object?> _data(String response) {
  try {
    final result = _object(jsonDecode(response));
    if (_object(result?['data']) case final data? when result?['code'] == 0) {
      return data;
    }
  } on FormatException {
    throw _invalidTodo;
  }
  throw const CloudImportException('小米云暂时无法处理待办，请稍后重试。');
}

Map<String, Object?>? _object(Object? value) =>
    value is Map<String, Object?> ? value : null;

String? _scalar(Object? value) => switch (value) {
  String() => value,
  int() => value.toString(),
  _ => null,
};

int _number(Object? value) => int.tryParse(_scalar(value) ?? '') ?? 0;
int _date(Object? value) {
  final timestamp = _number(value);
  return timestamp >= 0 && timestamp <= 8640000000000000 ? timestamp : 0;
}
