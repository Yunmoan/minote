import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:markdown_quill/markdown_quill.dart' show EmbeddableTable;

import '../notes/note_text.dart';

const noteEmbedBuilders = <quill.EmbedBuilder>[_DividerEmbed(), _TableEmbed()];

TextStyle? noteTitleStyle(BuildContext context) => Theme.of(context)
    .textTheme
    .headlineSmall
    ?.copyWith(
      fontSize: 26,
      height: 1.3,
      fontWeight: FontWeight.w700,
      letterSpacing: -.25,
    );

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
      color: colors.onSurface,
      height: 1.5,
      letterSpacing: 0,
    );
    const side = quill.HorizontalSpacing(0, 0);
    const none = quill.VerticalSpacing(0, 0);
    final scale = (text.fontSize ?? 16) / 16;
    quill.DefaultTextBlockStyle heading(double size, double after) =>
        quill.DefaultTextBlockStyle(
          text.copyWith(
            fontSize: size * scale,
            fontWeight: FontWeight.w600,
            height: 1.35,
          ),
          side,
          quill.VerticalSpacing(14, after),
          none,
          null,
        );
    return Scrollbar(
      controller: scrollController,
      child: quill.QuillEditor(
        controller: controller,
        focusNode: focusNode,
        scrollController: scrollController,
        config: quill.QuillEditorConfig(
          expands: true,
          checkBoxReadOnly: !editable,
          placeholder: editable ? '写下要记的内容…' : '此笔记没有可显示的文字',
          unknownEmbedBuilder: const _AttachmentPlaceholder(),
          embedBuilders: noteEmbedBuilders,
          customStyleBuilder: (attribute) {
            if (attribute == quill.Attribute.checked) {
              return TextStyle(color: colors.onSurfaceVariant);
            }
            if (attribute == noteHighlight) {
              return const TextStyle(color: Color(0xff292318));
            }
            return const TextStyle();
          },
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
              const quill.VerticalSpacing(0, 6),
              null,
            ),
            h1: heading(22, 12),
            h2: heading(20, 8),
            h3: heading(18, 8),
            h4: heading(16, 6),
            h5: heading(16, 6),
            h6: heading(16, 6),
            lists: quill.DefaultListBlockStyle(
              text,
              side,
              const quill.VerticalSpacing(4, 8),
              const quill.VerticalSpacing(0, 2),
              null,
              _NoteCheckboxBuilder(editable),
            ),
            quote: quill.DefaultTextBlockStyle(
              text.copyWith(color: colors.onSurfaceVariant),
              const quill.HorizontalSpacing(12, 4),
              const quill.VerticalSpacing(6, 10),
              const quill.VerticalSpacing(0, 3),
              BoxDecoration(
                border: Border(
                  left: BorderSide(color: colors.outline, width: 2),
                ),
              ),
            ),
            code: quill.DefaultTextBlockStyle(
              text.copyWith(fontSize: 14 * scale, fontFamily: 'monospace'),
              side,
              const quill.VerticalSpacing(6, 10),
              none,
              BoxDecoration(
                color: colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            inlineCode: quill.InlineCodeStyle(
              style: text.copyWith(
                fontSize: 14 * scale,
                fontFamily: 'monospace',
              ),
              backgroundColor: colors.surfaceContainerHigh,
              radius: const Radius.circular(4),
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
      ),
    );
  }
}

class _NoteCheckboxBuilder extends quill.QuillCheckboxBuilder {
  _NoteCheckboxBuilder(this.editable);

  final bool editable;

  @override
  Widget build({
    required BuildContext context,
    required bool isChecked,
    required ValueChanged<bool> onChanged,
  }) => _NoteCheckbox(
    checked: isChecked,
    onToggle: editable ? () => onChanged(!isChecked) : null,
  );
}

class _NoteCheckbox extends StatelessWidget {
  const _NoteCheckbox({required this.checked, required this.onToggle});

  final bool checked;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      checked: checked,
      label: checked ? '已完成' : '未完成',
      child: Padding(
        padding: const EdgeInsetsDirectional.only(end: 9),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          widthFactor: 1,
          heightFactor: 1,
          child: SizedBox.square(
            dimension: 17,
            child: Material(
              color: checked ? colors.onSurfaceVariant : Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
                side: BorderSide(
                  color: checked ? colors.onSurfaceVariant : colors.outline,
                ),
              ),
              child: InkWell(
                onTap: onToggle,
                borderRadius: BorderRadius.circular(4),
                child: checked
                    ? Icon(Icons.check_rounded, size: 13, color: colors.surface)
                    : null,
              ),
            ),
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

  void _history(VoidCallback action) {
    action();
    focusNode.requestFocus();
  }

  void _clearFormatting() {
    final active = <String, quill.Attribute>{
      for (final style in controller.getAllSelectionStyles())
        ...style.attributes,
      ...controller.getSelectionStyle().attributes,
    };
    for (final attribute in active.values) {
      _format(quill.Attribute.clone(attribute, null), toggle: false);
    }
  }

  Future<void> _editLink(BuildContext context) async {
    final document = controller.document;
    final selection = controller.selection;
    final selectedText = selection.isCollapsed
        ? ''
        : document.getPlainText(
            selection.start,
            selection.end - selection.start,
          );
    final existing = controller.getSelectionStyle().attributes['link']?.value;
    var url = existing is String ? existing : '';
    var label = selectedText;
    final result = await showDialog<({String label, String? url})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          final valid = noteLink(url);
          return AlertDialog(
            title: const Text('链接'),
            scrollable: true,
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    initialValue: label,
                    decoration: const InputDecoration(labelText: '显示文字'),
                    onChanged: (value) => label = value,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    autofocus: true,
                    initialValue: url,
                    decoration: InputDecoration(
                      labelText: '网页地址',
                      hintText: 'https://',
                      errorText: url.isNotEmpty && valid == null
                          ? '请输入有效的 HTTP 或 HTTPS 地址'
                          : null,
                    ),
                    onChanged: (value) => setState(() => url = value),
                  ),
                ],
              ),
            ),
            actions: [
              if (existing is String && !selection.isCollapsed)
                TextButton(
                  onPressed: () =>
                      Navigator.pop(context, (label: selectedText, url: null)),
                  child: const Text('移除链接'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: valid == null
                    ? null
                    : () => Navigator.pop(context, (
                        label: label.trim().isEmpty ? valid.toString() : label,
                        url: valid.toString(),
                      )),
                child: const Text('应用'),
              ),
            ],
          );
        },
      ),
    );
    if (result == null ||
        !context.mounted ||
        !identical(document, controller.document) ||
        controller.readOnly) {
      return;
    }
    final length = selection.end - selection.start;
    if (result.label != selectedText) {
      controller.replaceText(
        selection.start,
        length,
        result.label,
        TextSelection.collapsed(offset: selection.start + result.label.length),
      );
    }
    controller.formatText(
      selection.start,
      result.label.length,
      quill.LinkAttribute(result.url),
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
          3 => '标题 3',
          _ => '正文',
        };
        Widget rule() => Container(
          width: 1,
          height: 19,
          margin: const EdgeInsets.symmetric(horizontal: 5),
          color: colors.outlineVariant,
        );
        Widget command(
          IconData icon,
          String label,
          VoidCallback? onPressed, {
          bool selected = false,
        }) => IconButton(
          isSelected: selected,
          onPressed: onPressed,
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
        Widget formatButton(IconData icon, String label, quill.Attribute attr) {
          final current = selection[attr.key];
          final check =
              attr == quill.Attribute.unchecked &&
              current == quill.Attribute.checked;
          return command(
            icon,
            label,
            enabled
                ? () => _format(check ? quill.Attribute.checked : attr)
                : null,
            selected: check || current == attr,
          );
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final narrow = constraints.maxWidth < (blockFormatting ? 505 : 336);
            PopupMenuItem<VoidCallback> formatItem(
              String title,
              quill.Attribute attr,
            ) => PopupMenuItem(value: () => _format(attr), child: Text(title));
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  command(
                    Icons.undo_rounded,
                    '撤销',
                    enabled && controller.hasUndo
                        ? () => _history(controller.undo)
                        : null,
                  ),
                  command(
                    Icons.redo_rounded,
                    '重做',
                    enabled && controller.hasRedo
                        ? () => _history(controller.redo)
                        : null,
                  ),
                  rule(),
                  if (blockFormatting)
                    PopupMenuButton<int>(
                      enabled: enabled,
                      tooltip: '段落样式',
                      onSelected: (value) => _format(switch (value) {
                        1 => quill.Attribute.h1,
                        2 => quill.Attribute.h2,
                        3 => quill.Attribute.h3,
                        _ => quill.Attribute.header,
                      }, toggle: false),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 0, child: Text('正文')),
                        PopupMenuItem(value: 1, child: Text('标题 1')),
                        PopupMenuItem(value: 2, child: Text('标题 2')),
                        PopupMenuItem(value: 3, child: Text('标题 3')),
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
                              child: Text(
                                label,
                                style: theme.textTheme.labelLarge,
                              ),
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
                  if (!narrow)
                    formatButton(
                      Icons.format_underlined_rounded,
                      '下划线',
                      quill.Attribute.underline,
                    ),
                  if (!narrow) rule(),
                  if (blockFormatting && !narrow)
                    formatButton(
                      Icons.format_list_bulleted_rounded,
                      '项目列表',
                      quill.Attribute.ul,
                    ),
                  if (blockFormatting && !narrow)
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
                  if (blockFormatting && !narrow)
                    formatButton(
                      Icons.format_quote_outlined,
                      '引用',
                      quill.Attribute.blockQuote,
                    ),
                  PopupMenuButton<VoidCallback>(
                    tooltip: '更多格式',
                    enabled: enabled,
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    icon: const Icon(Icons.more_horiz_rounded),
                    onSelected: (action) => action(),
                    itemBuilder: (_) => [
                      if (narrow) formatItem('下划线', quill.Attribute.underline),
                      formatItem('删除线', quill.Attribute.strikeThrough),
                      if (blockFormatting) ...[
                        formatItem('高亮', noteHighlight),
                        if (narrow) ...[
                          formatItem('项目列表', quill.Attribute.ul),
                          formatItem('编号列表', quill.Attribute.ol),
                          formatItem('引用', quill.Attribute.blockQuote),
                        ],
                        formatItem('行内代码', quill.Attribute.inlineCode),
                        formatItem('代码块', quill.Attribute.codeBlock),
                        PopupMenuItem(
                          value: () {
                            final selection = controller.selection;
                            controller.replaceText(
                              selection.start,
                              selection.end - selection.start,
                              noteDivider,
                              TextSelection.collapsed(
                                offset: selection.start + 1,
                              ),
                            );
                            focusNode.requestFocus();
                          },
                          child: const Text('插入分割线'),
                        ),
                        PopupMenuItem(
                          value: () => _editLink(context),
                          child: const Text('插入或编辑链接…'),
                        ),
                      ],
                      const PopupMenuDivider(),
                      PopupMenuItem(
                        value: _clearFormatting,
                        child: const Text('清除选区格式'),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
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

class _DividerEmbed extends quill.EmbedBuilder {
  const _DividerEmbed();

  @override
  String get key => noteDivider.type;

  @override
  String toPlainText(quill.Embed node) => '—';

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) =>
      const Divider(height: 22, thickness: 1);
}

class _TableEmbed extends quill.EmbedBuilder {
  const _TableEmbed();

  @override
  String get key => EmbeddableTable.tableType;

  @override
  String toPlainText(quill.Embed node) => node.value.data as String;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final rows = noteTable(embedContext.node.value.data as String);
    if (rows.isEmpty || rows.first.isEmpty) {
      return Text(toPlainText(embedContext.node));
    }
    final theme = Theme.of(context);
    final columns = rows.first.length.clamp(1, 16);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(color: theme.colorScheme.outlineVariant),
          children: [
            for (final (index, row) in rows.take(60).indexed)
              TableRow(
                decoration: index == 0
                    ? BoxDecoration(
                        color: theme.colorScheme.surfaceContainerLow,
                      )
                    : null,
                children: [
                  for (var column = 0; column < columns; column++)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: 64,
                          maxWidth: 340,
                        ),
                        child: Text(
                          column < row.length ? row[column] : '',
                          style: index == 0
                              ? theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                )
                              : theme.textTheme.bodyMedium,
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
