import 'dart:convert';
import 'dart:isolate';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import '../notes/note.dart';

typedef XiaomiRead = Future<String> Function(Uri path);

class CloudImportException implements Exception {
  const CloudImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

class CloudImportProgress {
  const CloudImportProgress({this.read = 0, this.total});

  final int read;
  final int? total;
}

class CloudSnapshot {
  const CloudSnapshot({
    required this.notes,
    required this.folders,
    required this.skipped,
  });

  final List<Note> notes;
  final List<NoteFolder> folders;
  final int skipped;
}

/// Translates the cloud website's read responses into local notes.
class XiaomiNotes {
  XiaomiNotes(this._read);

  final XiaomiRead _read;

  Future<CloudSnapshot> fetch({
    required bool Function() cancelled,
    required void Function(CloudImportProgress progress) onProgress,
  }) async {
    final entries = <String, Map<String, Object?>>{};
    final folders = <String, NoteFolder>{};
    final seenCursors = <String>{};
    String? cursor;

    void checkCancelled() {
      if (cancelled()) throw const CloudImportException('拉取已取消。');
    }

    onProgress(const CloudImportProgress());
    while (true) {
      checkCancelled();
      final page = _data(
        await _read(
          Uri(
            path: '/note/v2/full/page',
            queryParameters: {'limit': '100', 'syncTag': ?cursor},
          ),
        ),
      );
      for (final raw in _array(page['entries'])) {
        final entry = _object(raw);
        entries[_id(entry['id'])] = entry;
      }
      for (final raw in _array(page['folders'], optional: true)) {
        final folder = _object(raw);
        final id = _id(folder['id']);
        final name = _text(folder['subject']).trim();
        if (!_removed(folder) &&
            !_systemFolders.contains(id) &&
            name.isNotEmpty) {
          folders[id] = NoteFolder(id, name);
        }
      }
      final lastPage = page['lastPage'];
      if (lastPage == true) break;
      if (lastPage != false) throw _invalidResponse;
      cursor = _scalar(page['syncTag']);
      if (cursor == null || cursor.isEmpty || !seenCursors.add(cursor)) {
        throw const CloudImportException('小米云分页游标无效，请重新拉取。');
      }
    }

    final visible = entries.values.where((entry) => !_removed(entry)).toList();
    final readable = visible.where(_readable).toList();
    var skipped = visible.length - readable.length;
    final notes = <Note>[];
    const batchSize = 4;
    onProgress(CloudImportProgress(total: readable.length));
    for (var start = 0; start < readable.length; start += batchSize) {
      checkCancelled();
      final batch = readable.skip(start).take(batchSize).toList();
      final results = await Future.wait(
        batch.map((entry) async {
          final id = _id(entry['id']);
          final content = await _read(Uri(path: '/note/v2/note/$id/'));
          return (summary: entry, response: content);
        }),
      );
      checkCancelled();
      final converted = await _convertBatch(results);
      notes.addAll(converted.whereType<Note>());
      skipped += converted.where((note) => note == null).length;
      onProgress(
        CloudImportProgress(read: start + batch.length, total: readable.length),
      );
    }
    checkCancelled();
    return CloudSnapshot(
      notes: notes,
      folders: folders.values.toList(),
      skipped: skipped,
    );
  }
}

Future<List<Note?>> _convertBatch(
  List<({Map<String, Object?> summary, String response})> results,
) => Isolate.run(() => results.map(_convert).toList());

const _invalidResponse = CloudImportException('小米云返回了无法识别的数据，未更新本机缓存。');
const _systemFolders = {'-1', '0', '1', '2', '3', '4', '5', '6'};
const _noteTypes = {'note', 'mdNote', 'mindMap', 'handNote'};

Map<String, Object?> _data(String response) {
  try {
    final envelope = _object(jsonDecode(response));
    if (envelope['code'] != 0) {
      throw const CloudImportException('小米云暂时无法读取笔记，请在官方窗口确认登录状态。');
    }
    return _object(envelope['data']);
  } on FormatException {
    throw _invalidResponse;
  }
}

Map<String, Object?> _object(Object? value) {
  if (value is Map<String, Object?>) return value;
  throw _invalidResponse;
}

List<Object?> _array(Object? value, {bool optional = false}) {
  if (optional && value == null) return const [];
  if (value is List<Object?>) return value;
  throw _invalidResponse;
}

final _safeId = RegExp(r'^[a-zA-Z0-9_-]{1,160}$');

String _id(Object? value) {
  final id = _scalar(value);
  if (id == null || !_safeId.hasMatch(id)) throw _invalidResponse;
  return id;
}

String? _scalar(Object? value) => switch (value) {
  String() => value,
  int() => value.toString(),
  _ => null,
};

String _text(Object? value) =>
    value is String ? value.replaceAll('\u0000', '') : '';

int _timestamp(Object? value) {
  final millis = int.tryParse(_scalar(value) ?? '') ?? 0;
  return millis >= 0 && millis <= 8640000000000000 ? millis : 0;
}

bool _removed(Map<String, Object?> entry) => switch (entry['status']) {
  'deleted' || 'purged' => true,
  _ => _timestamp(entry['deleteTime']) > 0,
};

bool _readable(Map<String, Object?> entry) =>
    _noteTypes.contains(entry['type']) &&
    _scalar(entry['folderId']) != '2' &&
    entry['isPrivate'] != true &&
    switch (entry['encryptInfo']) {
      null || false || '' => true,
      Map(isEmpty: final empty) => empty,
      _ => false,
    };

Map<String, Object?> _optionalObject(Object? value) {
  if (value is String && value.isNotEmpty) {
    try {
      value = jsonDecode(value);
    } on FormatException {
      return const {};
    }
  }
  return value is Map<String, Object?> ? value : const {};
}

Note? _convert(({Map<String, Object?> summary, String response}) result) {
  final summary = result.summary;
  final detail = _object(_data(result.response)['entry']);
  final id = _id(summary['id']);
  if (_id(detail['id']) != id) throw _invalidResponse;
  final fields = {...summary, ...detail};
  if (!_readable(fields) || _removed(fields)) return null;

  final extra = _optionalObject(fields['extraInfo']);
  final settings = _optionalObject(fields['setting']);
  final type = fields['type'];
  final isSpecial = type == 'mindMap' || type == 'handNote';
  final sourceText = isSpecial
      ? _text(extra['mind_content_plain_text'] ?? fields['snippet'])
      : _text(fields['content'] ?? fields['snippet']);
  final converted = _plainText(sourceText);
  final body = converted.text;
  final firstLine = body.split('\n').first.trim();
  final title = [_text(extra['title']), _text(fields['subject']), firstLine]
      .map((value) => value.trim())
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  final folderId = _scalar(fields['folderId']);
  final createdAt = _timestamp(fields['createDate']);
  final modifiedAt = _timestamp(fields['modifyDate']);
  return Note(
    summary: NoteSummary(
      id: 'xiaomi:$id',
      source: NoteSource.xiaomi,
      title: String.fromCharCodes(title.runes.take(160)),
      preview: notePreview(body),
      folderId: _systemFolders.contains(folderId) ? null : folderId,
      createdAt: createdAt,
      modifiedAt: modifiedAt > 0 ? modifiedAt : createdAt,
      pinnedAt: _timestamp(settings['stickyTime']),
    ),
    body: body,
    hasOmittedContent:
        isSpecial ||
        converted.hasMedia ||
        _nonemptyList(extra['attachments']) ||
        _nonemptyList(settings['data']),
  );
}

bool _nonemptyList(Object? value) => value is List && value.isNotEmpty;

final _markup = RegExp(
  r'</?(?:div|p|br|span|img|sound|audio|video|pre|ul|ol|li|checklist|checkbox|input|strong|em|b|i|h[1-6]|script|style|iframe|object|table|a|text|blockquote)(?:[\s/>])',
  caseSensitive: false,
);

({String text, bool hasMedia}) _plainText(String input) {
  final normalized = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (!_markup.hasMatch(normalized)) {
    return (text: normalized.trim(), hasMedia: false);
  }

  final output = StringBuffer();
  var hasMedia = false;
  var endsOnNewline = true;
  const blockTags = {
    'div',
    'p',
    'section',
    'pre',
    'ul',
    'ol',
    'li',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'blockquote',
    'tr',
  };

  void write(String value) {
    if (value.isEmpty) return;
    output.write(value.replaceAll('\u00a0', ' '));
    endsOnNewline = value.endsWith('\n');
  }

  void visit(dom.Node node) {
    if (node is dom.Text) {
      write(node.data);
      return;
    }
    if (node is! dom.Element) return;
    final tag = node.localName;
    if (const {
      'script',
      'style',
      'iframe',
      'object',
      'embed',
      'svg',
      'template',
    }.contains(tag)) {
      return;
    }
    if (tag == 'br') {
      write('\n');
      return;
    }
    if (const {
      'img',
      'sound',
      'audio',
      'video',
      'attachment',
      'file',
    }.contains(tag)) {
      hasMedia = true;
      write(switch (tag) {
        'img' => '[图片]',
        'sound' || 'audio' => '[音频]',
        'video' => '[视频]',
        _ => '[附件]',
      });
      return;
    }
    final block = blockTags.contains(tag);
    if (block && !endsOnNewline) write('\n');
    if (tag == 'checkbox' ||
        (tag == 'input' && node.attributes['type'] == 'checkbox')) {
      final checked = node.attributes['checked'];
      write(
        checked != null && checked != 'false' && checked != '0'
            ? '- [x] '
            : '- [ ] ',
      );
    } else if (tag == 'li') {
      write('- ');
    }
    for (final child in node.nodes) {
      visit(child);
    }
    if (block && !endsOnNewline) write('\n');
  }

  for (final child in html.parseFragment(normalized).nodes) {
    visit(child);
  }
  return (text: output.toString().trim(), hasMedia: hasMedia);
}
