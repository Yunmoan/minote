import 'dart:async';

import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../notes/note.dart';
import '../notes/note_store.dart';
import '../notes/todo.dart';
import 'conflict_dialog.dart';

class TodoPane extends StatefulWidget {
  const TodoPane({
    super.key,
    required this.store,
    required this.completed,
    required this.connected,
    required this.search,
    required this.revision,
    required this.onSection,
    required this.onSync,
    required this.onChanged,
    this.syncError,
    this.onBack,
  });

  final NoteStore store;
  final bool completed, connected;
  final String search;
  final int revision;
  final String? syncError;
  final ValueChanged<bool> onSection;
  final VoidCallback onSync, onChanged;
  final VoidCallback? onBack;

  @override
  State<TodoPane> createState() => TodoPaneState();
}

class TodoPaneState extends State<TodoPane> {
  late Future<List<TodoItem>> _items = widget.store.listTodos();
  final _busy = <String>{};

  @override
  void didUpdateWidget(covariant TodoPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        oldWidget.store != widget.store) {
      _items = widget.store.listTodos();
    }
  }

  void _reload() => setState(() => _items = widget.store.listTodos());

  Future<void> create() => _edit();

  Future<void> _edit([TodoItem? item]) async {
    final text = await showDialog<TodoText>(
      context: context,
      builder: (_) => _TodoEditor(initial: item?.text),
    );
    if (text == null || !mounted) return;
    if (item == null) {
      await _mutate(null, () async {
        await widget.store.createTodo(text, sync: widget.connected);
        if (mounted && widget.completed != text.done) {
          widget.onSection(text.done);
        }
        return true;
      }, cloud: widget.connected);
      return;
    }
    await _mutate(
      item.id,
      () async => await widget.store.saveTodo(item, text) != null,
      cloud: item.isCloud,
    );
  }

  Future<void> _mutate(
    String? id,
    Future<bool> Function() action, {
    required bool cloud,
  }) async {
    if (id != null && !_busy.add(id)) return;
    setState(() {});
    try {
      final ok = await action();
      if (!mounted) return;
      if (ok && cloud) widget.onChanged();
      if (!ok) _notice('待办有更新，请重新打开后再操作。');
    } catch (_) {
      if (mounted) _notice('无法保存待办，请重试。');
    } finally {
      if (id != null) _busy.remove(id);
      if (mounted) _reload();
    }
  }

  void _notice(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _remove(TodoItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除待办？'),
        content: Text(item.isCloud ? '删除将在下次同步时应用到小米云。' : item.text.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await _mutate(
        item.id,
        () => widget.store.removeTodo(item),
        cloud: item.isCloud,
      );
    }
  }

  Future<void> _resolve(TodoItem item) async {
    final choice = await showDialog<ConflictResolution>(
      context: context,
      builder: (context) => ConflictDialog(
        local: Note.local(title: item.text.title, body: item.text.markdown),
        conflict: NoteConflict(
          copyId: item.id,
          remoteId: item.remoteId!,
          cloudTitle: item.serverText?.title,
          cloudBody: item.serverText?.markdown,
          cloudTag: item.readOnly ? null : item.serverETag,
        ),
      ),
    );
    if (mounted && choice != null) {
      await _mutate(
        item.id,
        () => widget.store.resolveTodo(item, choice),
        cloud: choice == ConflictResolution.useLocal,
      );
    }
  }

  Future<void> _save(TodoItem item, TodoText text) => _mutate(
    item.id,
    () async => await widget.store.saveTodo(item, text) != null,
    cloud: item.isCloud,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = widget.search.trim().toLowerCase();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              if (widget.onBack != null)
                IconButton(
                  tooltip: '返回笔记',
                  onPressed: widget.onBack,
                  icon: const Icon(Icons.arrow_back_rounded, size: 19),
                ),
              Expanded(child: Text('待办', style: theme.textTheme.titleLarge)),
              SegmentedButton<bool>(
                selected: {widget.completed},
                showSelectedIcon: false,
                onSelectionChanged: (value) => widget.onSection(value.first),
                segments: const [
                  ButtonSegment(value: false, label: Text('未完成')),
                  ButtonSegment(value: true, label: Text('已完成')),
                ],
              ),
            ],
          ),
        ),
        const Divider(),
        if (widget.syncError case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 18, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    error,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
                TextButton(onPressed: widget.onSync, child: const Text('重试同步')),
              ],
            ),
          ),
        Expanded(
          child: FutureBuilder(
            future: _items,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: TextButton(
                    onPressed: _reload,
                    child: const Text('读取失败，点此重试'),
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final visible = snapshot.data!.where((item) {
                final text = item.text;
                return text.done == widget.completed &&
                    (query.isEmpty ||
                        text.title.toLowerCase().contains(query) ||
                        text.steps.any(
                          (step) => step.text.toLowerCase().contains(query),
                        ));
              }).toList();
              if (visible.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.checklist_rounded,
                        size: 30,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        query.isNotEmpty
                            ? '没有匹配的待办'
                            : widget.completed
                            ? '还没有完成的待办'
                            : '待办都处理完了',
                      ),
                      if (query.isEmpty && !widget.completed)
                        TextButton(
                          onPressed: create,
                          child: const Text('新建待办'),
                        ),
                    ],
                  ),
                );
              }
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 800),
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 15, 16, 24),
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final item = visible[index];
                      return _TodoRow(
                        key: ValueKey(item.id),
                        item: item,
                        busy: _busy.contains(item.id),
                        onComplete: (done) => _save(
                          item,
                          item.text.complete(
                            done,
                            DateTime.now().millisecondsSinceEpoch,
                          ),
                        ),
                        onStep: (step) => _save(
                          item,
                          item.text.toggleStep(
                            step,
                            DateTime.now().millisecondsSinceEpoch,
                          ),
                        ),
                        onEdit: () => _edit(item),
                        onRemove: () => _remove(item),
                        onResolve: () => _resolve(item),
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

enum _TodoAction { edit, remove }

class _TodoRow extends StatelessWidget {
  const _TodoRow({
    super.key,
    required this.item,
    required this.busy,
    required this.onComplete,
    required this.onStep,
    required this.onEdit,
    required this.onRemove,
    required this.onResolve,
  });

  final TodoItem item;
  final bool busy;
  final ValueChanged<bool> onComplete;
  final ValueChanged<int> onStep;
  final VoidCallback onEdit, onRemove, onResolve;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final conflict = item.pending == TodoPending.conflict;
    final editable = !busy && !item.readOnly && !conflict;
    final status = switch (item.pending) {
      TodoPending.clean =>
        item.readOnly
            ? '在小米云编辑'
            : item.isCloud
            ? '小米云'
            : '本机',
      TodoPending.confirmingCreate => '等待云端确认',
      TodoPending.conflict => '有同步冲突',
      _ => '等待同步',
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(5, 4, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Checkbox(
                  semanticLabel: item.text.title,
                  value: item.text.done,
                  onChanged: editable ? (value) => onComplete(value!) : null,
                ),
                Expanded(
                  child: Text(
                    item.text.title.isEmpty ? '无标题待办' : item.text.title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: item.text.done
                          ? colors.onSurfaceVariant
                          : colors.onSurface,
                    ),
                  ),
                ),
                if (conflict)
                  TextButton(
                    onPressed: busy ? null : onResolve,
                    child: const Text('查看差异'),
                  )
                else if (editable)
                  PopupMenuButton<_TodoAction>(
                    tooltip: '待办操作',
                    onSelected: (action) => switch (action) {
                      _TodoAction.edit => onEdit(),
                      _TodoAction.remove => onRemove(),
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: _TodoAction.edit,
                        child: Text('编辑…'),
                      ),
                      PopupMenuItem(
                        value: _TodoAction.remove,
                        enabled: item.pending != TodoPending.confirmingCreate,
                        child: const Text('删除…'),
                      ),
                    ],
                  ),
              ],
            ),
            for (final (index, step) in item.text.steps.indexed)
              Padding(
                padding: const EdgeInsets.only(left: 33, right: 12),
                child: Row(
                  children: [
                    Checkbox(
                      value: step.done,
                      semanticLabel: step.text,
                      visualDensity: VisualDensity.compact,
                      onChanged: editable ? (_) => onStep(index) : null,
                    ),
                    Expanded(
                      child: Text(
                        step.text,
                        style: TextStyle(
                          color: step.done
                              ? colors.onSurfaceVariant
                              : colors.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(left: 47, top: 4),
              child: Text(
                [
                  status,
                  if (item.reminderAt > 0)
                    '提醒 ${DateTime.fromMillisecondsSinceEpoch(item.reminderAt).toString().substring(0, 16)}',
                ].join('  ·  '),
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TodoEditor extends StatefulWidget {
  const _TodoEditor({this.initial});
  final TodoText? initial;

  @override
  State<_TodoEditor> createState() => _TodoEditorState();
}

class _TodoEditorState extends State<_TodoEditor> {
  late var _title = widget.initial?.title ?? '';
  late final _steps = [
    for (final step in widget.initial?.steps ?? const <TodoStep>[])
      _StepInput(step.text, step.done),
  ];

  void _submit() {
    final title = _title.trim();
    if (title.isEmpty) return;
    final list = [
      for (final step in _steps)
        if (step.text.trim().isNotEmpty)
          (text: step.text.trim(), done: step.done),
    ];
    final done = list.isEmpty
        ? widget.initial?.done == true
        : list.every((step) => step.done);
    Navigator.pop(
      context,
      TodoText(
        title: title,
        steps: list,
        completedAt: done
            ? (widget.initial?.done == true
                  ? widget.initial!.completedAt
                  : DateTime.now().millisecondsSinceEpoch)
            : 0,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.initial == null ? '新建待办' : '编辑待办'),
    scrollable: true,
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextFormField(
            initialValue: _title,
            autofocus: true,
            decoration: const InputDecoration(labelText: '待办内容'),
            onChanged: (text) => setState(() => _title = text),
            onFieldSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 8),
          for (final step in _steps)
            Row(
              key: ObjectKey(step),
              children: [
                Checkbox(
                  value: step.done,
                  onChanged: (value) => setState(() => step.done = value!),
                ),
                Expanded(
                  child: TextFormField(
                    initialValue: step.text,
                    onChanged: (value) => step.text = value,
                    decoration: const InputDecoration(hintText: '子任务'),
                  ),
                ),
                IconButton(
                  tooltip: '移除子任务',
                  onPressed: () => setState(() => _steps.remove(step)),
                  icon: const Icon(Icons.close_rounded, size: 17),
                ),
              ],
            ),
          const SizedBox(height: 12),
          FButton(
            mainAxisSize: MainAxisSize.min,
            variant: FButtonVariant.outline,
            size: FButtonSizeVariant.sm,
            onPress: () => setState(() => _steps.add(_StepInput('', false))),
            prefix: const Icon(Icons.add, size: 16),
            child: const Text('添加子任务'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _title.trim().isEmpty ? null : _submit,
        child: const Text('保存待办'),
      ),
    ],
  );
}

class _StepInput {
  _StepInput(this.text, this.done);
  String text;
  bool done;
}
