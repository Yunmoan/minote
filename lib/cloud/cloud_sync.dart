import 'dart:convert';

import 'package:flutter_quill/flutter_quill.dart';

import '../notes/note.dart';
import '../notes/note_store.dart';
import '../notes/note_text.dart';
import 'xiaomi_notes.dart';
import 'xiaomi_todos.dart';
import 'xiaomi_web_session.dart';

class CloudSyncReport {
  const CloudSyncReport({
    required this.available,
    required this.downloaded,
    required this.uploaded,
    required this.conflicts,
    required this.pending,
    required this.skipped,
    this.encrypted = false,
    this.todos,
    this.todoError,
  });

  final int available, downloaded, uploaded, conflicts, pending, skipped;
  final bool encrypted;
  final TodoSyncReport? todos;
  final String? todoError;
}

class CloudSync {
  CloudSync(this.store);

  final NoteStore store;

  Future<CloudSyncReport> synchronize({
    required XiaomiWebSession session,
    required void Function(CloudImportProgress) onProgress,
  }) async {
    await session.beginRead();
    final account = await session.accountKey();
    return run(
      account: account,
      read: session.read,
      write: session.write,
      cancelled: () => session.isClosed,
      onProgress: onProgress,
      syncTodos: true,
    );
  }

  Future<CloudSyncReport> run({
    required String account,
    required XiaomiRead read,
    required XiaomiWrite write,
    required bool Function() cancelled,
    required void Function(CloudImportProgress) onProgress,
    bool syncTodos = false,
  }) async {
    final cache = await store.syncCache();
    if (cache.accountKey != null && cache.accountKey != account) {
      throw const CloudImportException('当前登录的是另一个小米账号。请在设置中断开现有笔记库再连接。');
    }
    final snapshot = await XiaomiNotes(read).fetch(
      cancelled: cancelled,
      onProgress: onProgress,
      cachedTags: cache.accountKey == account ? cache.tags : const {},
    );
    var conflicts = await store.mergeCloud(
      accountKey: account,
      cloudIds: snapshot.ids,
      changed: snapshot.notes,
      folders: snapshot.folders,
    );
    TodoSyncReport? todos;
    String? todoError;
    if (syncTodos && !cancelled()) {
      try {
        todos = await XiaomiTodos(store, read, write).sync(
          account: account,
          cancelled: cancelled,
          allowWrites: !snapshot.encrypted,
        );
      } on CloudImportException catch (error) {
        todoError = error.message;
      } catch (_) {
        todoError = '无法更新本机待办。';
      }
    }
    var uploaded = 0;
    final pending = await store.pendingCloud();
    if (!snapshot.encrypted) {
      for (final note in pending) {
        // Closing the session stops future writes; all pending edits remain in SQLite.
        if (cancelled()) break;
        try {
          if (await _push(note, read, write)) uploaded++;
        } on XiaomiVersionConflict {
          final latest = await XiaomiNotes(read)
              .fetch(cancelled: cancelled, onProgress: onProgress);
          conflicts += await store.mergeCloud(
            accountKey: account,
            cloudIds: latest.ids,
            changed: latest.notes,
            folders: latest.folders,
          );
          break;
        }
      }
    }
    return CloudSyncReport(
      available: snapshot.ids.length,
      downloaded: snapshot.notes.length,
      uploaded: uploaded,
      conflicts: conflicts,
      pending: (await store.pendingCloud()).length,
      skipped: snapshot.skipped,
      encrypted: snapshot.encrypted,
      todos: todos,
      todoError: todoError,
    );
  }

  Future<bool> _push(Note note, XiaomiRead read, XiaomiWrite write) async {
    final link = note.cloud!;
    final remoteId = link.id;
    switch (link.pending) {
      case CloudPending.clean || CloudPending.confirmCreate:
        return false;
      case CloudPending.trash:
        if (remoteId == null || link.tag == null) return false;
        _success(
          await write(Uri(path: '/note/v2/full/$remoteId/delete'), {
            'tag': link.tag!,
            'purge': 'false',
          }),
        );
        await store.confirmTrash(note.summary.id);
        return true;
      case CloudPending.edit:
        if (remoteId == null || link.tag == null || !link.writable) {
          return false;
        }
      case CloudPending.create:
        if (note.summary.title.trim().isEmpty && note.body.trim().isEmpty) {
          return false;
        }
        if (!await store.beginCreate(note.summary.id, link.revision)) {
          return false;
        }
    }
    final create = link.pending == CloudPending.create;
    final base = create
        ? <String, Object?>{}
        : await _readWriteBase(read, remoteId!, link);
    final extra = _extraInfo(
      base['extraInfo'] is String
          ? base['extraInfo'] as String
          : link.extraInfo,
    );
    extra['title'] = note.summary.title;
    if (create) extra['minote_client_id'] = link.uploadKey;
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = <String, Object?>{
      ...base,
      'type': link.format,
      'content': _cloudContent(note),
      'snippet': notePreview(note.body),
      'extraInfo': jsonEncode(extra),
      'modifyDate': now,
      if (create) ...{
        'folderId': '0',
        'colorId': 0,
        'createDate': now,
      } else ...{
        'id': remoteId,
        'tag': link.tag,
      },
    };
    final data = _success(
      await write(
        Uri(path: create ? '/note/v2/note' : '/note/v2/note/$remoteId'),
        {'entry': jsonEncode(entry)},
      ),
    );
    final recorded = data['entry'];
    if (data['conflict'] == true) throw const XiaomiVersionConflict();
    final id = create ? _id(recorded is Map ? recorded['id'] : null) : remoteId;
    final tag = _id(recorded is Map ? recorded['tag'] : data['tag']);
    if (id == null || tag == null) {
      throw const CloudImportException('小米云已受理，等待下一次拉取确认。');
    }
    await store.acknowledge(
      note.summary.id,
      CloudLink(
        id: id,
        tag: tag,
        format: link.format,
        extraInfo: jsonEncode(extra),
      ),
      link.revision,
    );
    return true;
  }
}

Future<Map<String, Object?>> _readWriteBase(
  XiaomiRead read,
  String id,
  CloudLink expected,
) async {
  final data = _success(await read(Uri(path: '/note/v2/note/$id/')));
  final entry = data['entry'];
  if (entry is! Map<String, Object?> ||
      _id(entry['id']) != id ||
      _id(entry['tag']) != expected.tag ||
      entry['type'] != expected.format ||
      const {'deleted', 'purged'}.contains(entry['status'])) {
    throw const XiaomiVersionConflict();
  }
  if (entry['encryptInfo'] case final Object encryption
      when encryption != false &&
          encryption != '' &&
          (encryption is! Map || encryption.isNotEmpty)) {
    throw const CloudImportException('小米云已将这条笔记加密，本机修改已保留。');
  }
  const preserved = {
    'id',
    'tag',
    'type',
    'status',
    'createDate',
    'colorId',
    'folderId',
    'alertDate',
    'extraInfo',
    'subNotes',
    'setting',
  };
  return {
    for (final key in preserved)
      if (entry.containsKey(key)) key: entry[key],
  };
}

Map<String, Object?> _success(String raw) {
  final response = jsonDecode(raw);
  if (response is Map<String, Object?> && response['code'] == 0) {
    final data = response['data'];
    if (data is Map<String, Object?>) {
      if (data['conflict'] == true) throw const XiaomiVersionConflict();
      return data;
    }
    return const {};
  }
  final code = response is Map ? response['code'] : null;
  throw CloudImportException(
    '小米云未接受这次提交${code is int ? '（$code）' : ''}，笔记仍保存在本机。',
  );
}

String? _id(Object? value) {
  final id = value is String || value is int ? value.toString() : null;
  return id != null && RegExp(r'^[0-9A-Za-z_-]{1,160}$').hasMatch(id)
      ? id
      : null;
}

Map<String, Object?> _extraInfo(String? value) {
  if (value == null) return {};
  final decoded = jsonDecode(value);
  return decoded is Map<String, Object?> ? decoded : {};
}

String _cloudContent(Note note) {
  final document = note.richText == null
      ? Document.fromJson([
          {'insert': '${note.body}\n'},
        ])
      : Document.fromJson(jsonDecode(note.richText!) as List<dynamic>);
  try {
    if (note.cloud?.format == 'note') {
      return _legacyXml(document.toDelta().toJson());
    }
    return writeMarkdown(document);
  } finally {
    document.close();
  }
}

String _legacyXml(List<Map<String, dynamic>> operations) {
  const escape = HtmlEscape(HtmlEscapeMode.element);
  final lines = <String>[];
  var line = StringBuffer();
  for (final op in operations) {
    final text = op['insert'];
    if (text is! String) throw const CloudImportException('这条笔记含有小米旧格式不支持的附件。');
    final style = op['attributes'] as Map<String, dynamic>? ?? const {};
    if (style.keys.any(
          (key) => !const {
            'bold',
            'italic',
            'underline',
            'strike',
            'list',
          }.contains(key),
        ) ||
        (style.containsKey('list') &&
            !const {'checked', 'unchecked'}.contains(style['list']))) {
      throw const CloudImportException('旧版云笔记支持文字、粗体、斜体、下划线和清单。当前修改仍保存在本机。');
    }
    final parts = text.split('\n');
    for (var i = 0; i < parts.length; i++) {
      if (parts[i].isNotEmpty) {
        var part = escape.convert(parts[i]);
        for (final (attribute, tag) in const [
          ('bold', 'b'),
          ('italic', 'i'),
          ('underline', 'u'),
          ('strike', 'delete'),
        ]) {
          if (style[attribute] == true) part = '<$tag>$part</$tag>';
        }
        line.write(part);
      }
      if (i + 1 == parts.length) continue;
      final list = style['list'];
      final checked = list == 'checked' ? ' checked="true"' : '';
      lines.add(
        list == 'checked' || list == 'unchecked'
            ? '<input type="checkbox" indent="1"$checked />$line'
            : '<text indent="1">$line</text>',
      );
      line = StringBuffer();
    }
  }
  return lines.join('\n');
}
