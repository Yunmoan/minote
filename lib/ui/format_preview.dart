import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:forui/forui.dart';

import '../notes/note_text.dart';
import 'rich_note_editor.dart';

class FormatPreview extends StatefulWidget {
  const FormatPreview({
    super.key,
    required this.title,
    required this.original,
    required this.parsed,
    this.modifiedAt,
    this.importing = false,
  });

  final String title, original;
  final NoteText parsed;
  final DateTime? modifiedAt;
  final bool importing;

  @override
  State<FormatPreview> createState() => _FormatPreviewState();
}

class _FormatPreviewState extends State<FormatPreview> {
  final _focus = FocusNode();
  final _scroll = ScrollController();
  late final quill.QuillController _editor = quill.QuillController(
    selection: const TextSelection.collapsed(offset: 0),
    readOnly: true,
    document: quill.Document.fromJson(
      widget.parsed.richText == null
          ? [
              {'insert': '${widget.parsed.text}\n'},
            ]
          : jsonDecode(widget.parsed.richText!) as List<dynamic>,
    ),
  );
  bool _source = false;

  @override
  void dispose() {
    _editor.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return FDialog(
      semanticsLabel: '格式预览',
      constraints: const BoxConstraints(maxWidth: 800),
      builder: (context, _) => Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.importing ? '导入预览' : '格式预览',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                FButton(
                  size: FButtonSizeVariant.sm,
                  mainAxisSize: MainAxisSize.min,
                  variant: _source
                      ? FButtonVariant.ghost
                      : FButtonVariant.secondary,
                  onPress: () => setState(() => _source = false),
                  child: const Text('排版预览'),
                ),
                const SizedBox(width: 6),
                FButton(
                  size: FButtonSizeVariant.sm,
                  mainAxisSize: MainAxisSize.min,
                  variant: _source
                      ? FButtonVariant.secondary
                      : FButtonVariant.ghost,
                  onPress: () => setState(() => _source = true),
                  child: const Text('原文'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Flexible(
              child: Container(
                height: 454,
                width: double.infinity,
                padding: EdgeInsets.symmetric(
                  horizontal: MediaQuery.sizeOf(context).width < 700 ? 20 : 34,
                  vertical: 20,
                ),
                decoration: BoxDecoration(
                  color: _source ? colors.surfaceContainerLow : colors.surface,
                  border: Border.all(color: colors.outlineVariant),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: _source
                    ? SingleChildScrollView(
                        child: SelectableText(
                          widget.original,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13,
                          ),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: noteTitleStyle(context),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            [
                              if (widget.modifiedAt case final date?)
                                date.toLocal().toString().split('.').first,
                              '${widget.parsed.text.runes.where((rune) => rune > 32).length} 字',
                            ].join('  ·  '),
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 14),
                          Expanded(
                            child: RichNoteEditor(
                              controller: _editor,
                              focusNode: _focus,
                              scrollController: _scroll,
                              editable: false,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (widget.parsed.hasMedia)
                  const Expanded(
                    child: Text('部分附件以占位符显示。', overflow: TextOverflow.ellipsis),
                  ),
                FButton(
                  mainAxisSize: MainAxisSize.min,
                  variant: widget.importing
                      ? FButtonVariant.outline
                      : FButtonVariant.primary,
                  onPress: () => Navigator.pop(context, false),
                  child: Text(widget.importing ? '取消' : '关闭'),
                ),
                if (widget.importing) ...[
                  const SizedBox(width: 8),
                  FButton(
                    mainAxisSize: MainAxisSize.min,
                    onPress: () => Navigator.pop(context, true),
                    child: const Text('导入到本机'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
