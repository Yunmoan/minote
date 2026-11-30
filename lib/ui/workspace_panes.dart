import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:forui/forui.dart';
import 'package:window_manager/window_manager.dart';

import '../app_identity.dart';
import '../notes/note.dart';
import 'desktop_caption.dart';
import 'rich_note_editor.dart';

class NotebookToolbar extends StatelessWidget {
  const NotebookToolbar({
    super.key,
    required this.labels,
    required this.search,
    required this.searchFocus,
    required this.searchShortcut,
    required this.changing,
    required this.hasCloudCache,
    required this.onSearch,
    required this.onNew,
    required this.onCloud,
    required this.onImportText,
    required this.onClearCache,
    required this.onSettings,
    required this.syncing,
    required this.connected,
    this.customTitleBar = false,
    this.todoMode = false,
    required this.onSwitchSurface,
  });

  final bool labels, changing, hasCloudCache, syncing, connected;
  final bool customTitleBar;
  final bool todoMode;
  final TextEditingController search;
  final FocusNode searchFocus;
  final String searchShortcut;
  final ValueChanged<String> onSearch;
  final VoidCallback onNew, onCloud, onImportText, onClearCache, onSettings;
  final VoidCallback onSwitchSurface;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cloud = syncing
        ? '同步中…'
        : connected
        ? '同步小米云'
        : '连接小米云';
    final macControls = customTitleBar && Platform.isMacOS;
    final create = todoMode ? '新建待办' : '新建笔记';
    final searchHint = todoMode
        ? '搜索待办'
        : labels
        ? '搜索标题和正文'
        : '搜索笔记';
    Widget dragArea(Widget child) {
      if (!customTitleBar) return child;
      final area = DragToMoveArea(child: child);
      return Platform.isWindows
          ? GestureDetector(
              behavior: HitTestBehavior.translucent,
              onSecondaryTapUp: (_) => windowManager.popUpWindowMenu(),
              child: area,
            )
          : area;
    }

    return SizedBox(
      height: customTitleBar ? 55 : 61,
      child: Padding(
        padding: EdgeInsets.only(
          left: macControls ? 78 : (labels ? 18 : 10),
          right: customTitleBar && !macControls ? 5 : (labels ? 18 : 10),
        ),
        child: Row(
          children: [
            dragArea(
              SizedBox(
                height: double.infinity,
                child: Row(
                  children: [
                    Container(
                      width: 29,
                      height: 29,
                      decoration: BoxDecoration(
                        color: colors.primary,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.sticky_note_2_outlined,
                        color: colors.onPrimary,
                        size: 19,
                      ),
                    ),
                    if (labels) ...[
                      const SizedBox(width: 9),
                      Text(
                        appDisplayName,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                    SizedBox(width: labels ? 18 : 5),
                  ],
                ),
              ),
            ),
            if (labels) ...[
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                prefix: const Icon(Icons.add, size: 17),
                onPress: changing ? null : onNew,
                child: Text(create),
              ),
            ] else ...[
              Tooltip(
                message: create,
                child: FButton.icon(
                  size: FButtonSizeVariant.sm,
                  variant: FButtonVariant.ghost,
                  onPress: changing ? null : onNew,
                  child: const Icon(Icons.add),
                ),
              ),
            ],
            const SizedBox(width: 10),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (customTitleBar) dragArea(const SizedBox.expand()),
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 395),
                      child: Tooltip(
                        message: '$searchHint · $searchShortcut',
                        child: FTextField(
                          size: FTextFieldSizeVariant.sm,
                          control: FTextFieldControl.managed(
                            controller: search,
                            onChange: (value) => onSearch(value.text),
                          ),
                          focusNode: searchFocus,
                          hint: searchHint,
                          prefixBuilder: (_, _, _) =>
                              const Icon(Icons.search_rounded, size: 17),
                          suffixBuilder: (_, _, _) => ValueListenableBuilder(
                            valueListenable: search,
                            builder: (context, value, _) => value.text.isEmpty
                                ? const SizedBox.shrink()
                                : IconButton(
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 24,
                                      height: 24,
                                    ),
                                    iconSize: 15,
                                    tooltip: '清除搜索',
                                    onPressed: () {
                                      search.clear();
                                      onSearch('');
                                    },
                                    icon: const Icon(Icons.close_rounded),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (labels)
              FButton(
                size: FButtonSizeVariant.sm,
                mainAxisSize: MainAxisSize.min,
                variant: FButtonVariant.outline,
                prefix: const Icon(Icons.sync_rounded, size: 17),
                onPress: changing || syncing ? null : onCloud,
                child: Text(cloud),
              )
            else
              Tooltip(
                message: cloud,
                child: FButton.icon(
                  size: FButtonSizeVariant.sm,
                  variant: FButtonVariant.ghost,
                  onPress: changing || syncing ? null : onCloud,
                  child: const Icon(Icons.sync_rounded),
                ),
              ),
            const SizedBox(width: 5),
            Tooltip(
              message: '设置',
              child: FButton.icon(
                size: FButtonSizeVariant.sm,
                variant: FButtonVariant.ghost,
                onPress: changing ? null : onSettings,
                child: const Icon(Icons.settings_outlined, size: 19),
              ),
            ),
            PopupMenuButton<_WorkspaceAction>(
              enabled: !changing,
              tooltip: '更多操作',
              onSelected: (action) => switch (action) {
                _WorkspaceAction.importText => onImportText(),
                _WorkspaceAction.clearCache => onClearCache(),
                _WorkspaceAction.switchSurface => onSwitchSurface(),
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _WorkspaceAction.switchSurface,
                  child: Text(todoMode ? '返回笔记库' : '打开待办'),
                ),
                const PopupMenuItem(
                  value: _WorkspaceAction.importText,
                  child: Text('导入并预览文件…'),
                ),
                PopupMenuItem(
                  value: _WorkspaceAction.clearCache,
                  enabled: hasCloudCache,
                  child: const Text('断开小米云并清除缓存…'),
                ),
              ],
            ),
            if (customTitleBar && !macControls) ...[
              dragArea(const SizedBox(width: 22, height: double.infinity)),
              const DesktopCaption(),
            ],
          ],
        ),
      ),
    );
  }
}

enum _WorkspaceAction { importText, clearCache, switchSurface }

const _collections = <(NoteCollection, String, IconData)>[
  (NoteCollection.all, '全部笔记', Icons.notes_outlined),
  (NoteCollection.pinned, '置顶笔记', Icons.push_pin_outlined),
  (NoteCollection.local, '本机笔记', Icons.computer_outlined),
  (NoteCollection.trash, '最近删除', Icons.delete_outline),
  (NoteCollection.conflicts, '同步冲突', Icons.compare_arrows_rounded),
  (NoteCollection.xiaomi, '云端笔记', Icons.cloud_outlined),
];

String _collectionName(NoteFilter filter, List<NoteFolder> folders) {
  for (final folder in folders) {
    if (folder.id == filter.folderId) return folder.name;
  }
  return _collections.firstWhere((entry) => entry.$1 == filter.collection).$2;
}

class NotebookSidebar extends StatelessWidget {
  const NotebookSidebar({
    super.key,
    required this.filter,
    required this.cloud,
    this.syncStatus,
    required this.onSelect,
    required this.onTodo,
    this.todoCompleted,
  });

  final NoteFilter filter;
  final CloudLibrary cloud;
  final String? syncStatus;
  final ValueChanged<NoteFilter> onSelect;
  final ValueChanged<bool> onTodo;
  final bool? todoCompleted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ColoredBox(
      color: colors.surfaceContainer,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(9, 23, 9, 12),
              children: [
                const _SidebarHeading('笔记库'),
                for (final (collection, label, icon) in _collections.take(5))
                  _NavRow(
                    label: label,
                    icon: icon,
                    selected:
                        todoCompleted == null &&
                        filter == NoteFilter(collection),
                    onTap: () => onSelect(NoteFilter(collection)),
                  ),
                const SizedBox(height: 26),
                const _SidebarHeading('小米云'),
                _NavRow(
                  label: '云端笔记',
                  icon: Icons.cloud_outlined,
                  selected:
                      todoCompleted == null &&
                      filter == const NoteFilter(NoteCollection.xiaomi),
                  onTap: () =>
                      onSelect(const NoteFilter(NoteCollection.xiaomi)),
                ),
                for (final folder in cloud.folders)
                  _NavRow(
                    label: folder.name,
                    icon: Icons.folder_outlined,
                    indent: 11,
                    selected:
                        todoCompleted == null && filter.folderId == folder.id,
                    onTap: () => onSelect(
                      NoteFilter(NoteCollection.xiaomi, folderId: folder.id),
                    ),
                  ),
                const SizedBox(height: 20),
                const _SidebarHeading('待办'),
                _NavRow(
                  label: '未完成',
                  icon: Icons.check_box_outline_blank_rounded,
                  selected: todoCompleted == false,
                  onTap: () => onTodo(false),
                ),
                _NavRow(
                  label: '已完成',
                  icon: Icons.check_box_outlined,
                  selected: todoCompleted == true,
                  onTap: () => onTodo(true),
                ),
              ],
            ),
          ),
          const Divider(),
          SizedBox(
            height: 43,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Icon(
                    cloud.importedAt == null
                        ? Icons.circle_outlined
                        : Icons.check_circle_outline,
                    size: 15,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      syncStatus ??
                          (cloud.importedAt == null
                              ? '本机可离线使用'
                              : '上次同步 ${_shortDate(cloud.importedAt!)}'),
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarHeading extends StatelessWidget {
  const _SidebarHeading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(9, 0, 6, 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(fontWeight: FontWeight.w600),
    ),
  );
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.indent = 0,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final double indent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected
        ? theme.colorScheme.onSecondaryContainer
        : theme.colorScheme.onSurfaceVariant;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected
            ? theme.colorScheme.secondaryContainer
            : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: onTap,
          child: SizedBox(
            height: 37,
            child: Padding(
              padding: EdgeInsets.fromLTRB(9 + indent, 0, 7, 0),
              child: Row(
                children: [
                  Icon(icon, size: 17, color: color),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: color,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class NotesListPane extends StatelessWidget {
  const NotesListPane({
    super.key,
    required this.filter,
    required this.folders,
    required this.notes,
    required this.activeId,
    required this.loading,
    required this.failed,
    required this.searching,
    required this.controller,
    required this.onSelect,
    required this.onRetry,
    this.mobileFilters,
  });

  final NoteFilter filter;
  final List<NoteFolder> folders;
  final List<NoteSummary> notes;
  final String? activeId;
  final bool loading, failed, searching;
  final ScrollController controller;
  final ValueChanged<String> onSelect;
  final VoidCallback onRetry;
  final ValueChanged<NoteFilter>? mobileFilters;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 73,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _collectionName(filter, folders),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.5,
                    ),
                  ),
                ),
                if (mobileFilters case final select?)
                  PopupMenuButton<NoteFilter>(
                    tooltip: '切换笔记列表',
                    onSelected: select,
                    itemBuilder: (_) => [
                      for (final (collection, title, _) in _collections)
                        PopupMenuItem(
                          value: NoteFilter(collection),
                          child: Text(title),
                        ),
                      for (final folder in folders)
                        PopupMenuItem(
                          value: NoteFilter(
                            NoteCollection.xiaomi,
                            folderId: folder.id,
                          ),
                          child: Text(folder.name),
                        ),
                    ],
                    icon: const Icon(Icons.filter_list),
                  ),
              ],
            ),
          ),
        ),
        const Divider(),
        if (failed)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('无法读取笔记列表。'),
                TextButton(onPressed: onRetry, child: const Text('重试')),
              ],
            ),
          )
        else if (notes.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 21, 18, 0),
            child: Text(
              loading
                  ? '正在读取…'
                  : searching
                  ? '没有匹配的笔记'
                  : '还没有笔记',
              style: theme.textTheme.bodySmall,
            ),
          )
        else
          Expanded(
            child: Scrollbar(
              controller: controller,
              child: ListView.builder(
                controller: controller,
                itemCount: notes.length,
                itemBuilder: (context, index) {
                  final note = notes[index];
                  return _NoteRow(
                    key: ValueKey(note.id),
                    note: note,
                    active: note.id == activeId,
                    onTap: () => onSelect(note.id),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _NoteRow extends StatelessWidget {
  const _NoteRow({
    super.key,
    required this.note,
    required this.active,
    required this.onTap,
  });

  final NoteSummary note;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      selected: active,
      child: Material(
        color: active ? colors.secondaryContainer : colors.surface,
        child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: active ? colors.primary : Colors.transparent,
                  width: 2,
                ),
                bottom: BorderSide(color: colors.outlineVariant),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(15, 13, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        note.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0,
                        ),
                      ),
                    ),
                    if (note.isPinned) ...[
                      const SizedBox(width: 6),
                      Icon(Icons.push_pin, size: 12, color: colors.primary),
                    ],
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Text(
                    note.preview.isEmpty ? '空白笔记' : note.preview,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                Row(
                  children: [
                    Icon(
                      note.isLocal
                          ? Icons.computer_outlined
                          : Icons.cloud_outlined,
                      size: 12,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      note.isLocal ? '本机' : '小米云',
                      style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                    ),
                    const Spacer(),
                    if (note.modifiedAt > 0)
                      Text(
                        _shortDate(
                          DateTime.fromMillisecondsSinceEpoch(note.modifiedAt),
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class NoteEditorPane extends StatelessWidget {
  const NoteEditorPane({
    super.key,
    required this.note,
    required this.folders,
    required this.title,
    required this.titleFocus,
    required this.body,
    required this.bodyFocus,
    required this.bodyScroll,
    required this.changing,
    required this.dirty,
    required this.newDraft,
    required this.saveError,
    required this.onPin,
    required this.onTrash,
    required this.onCopy,
    required this.onExport,
    required this.onPreview,
    this.onPublish,
    this.onConflict,
    required this.onSave,
    this.onBack,
  });

  final Note? note;
  final List<NoteFolder> folders;
  final TextEditingController title;
  final FocusNode titleFocus;
  final quill.QuillController body;
  final FocusNode bodyFocus;
  final ScrollController bodyScroll;
  final bool changing, dirty, saveError, newDraft;
  final VoidCallback onPin, onTrash, onCopy, onExport, onSave, onPreview;
  final VoidCallback? onPublish, onConflict;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final note = this.note;
    if (note == null) return const _BlankEditor();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final summary = note.summary;
    final editable = note.editable;
    final path = summary.isLocal
        ? (summary.isDeleted ? '最近删除' : '本机笔记')
        : _collectionName(
            NoteFilter(NoteCollection.xiaomi, folderId: summary.folderId),
            folders,
          );
    final status = switch ((
      summary.isLocal,
      summary.isDeleted,
      saveError,
      dirty,
    )) {
      (false, _, true, _) => '保存失败 · 点击重试',
      (false, _, _, true) => '正在保存…',
      (false, _, _, _) => switch (note.cloud?.pending) {
        CloudPending.edit || CloudPending.create => '已保存 · 等待同步',
        CloudPending.confirmCreate => '等待云端确认',
        CloudPending.trash => '等待同步到最近删除',
        _ => editable ? '小米云 · 已同步' : '小米云 · 只读缓存',
      },
      (_, true, _, _) => '等待恢复',
      (_, _, true, _) => '保存失败 · 点击重试',
      (_, _, _, true) => '正在保存…',
      _ when newDraft => '输入后自动保存',
      _ => '已保存到本机',
    };
    return LayoutBuilder(
      builder: (context, constraints) {
        final margin = constraints.maxWidth < 460 ? 22.0 : 42.0;
        return Column(
          children: [
            SizedBox(
              height: 49,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    if (onBack != null)
                      IconButton(
                        onPressed: onBack,
                        tooltip: '返回列表',
                        icon: const Icon(Icons.arrow_back, size: 19),
                      ),
                    const SizedBox(width: 8),
                    Icon(
                      summary.isLocal
                          ? Icons.notes_outlined
                          : Icons.cloud_outlined,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    if (editable && summary.isLocal && !newDraft)
                      IconButton(
                        onPressed: changing ? null : onPin,
                        tooltip: summary.isPinned ? '取消置顶' : '置顶',
                        icon: Icon(
                          summary.isPinned
                              ? Icons.push_pin
                              : Icons.push_pin_outlined,
                          size: 18,
                        ),
                      ),
                    if (!summary.isLocal)
                      IconButton(
                        onPressed: changing ? null : onCopy,
                        tooltip: '复制到本机',
                        icon: const Icon(Icons.content_copy_outlined, size: 18),
                      ),
                    if (summary.isDeleted && summary.isLocal)
                      TextButton(
                        onPressed: changing ? null : onTrash,
                        child: const Text('恢复'),
                      ),
                    if (onConflict != null)
                      Tooltip(
                        message: '查看同步冲突',
                        child: FButton.icon(
                          size: FButtonSizeVariant.sm,
                          variant: FButtonVariant.ghost,
                          onPress: changing ? null : onConflict,
                          child: const Icon(
                            Icons.compare_arrows_rounded,
                            size: 18,
                          ),
                        ),
                      ),
                    if (onPublish != null)
                      Tooltip(
                        message: '同步到小米云',
                        child: FButton.icon(
                          size: FButtonSizeVariant.sm,
                          variant: FButtonVariant.ghost,
                          onPress: changing ? null : onPublish,
                          child: const Icon(
                            Icons.cloud_upload_outlined,
                            size: 18,
                          ),
                        ),
                      ),
                    Tooltip(
                      message: '格式预览',
                      child: FButton.icon(
                        size: FButtonSizeVariant.sm,
                        variant: FButtonVariant.ghost,
                        onPress: changing ? null : onPreview,
                        child: const Icon(Icons.visibility_outlined, size: 18),
                      ),
                    ),
                    IconButton(
                      onPressed: changing ? null : onExport,
                      tooltip: '导出 Markdown',
                      icon: const Icon(Icons.file_download_outlined, size: 20),
                    ),
                    if (editable)
                      IconButton(
                        onPressed: changing ? null : onTrash,
                        tooltip: '移到最近删除',
                        icon: const Icon(Icons.delete_outline, size: 20),
                      ),
                  ],
                ),
              ),
            ),
            const Divider(),
            if (editable) ...[
              SizedBox(
                height: 43,
                width: double.infinity,
                child: ColoredBox(
                  color: colors.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: RichNoteToolbar(
                        controller: body,
                        focusNode: bodyFocus,
                        enabled: !changing,
                        blockFormatting: note.cloud?.format != 'note',
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(),
            ],
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 880),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(margin, 26, margin, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: title,
                          focusNode: titleFocus,
                          readOnly: !editable || changing,
                          onSubmitted: (_) => bodyFocus.requestFocus(),
                          style: noteTitleStyle(context),
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            isCollapsed: true,
                            hintText: '无标题',
                          ),
                        ),
                        if (note.hasOmittedContent)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(
                              '此笔记含有未缓存的附件或专用格式，可在小米云网页查看原文。',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        const SizedBox(height: 19),
                        Expanded(
                          child: RichNoteEditor(
                            key: ValueKey(summary.id),
                            controller: body,
                            focusNode: bodyFocus,
                            scrollController: bodyScroll,
                            editable: editable && !changing,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const Divider(),
            SizedBox(
              height: 35,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Icon(
                      saveError ? Icons.error_outline : Icons.circle,
                      size: saveError ? 14 : 7,
                      color: saveError ? colors.error : colors.primary,
                    ),
                    const SizedBox(width: 7),
                    if (saveError)
                      TextButton(onPressed: onSave, child: Text(status))
                    else
                      Text(status, style: theme.textTheme.bodySmall),
                    const Spacer(),
                    if (summary.modifiedAt > 0 && constraints.maxWidth > 310)
                      Text(
                        _longDate(
                          DateTime.fromMillisecondsSinceEpoch(
                            summary.modifiedAt,
                          ),
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _BlankEditor extends StatelessWidget {
  const _BlankEditor();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                border: Border.all(color: colors.outlineVariant),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(
                Icons.sticky_note_2_outlined,
                size: 24,
                color: colors.primary,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '打开一条笔记',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              '从列表选择，或新建一条本机笔记。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

String _twoDigits(int value) => value.toString().padLeft(2, '0');
String _shortDate(DateTime date) =>
    '${_twoDigits(date.month)}-${_twoDigits(date.day)}';
String _longDate(DateTime date) =>
    '${date.year}-${_shortDate(date)} ${_twoDigits(date.hour)}:${_twoDigits(date.minute)}';
