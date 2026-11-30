import 'dart:convert';
import 'dart:isolate';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import '../notes/note.dart';
import '../notes/note_text.dart';

typedef XiaomiRead = Future<String> Function(Uri path);
typedef XiaomiWrite = Future<String> Function(
  Uri path,
  Map<String, String> fields,
);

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
    this.ids = const {},
    this.encrypted = false,
  });

  final List<Note> notes;
  final List<NoteFolder> folders;
  final int skipped;
  final Set<String> ids;
  final bool encrypted;
}

/// Translates the cloud website's read responses into local notes.
class XiaomiNotes {
  XiaomiNotes(this._read);

  final XiaomiRead _read;

  Future<CloudSnapshot> fetch({
    required bool Function() cancelled,
    required void Function(CloudImportProgress progress) onProgress,
    Map<String, String> cachedTags = const {},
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
    final ids = readable.map((entry) => _id(entry['id'])).toSet();
    final changed = readable.where((entry) {
      final tag = _scalar(entry['tag']);
      return tag == null || cachedTags[_id(entry['id'])] != tag;
    }).toList();
    final notes = <Note>[];
    const batchSize = 4;
    onProgress(CloudImportProgress(total: changed.length));
    for (var start = 0; start < changed.length; start += batchSize) {
      checkCancelled();
      final batch = changed.skip(start).take(batchSize).toList();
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
      for (var i = 0; i < converted.length; i++) {
        if (converted[i] == null) ids.remove(_id(batch[i]['id']));
      }
      onProgress(
        CloudImportProgress(read: start + batch.length, total: changed.length),
      );
    }
    checkCancelled();
    return CloudSnapshot(
      notes: notes,
      folders: folders.values.toList(),
      skipped: skipped,
      ids: ids,
      encrypted: visible.any(_encrypted),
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
  _ => entry['deleted'] == true || _timestamp(entry['deleteTime']) > 0,
};

bool _readable(Map<String, Object?> entry) =>
    _noteTypes.contains(entry['type']) &&
    _scalar(entry['folderId']) != '2' &&
    entry['isPrivate'] != true &&
    !_encrypted(entry);

bool _encrypted(Map<String, Object?> entry) => switch (entry['encryptInfo']) {
  null || false || '' => false,
  Map(isEmpty: final empty) => !empty,
  _ => true,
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
  final converted = readNoteMarkup(sourceText, markdown: type == 'mdNote');
  final body = converted.text;
  final firstLine = body.split('\n').first.trim();
  final title = [_text(extra['title']), _text(fields['subject']), firstLine]
      .map((value) => value.trim())
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  final folderId = _scalar(fields['folderId']);
  final createdAt = _timestamp(fields['createDate']);
  final modifiedAt = _timestamp(fields['modifyDate']);
  final tag = _scalar(fields['tag']);
  final omitted =
      isSpecial ||
      converted.hasMedia ||
      _nonemptyList(extra['attachments']) ||
      _nonemptyList(settings['data']);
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
    richText: converted.richText,
    hasOmittedContent: omitted,
    cloud: CloudLink(
      id: id,
      tag: tag,
      format:
          !omitted &&
              tag != null &&
              (type == 'mdNote' ||
                  (type == 'note' && _simpleLegacy(sourceText)))
          ? type as String
          : null,
      extraInfo: extra.isEmpty ? null : jsonEncode(extra),
      uploadKey: extra['minote_client_id'] is String
          ? extra['minote_client_id'] as String
          : null,
    ),
  );
}

bool _nonemptyList(Object? value) => value is List && value.isNotEmpty;

final _markup = RegExp(
  r'</?(?:new-format|div|p|br|span|img|sound|audio|video|file|attachment|pre|ul|ol|li|checklist|checkbox|input|strong|em|b|i|u|font|h[1-6]|script|style|iframe|object|table|a|text|blockquote)(?:[\s/>])',
  caseSensitive: false,
);

bool _simpleLegacy(String source) =>
    RegExp(r'</?([a-zA-Z][a-zA-Z0-9-]*)(?:[\s/>])')
        .allMatches(source)
        .every(
          (tag) => const {
            'new-format',
            'text',
            'input',
            'b',
            'i',
            'u',
            'del',
            'delete',
            'br',
          }.contains(tag.group(1)?.toLowerCase()),
        );

NoteText readNoteMarkup(String input, {bool markdown = false}) {
  final normalized = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final withoutUnderline = markdown
      ? normalized.replaceAll(RegExp(r'</?u>'), '')
      : normalized;
  if (!_markup.hasMatch(withoutUnderline)) {
    if (markdown || hasMarkdownTasks(normalized)) {
      return readMarkdown(normalized);
    }
    return (text: normalized.trim(), richText: null, hasMedia: false);
  }

  final output = _NoteTextBuilder();
  var hasMedia = false;

  void visit(dom.Node node, Map<String, Object?> inline, String? list) {
    if (node is dom.Text) {
      output.write(node.data.replaceAll('\u00a0', ' '), inline);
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
      output.lineBreak();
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
      output.write(
        switch (tag) {
          'img' => '[图片]',
          'sound' || 'audio' => '[音频]',
          'video' => '[视频]',
          _ => '[附件]',
        },
        {...inline, 'italic': true},
      );
      return;
    }

    final block = switch (tag) {
      'li' => <String, Object?>{'list': list ?? 'bullet'},
      'quote' || 'blockquote' => <String, Object?>{'blockquote': true},
      'pre' => <String, Object?>{'code-block': true},
      'h1' ||
      'h2' ||
      'h3' ||
      'h4' ||
      'h5' ||
      'h6' => <String, Object?>{'header': int.parse(tag![1])},
      'div' || 'p' || 'section' || 'text' || 'tr' => <String, Object?>{},
      _ => null,
    };
    if (block != null) output.startLine(block);
    if (tag == 'checkbox' ||
        (tag == 'input' && node.attributes['type'] == 'checkbox')) {
      final checked = node.attributes['checked'];
      final complete = checked != null && checked != 'false' && checked != '0';
      output.startLine({'list': complete ? 'checked' : 'unchecked'});
    }

    final style = switch (tag) {
      'strong' || 'b' => 'bold',
      'em' || 'i' => 'italic',
      'u' => 'underline',
      's' || 'del' || 'delete' => 'strike',
      _ => null,
    };
    final childInline = style == null ? inline : {...inline, style: true};
    final childList = switch (tag) {
      'ol' => 'ordered',
      'ul' => 'bullet',
      _ => list,
    };
    for (final child in node.nodes) {
      visit(child, childInline, childList);
    }
    if (block != null) output.finishBlock();
  }

  final markup = normalized.trim().replaceAll(
    RegExp(r'<new-format\s*/\s*>', caseSensitive: false),
    '',
  );
  for (final child in html.parseFragment(markup).nodes) {
    visit(child, const {}, null);
  }
  output.finishBlock();
  return (
    text: output.text.toString().trim(),
    richText: output.operations.isEmpty ? null : jsonEncode(output.operations),
    hasMedia: hasMedia,
  );
}

class _NoteTextBuilder {
  final operations = <Map<String, Object?>>[];
  final text = StringBuffer();
  Map<String, Object?> _lineStyle = const {};
  bool _lineHasText = false;
  bool _blockEnded = false;

  void startLine(Map<String, Object?> style) {
    if (_lineHasText) lineBreak();
    if (style.isNotEmpty) _lineStyle = style;
  }

  void write(String source, Map<String, Object?> style) {
    final value = _blockEnded
        ? source.replaceFirst(RegExp(r'^[ \t]*\n'), '')
        : source;
    _blockEnded = false;
    final parts = value.split('\n');
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      if (part.isNotEmpty) {
        if (!_lineHasText) {
          text.write(switch (_lineStyle['list']) {
            'checked' => '- [x] ',
            'unchecked' => '- [ ] ',
            'bullet' => '- ',
            'ordered' => '1. ',
            _ => '',
          });
        }
        operations.add({
          'insert': part,
          if (style.isNotEmpty) 'attributes': style,
        });
        text.write(part);
        _lineHasText = true;
      }
      if (i + 1 < parts.length) lineBreak();
    }
  }

  void lineBreak() {
    operations.add({
      'insert': '\n',
      if (_lineStyle.isNotEmpty) 'attributes': _lineStyle,
    });
    text.writeln();
    _lineStyle = const {};
    _lineHasText = false;
    _blockEnded = false;
  }

  void finishBlock() {
    if (_lineHasText || _lineStyle.isNotEmpty) {
      lineBreak();
      _blockEnded = true;
    }
  }
}
