import 'dart:convert';
import 'dart:isolate';

import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minote_workshop/cloud/xiaomi_notes.dart';
import 'package:minote_workshop/notes/note_text.dart';

String _envelope(Map<String, Object?> data) =>
    jsonEncode({'code': 0, 'data': data});

void main() {
  test(
    'Xiaomi Markdown keeps highlights, underlines, tables and checklists',
    () {
      const markdown = '''
## 清单

- [x] <u>已完成</u>
- [ ] ==稍后==

| 地点 | 时间 |
| --- | --- |
| 火车站 | 17:30 |
''';
      final parsed = readNoteMarkup(markdown, markdown: true);
      expect(parsed.hasMedia, isFalse);
      expect(parsed.richText, contains('"underline":true'));
      expect(parsed.richText, contains(noteHighlight.value));
      expect(parsed.richText, contains('x-embed-table'));
      final document = Document.fromJson(jsonDecode(parsed.richText!) as List);
      try {
        final exported = writeMarkdown(document);
        expect(exported, contains('- [x] <u>已完成</u>'));
        expect(exported, contains('- [ ] ==稍后=='));
        expect(noteTable(exported).last, ['火车站', '17:30']);
      } finally {
        document.close();
      }
    },
  );

  test(
    'conversion isolates receive only response data from the live transport',
    () async {
      final transport = ReceivePort();
      try {
        final source = XiaomiNotes((path) async {
          transport.sendPort.send(path.path);
          return path.path.endsWith('/page')
              ? _envelope({
                  'lastPage': true,
                  'entries': [
                    {'id': '1', 'type': 'note'},
                  ],
                })
              : _envelope({
                  'entry': {'id': '1', 'content': 'data'},
                });
        });
        final snapshot = await source.fetch(
          cancelled: () => false,
          onProgress: (_) {},
        );
        expect(snapshot.notes.single.body, 'data');
      } finally {
        transport.close();
      }
    },
  );

  test(
    'follows the cursor, preserves long ids and leaves private data unread',
    () async {
      const longId = 9007199254740993;
      final paths = <Uri>[];
      final progress = <CloudImportProgress>[];
      final notes = XiaomiNotes((path) async {
        paths.add(path);
        if (path.path == '/note/v2/full/page') {
          if (path.queryParameters['syncTag'] == null) {
            return _envelope({
              'lastPage': false,
              'syncTag': 'cursor/+next',
              'entries': [
                {'id': 'private', 'type': 'note', 'folderId': 2},
                {
                  'id': 'encrypted',
                  'type': 'note',
                  'encryptInfo': {'version': 1},
                },
                {'id': 'old', 'type': 'note', 'status': 'deleted'},
                {
                  'id': longId,
                  'type': 'note',
                  'folderId': 'f1',
                  'setting': {'stickyTime': 50},
                },
              ],
              'folders': [
                {'id': 'f1', 'subject': '工作'},
                {'id': 2, 'subject': '私密'},
              ],
            });
          }
          expect(path.queryParameters['syncTag'], 'cursor/+next');
          return _envelope({
            'lastPage': true,
            'entries': [
              {'id': '2', 'type': 'mdNote'},
            ],
          });
        }
        if (path.path == '/note/v2/note/$longId/') {
          return _envelope({
            'entry': {
              'id': longId,
              'extraInfo': jsonEncode({'title': '今日便签'}),
              'content': '<new-format/>\n<text indent="1">今天 &amp; 明天</text>\n<input type="checkbox" checked="true"/>采购\n<div>资料<img fileid="123"></div><script>ignored()</script>',
            },
          });
        }
        expect(path.path, '/note/v2/note/2/');
        return _envelope({
          'entry': {'id': '2', 'content': '# 清单\n\n- [x] 已完成\n- [ ] 还未完成'},
        });
      });

      final snapshot = await notes.fetch(
        cancelled: () => false,
        onProgress: progress.add,
      );
      expect(paths.length, 4);
      expect(snapshot.skipped, 2);
      expect(snapshot.folders.single.name, '工作');
      final first = snapshot.notes.first;
      expect(first.summary.id, 'xiaomi:$longId');
      expect(first.summary.title, '今日便签');
      expect(first.summary.isPinned, isTrue);
      expect(first.body, '今天 & 明天\n- [x] 采购\n资料[图片]');
      expect(first.hasOmittedContent, isTrue);
      expect(first.richText, contains('"list":"checked"'));
      expect(snapshot.notes.last.body, contains('已完成'));
      expect(snapshot.notes.last.richText, contains('"list":"checked"'));
      expect(snapshot.notes.last.richText, contains('"list":"unchecked"'));
      expect(progress.last.read, 2);
    },
  );

  test(
    'bad or cyclic paging fails rather than committing an incomplete list',
    () async {
      final notes = XiaomiNotes(
        (_) async =>
            _envelope({'lastPage': false, 'syncTag': 'loop', 'entries': []}),
      );
      await expectLater(
        notes.fetch(cancelled: () => false, onProgress: (_) {}),
        throwsA(isA<CloudImportException>()),
      );
    },
  );

  test(
    'cancellation before the detail phase performs no detail reads',
    () async {
      var cancelled = false;
      var requests = 0;
      final notes = XiaomiNotes((_) async {
        requests++;
        return _envelope({
          'lastPage': true,
          'entries': [
            {'id': '1', 'type': 'note'},
          ],
        });
      });
      await expectLater(
        notes.fetch(
          cancelled: () => cancelled,
          onProgress: (progress) => cancelled = progress.total != null,
        ),
        throwsA(isA<CloudImportException>()),
      );
      expect(requests, 1);
    },
  );
}
