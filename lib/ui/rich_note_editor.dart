import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;

class RichNoteEditor extends StatelessWidget {
  const RichNoteEditor({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.scrollController,
    required this.editable,
  });

  final quill.QuillController controller;
  final FocusNode focusNode;
  final ScrollController scrollController;
  final bool editable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = theme.textTheme.bodyLarge!.copyWith(
      fontSize: theme.textTheme.bodyLarge!.fontSize,
      height: 1.58,
      letterSpacing: 0,
    );
    const side = quill.HorizontalSpacing(0, 0);
    const none = quill.VerticalSpacing(0, 0);
    return quill.QuillEditor(
      controller: controller,
      focusNode: focusNode,
      scrollController: scrollController,
      config: quill.QuillEditorConfig(
        expands: true,
        checkBoxReadOnly: !editable,
        placeholder: editable ? '写下要记的内容…' : '此笔记没有可显示的文字',
        unknownEmbedBuilder: const _AttachmentPlaceholder(),
        padding: const EdgeInsets.only(bottom: 24),
        textSelectionThemeData: TextSelectionThemeData(
          cursorColor: colors.primary,
          selectionColor: colors.primary.withValues(alpha: .26),
        ),
        customStyles: quill.DefaultStyles(
          paragraph: quill.DefaultTextBlockStyle(
            text,
            side,
            none,
            const quill.VerticalSpacing(0, 5),
            null,
          ),
          h1: quill.DefaultTextBlockStyle(
            text.copyWith(
              fontSize: 26,
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
            side,
            const quill.VerticalSpacing(14, 6),
            none,
            null,
          ),
          h2: quill.DefaultTextBlockStyle(
            text.copyWith(
              fontSize: 21,
              fontWeight: FontWeight.w700,
              height: 1.35,
            ),
            side,
            const quill.VerticalSpacing(12, 4),
            none,
            null,
          ),
          placeHolder: quill.DefaultTextBlockStyle(
            text.copyWith(color: colors.onSurfaceVariant),
            side,
            none,
            none,
            null,
          ),
        ),
      ),
    );
  }
}

class RichNoteToolbar extends StatelessWidget {
  const RichNoteToolbar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.enabled,
    this.blockFormatting = true,
  });

  final quill.QuillController controller;
  final FocusNode focusNode;
  final bool enabled;
  final bool blockFormatting;

  void _format(quill.Attribute attribute, {bool toggle = true}) {
    final selected = controller.getSelectionStyle().attributes[attribute.key];
    controller.formatSelection(
      toggle && selected == attribute
          ? quill.Attribute.clone(attribute, null)
          : attribute,
    );
    focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, child) {
        final selection = controller.getSelectionStyle().attributes;
        final header = selection[quill.Attribute.header.key]?.value;
        final label = switch (header) {
          1 => '标题 1',
          2 => '标题 2',
          _ => '正文',
        };
        Widget rule() => Container(
          width: 1,
          height: 19,
          margin: const EdgeInsets.symmetric(horizontal: 5),
          color: colors.outlineVariant,
        );
        Widget formatButton(
          IconData icon,
          String label,
          quill.Attribute attribute,
        ) => IconButton(
          isSelected:
              selection[attribute.key] == attribute ||
              (attribute == quill.Attribute.unchecked &&
                  selection[attribute.key] == quill.Attribute.checked),
          onPressed: enabled
              ? () {
                  final value = selection[attribute.key];
                  if (attribute == quill.Attribute.unchecked &&
                      value == quill.Attribute.checked) {
                    _format(quill.Attribute.checked);
                  } else {
                    _format(attribute);
                  }
                }
              : null,
          tooltip: label,
          icon: Icon(icon, size: 19),
          style:
              IconButton.styleFrom(
                fixedSize: const Size(33, 33),
                minimumSize: const Size(33, 33),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(7),
                ),
              ).copyWith(
                backgroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? colors.secondaryContainer
                      : null,
                ),
                foregroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? colors.onSecondaryContainer
                      : null,
                ),
              ),
        );
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              if (blockFormatting)
                PopupMenuButton<int>(
                  enabled: enabled,
                  tooltip: '段落样式',
                  onSelected: (value) => _format(switch (value) {
                    1 => quill.Attribute.h1,
                    2 => quill.Attribute.h2,
                    _ => quill.Attribute.header,
                  }, toggle: false),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 0, child: Text('正文')),
                    PopupMenuItem(value: 1, child: Text('标题 1')),
                    PopupMenuItem(value: 2, child: Text('标题 2')),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 7,
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 50,
                          child: Text(label, style: theme.textTheme.labelLarge),
                        ),
                        Icon(
                          Icons.expand_more_rounded,
                          size: 16,
                          color: colors.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              if (blockFormatting) rule(),
              formatButton(
                Icons.format_bold_rounded,
                '加粗',
                quill.Attribute.bold,
              ),
              formatButton(
                Icons.format_italic_rounded,
                '斜体',
                quill.Attribute.italic,
              ),
              formatButton(
                Icons.format_underlined_rounded,
                '下划线',
                quill.Attribute.underline,
              ),
              rule(),
              if (blockFormatting)
                formatButton(
                  Icons.format_list_bulleted_rounded,
                  '项目列表',
                  quill.Attribute.ul,
                ),
              if (blockFormatting)
                formatButton(
                  Icons.format_list_numbered_rounded,
                  '编号列表',
                  quill.Attribute.ol,
                ),
              formatButton(
                Icons.checklist_rounded,
                '勾选清单',
                quill.Attribute.unchecked,
              ),
              if (blockFormatting)
                formatButton(
                  Icons.format_quote_outlined,
                  '引用',
                  quill.Attribute.blockQuote,
                ),
            ],
          ),
        );
      },
    );
  }
}

class _AttachmentPlaceholder extends quill.EmbedBuilder {
  const _AttachmentPlaceholder();

  @override
  String get key => 'attachment';

  @override
  String toPlainText(quill.Embed node) => '[附件]';

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) =>
      Text('[附件]', style: Theme.of(context).textTheme.bodySmall);
}
