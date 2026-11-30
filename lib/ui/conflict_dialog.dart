import 'dart:convert';
import 'dart:math';

import 'package:diff_match_patch/diff_match_patch.dart' as dmp;
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:forui/forui.dart';
import 'package:markdown_quill/markdown_quill.dart';

import '../notes/note.dart';
import '../notes/note_store.dart';

class ConflictDialog extends StatelessWidget {
  const ConflictDialog({
    super.key,
    required this.local,
    required this.conflict,
  });

  final Note local;
  final NoteConflict conflict;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cloud = conflict.cloudBody;
    final localTitle = local.summary.title.replaceFirst(RegExp(r'（冲突副本）$'), '');
    final rows = compareNoteLines(
      cloud == null
          ? ''
          : '${conflict.cloudTitle ?? ''}\n${_diffText(cloud, conflict.cloudRich)}',
      '$localTitle\n${_diffText(local.body, local.richText)}',
    );
    final dark = theme.brightness == Brightness.dark;
    return FDialog(
      semanticsLabel: '同步冲突',
      constraints: const BoxConstraints(maxWidth: 900),
      builder: (context, _) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '同步冲突',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Tooltip(
                  message: '关闭',
                  child: FButton.icon(
                    variant: FButtonVariant.ghost,
                    size: FButtonSizeVariant.sm,
                    onPress: () => Navigator.pop(context),
                    child: const Icon(Icons.close_rounded),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text('第一行是标题，下方显示正文和格式的逐行差异。可以选定一个版本或保留两份。'),
            const SizedBox(height: 12),
            Flexible(
              child: Container(
                height: 432,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: colors.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    SizedBox(
                      height: 36,
                      child: ColoredBox(
                        color: colors.surfaceContainerHigh,
                        child: Row(
                          children: [
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 13,
                                ),
                                child: Text(
                                  cloud == null ? '云端 · 已移除' : '云端版本',
                                ),
                              ),
                            ),
                            const VerticalDivider(width: 1),
                            const Expanded(
                              child: Padding(
                                padding: EdgeInsets.symmetric(horizontal: 13),
                                child: Text('本机版本'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Divider(),
                    Expanded(
                      child: SelectionArea(
                        child: ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (context, index) {
                            final row = rows[index];
                            return IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: _cell(
                                      row.cloud,
                                      row.cloudLine,
                                      row.changed ? '-' : ' ',
                                      dark
                                          ? const Color(0xff3c2529)
                                          : const Color(0xffffe9e9),
                                      theme,
                                    ),
                                  ),
                                  const VerticalDivider(width: 1),
                                  Expanded(
                                    child: _cell(
                                      row.local,
                                      row.localLine,
                                      row.changed ? '+' : ' ',
                                      dark
                                          ? const Color(0xff21382c)
                                          : const Color(0xffe2f6e9),
                                      theme,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (rows.length >= _lineLimit)
              Text(
                '差异预览显示各版本前 $_lineLimit 行。',
                style: theme.textTheme.bodySmall,
              ),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FButton(
                    variant: FButtonVariant.outline,
                    mainAxisSize: MainAxisSize.min,
                    onPress: () =>
                        Navigator.pop(context, ConflictResolution.useCloud),
                    child: const Text('采用云端'),
                  ),
                  FButton(
                    variant: FButtonVariant.outline,
                    mainAxisSize: MainAxisSize.min,
                    onPress: conflict.cloudTag == null
                        ? null
                        : () => Navigator.pop(
                            context,
                            ConflictResolution.useLocal,
                          ),
                    child: const Text('采用本机'),
                  ),
                  FButton(
                    mainAxisSize: MainAxisSize.min,
                    onPress: () =>
                        Navigator.pop(context, ConflictResolution.keepBoth),
                    child: const Text('保留两份'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cell(
    String? content,
    int? number,
    String mark,
    Color tint,
    ThemeData theme,
  ) {
    final changed = content != null && mark != ' ';
    return ColoredBox(
      color: changed ? tint : theme.colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 33,
              child: Text(
                number == null ? ' ' : '$number',
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.right,
              ),
            ),
            SizedBox(
              width: 17,
              child: Text(
                content == null ? ' ' : mark,
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              child: Text(
                content ?? ' ',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface,
                  fontFamily: 'monospace',
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const _lineLimit = 6000;

String _diffText(String body, String? richText) {
  if (richText == null) return body;
  try {
    final document = Document.fromJson(jsonDecode(richText) as List<dynamic>);
    try {
      return DeltaToMarkdown().convert(document.toDelta()).trimRight();
    } finally {
      document.close();
    }
  } catch (_) {
    return body;
  }
}

typedef NoteDiffLine = ({
  String? cloud,
  String? local,
  int? cloudLine,
  int? localLine,
  bool changed,
});

List<NoteDiffLine> compareNoteLines(String cloud, String local) {
  final lines = <String>[];
  final keys = <String, int>{};
  String encode(String text) => String.fromCharCodes(
    text
        .split('\n')
        .take(_lineLimit)
        .map(
          (line) => keys.putIfAbsent(line, () {
            lines.add(line);
            return lines.length + 32;
          }),
        ),
  );
  final result = <NoteDiffLine>[];
  final removed = <String>[];
  final added = <String>[];
  var cloudLine = 0, localLine = 0;
  void flush() {
    for (var i = 0; i < max(removed.length, added.length); i++) {
      final hasCloud = i < removed.length, hasLocal = i < added.length;
      result.add((
        cloud: hasCloud ? removed[i] : null,
        local: hasLocal ? added[i] : null,
        cloudLine: hasCloud ? ++cloudLine : null,
        localLine: hasLocal ? ++localLine : null,
        changed: true,
      ));
    }
    removed.clear();
    added.clear();
  }

  final patch = dmp.DiffMatchPatch()..diffTimeout = .3;
  for (final diff in patch.diff(encode(cloud), encode(local), false)) {
    final chunk = diff.text.codeUnits.map((key) => lines[key - 33]);
    if (diff.operation == dmp.DIFF_DELETE) {
      removed.addAll(chunk);
    } else if (diff.operation == dmp.DIFF_INSERT) {
      added.addAll(chunk);
    } else {
      flush();
      for (final line in chunk) {
        result.add((
          cloud: line,
          local: line,
          cloudLine: ++cloudLine,
          localLine: ++localLine,
          changed: false,
        ));
      }
    }
  }
  flush();
  return result;
}
