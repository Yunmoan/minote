import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:markdown_quill/markdown_quill.dart';
import 'package:path/path.dart' as p;

import '../cloud/xiaomi_notes.dart';
import '../notes/note.dart';
import '../notes/note_store.dart';
import '../notes/note_text.dart';
import 'cloud_import_dialog.dart';
import 'workspace_panes.dart';

class Workspace extends StatefulWidget {
  const Workspace({
    super.key,
    required this.store,
    required this.profileDirectory,
  });

  final NoteStore store;
  final String profileDirectory;

  @override
  State<Workspace> createState() => _WorkspaceState();
}

quill.Document _readDocument(Note? note) {
  final text = note?.body ?? '';
  final rich =
      note?.richText ??
      (note?.summary.source == NoteSource.xiaomi && hasMarkdownTasks(text)
          ? readMarkdown(text).richText
          : null);
  if (rich != null) {
    try {
      return quill.Document.fromJson(jsonDecode(rich) as List<dynamic>);
    } catch (_) {
      // Plain text remains available if an older editor cannot read the delta.
    }
  }
  return text.isEmpty
      ? quill.Document()
      : quill.Document.fromJson([
          {'insert': '$text\n'},
        ]);
}

typedef _Draft = ({String id, int revision});

class _WorkspaceState extends State<Workspace> {
  final _search = TextEditingController();
  final _title = TextEditingController();
  final _body = quill.QuillController.basic();
  final _searchFocus = FocusNode();
  final _bodyFocus = FocusNode();
  final _bodyScroll = ScrollController();
  final _listScroll = ScrollController();
  late final AppLifecycleListener _lifecycle;
  NoteFilter _filter = const NoteFilter(NoteCollection.all);
  CloudLibrary _cloud = const CloudLibrary(folders: []);
  List<NoteSummary> _items = [];
  Note? _active;
  _Draft? _draft;
  StreamSubscription<quill.DocChange>? _bodyChanges;
  int _revision = 0;
  String _committedTitle = '';
  bool _settingEditor = false;
  Future<bool>? _saving;
  Timer? _editDelay;
  Timer? _searchDelay;
  int _listRequest = 0;
  bool _hasMore = false;
  bool _loading = true;
  bool _listError = false;
  bool _saveError = false;
  bool _changing = false;
  bool _showEditor = false;

  NoteStore get _store => widget.store;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onExitRequested: _onExitRequested);
    _listScroll.addListener(_loadMoreOnScroll);
    _title.addListener(_titleChanged);
    unawaited(_refreshList());
    unawaited(_refreshCloud());
  }

  Future<void> _refreshCloud() async {
    try {
      final cloud = await _store.cloudLibrary();
      if (mounted) setState(() => _cloud = cloud);
    } catch (_) {
      if (mounted) _notice('无法读取小米云缓存信息。');
    }
  }

  Future<void> _refreshList({bool more = false}) async {
    if (!mounted) return;
    final request = ++_listRequest;
    final offset = more ? _items.length : 0;
    setState(() {
      _loading = true;
      _listError = false;
    });
    try {
      final page = await _store.list(
        filter: _filter,
        search: _search.text,
        offset: offset,
      );
      if (!mounted || request != _listRequest) return;
      setState(() {
        _items = more ? [..._items, ...page.items] : page.items;
        _hasMore = page.hasMore;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _listRequest) return;
      setState(() {
        _listError = true;
        _loading = false;
      });
    }
  }

  void _loadMoreOnScroll() {
    if (_hasMore &&
        !_loading &&
        !_listError &&
        _listScroll.position.extentAfter < 240) {
      unawaited(_refreshList(more: true));
    }
  }

  void _changeSearch(String value) {
    _searchDelay?.cancel();
    _listRequest++;
    setState(() {
      _showEditor = false;
      _hasMore = false;
    });
    if (_listScroll.hasClients) _listScroll.jumpTo(0);
    _searchDelay = Timer(
      const Duration(milliseconds: 130),
      () => unawaited(_refreshList()),
    );
  }

  void _resetSearch() {
    _searchDelay?.cancel();
    _search.clear();
    if (_listScroll.hasClients) _listScroll.jumpTo(0);
  }

  void _titleChanged() {
    if (_settingEditor ||
        !_title.value.composing.isCollapsed ||
        _committedTitle == _title.text) {
      return;
    }
    _committedTitle = _title.text;
    _rememberEdit();
  }

  void _rememberEdit() {
    final summary = _active?.summary;
    if (summary == null || !summary.isLocal || summary.isDeleted) return;
    final showSaving = _draft == null || _saveError;
    _draft = (id: summary.id, revision: ++_revision);
    _saveError = false;
    if (showSaving) setState(() {});
    _editDelay?.cancel();
    _editDelay = Timer(
      const Duration(milliseconds: 320),
      () => unawaited(_flush()),
    );
  }

  Future<bool> _flush() {
    _editDelay?.cancel();
    if (_saving case final task?) return task;
    if (_draft == null) return Future.value(true);
    return _saving = _writeDrafts().whenComplete(() => _saving = null);
  }

  Future<bool> _writeDrafts() async {
    while (_draft != null) {
      final draft = _draft!;
      try {
        final document = _body.document;
        final saved = await _store.saveLocal(
          draft.id,
          _committedTitle,
          document.toPlainText().replaceFirst(RegExp(r'\n$'), ''),
          richText: jsonEncode(document.toDelta().toJson()),
        );
        if (_draft == draft) _draft = null;
        if (mounted) {
          setState(() {
            if (_active?.summary.id == saved.summary.id) _active = saved;
            _saveError = false;
          });
        }
      } catch (_) {
        if (mounted) setState(() => _saveError = true);
        return false;
      }
    }
    unawaited(_refreshList());
    return true;
  }

  Future<AppExitResponse> _onExitRequested() async {
    if (!await _flush()) return AppExitResponse.cancel;
    return AppExitResponse.exit;
  }

  Future<void> _change(Future<void> Function() operation) async {
    if (_changing) return;
    setState(() => _changing = true);
    try {
      if (await _flush() && mounted) await operation();
    } catch (_) {
      if (mounted) _notice('操作未完成，请重试。');
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  void _setActive(Note? note) {
    _settingEditor = true;
    _committedTitle = note?.summary.title ?? '';
    _title.text = _committedTitle;
    unawaited(_bodyChanges?.cancel());
    final oldDocument = _body.document;
    _body.document = _readDocument(note);
    _body.toggledStyle = const quill.Style();
    oldDocument.close();
    _bodyChanges = _body.document.changes.listen((change) => _rememberEdit());
    _settingEditor = false;
    if (_bodyScroll.hasClients) _bodyScroll.jumpTo(0);
    setState(() {
      _active = note;
      _showEditor = note != null;
    });
  }

  Future<void> _selectFilter(NoteFilter filter) => _change(() async {
    if (_filter == filter) return;
    _resetSearch();
    _filter = filter;
    _setActive(null);
    await _refreshList();
  });

  Future<void> _selectNote(String id) => _change(() async {
    if (_active?.summary.id == id) {
      setState(() => _showEditor = true);
      return;
    }
    final note = await _store.read(id);
    if (mounted) _setActive(note);
  });

  Future<void> _newNote() => _change(_createNote);

  Future<void> _createNote({
    String title = '',
    String body = '',
    String? richText,
  }) async {
    final note = await _store.createLocal(
      title: title,
      body: body,
      richText: richText,
    );
    if (!mounted) return;
    _resetSearch();
    if (_filter.collection != NoteCollection.all &&
        _filter.collection != NoteCollection.local) {
      _filter = const NoteFilter(NoteCollection.local);
    }
    _setActive(note);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _active?.summary.id == note.summary.id) {
        _bodyFocus.requestFocus();
      }
    });
    await _refreshList();
  }

  Future<void> _pin() => _change(() async {
    final note = _active!.summary;
    final updated = await _store.setPinned(note.id, !note.isPinned);
    if (!mounted) return;
    if (updated != null) setState(() => _active = updated);
    if (note.isPinned && _filter.collection == NoteCollection.pinned) {
      _setActive(null);
    }
    await _refreshList();
  });

  Future<void> _trash() => _change(() async {
    final note = _active!.summary;
    await _store.setTrashed(note.id, !note.isDeleted);
    if (!mounted) return;
    _setActive(null);
    await _refreshList();
    if (mounted) _notice(note.isDeleted ? '笔记已恢复。' : '笔记已移到最近删除。');
  });

  Future<void> _copyToLocal() => _change(() async {
    final note = _active!;
    await _createNote(
      title: note.summary.title,
      body: note.body,
      richText: jsonEncode(_body.document.toDelta().toJson()),
    );
    if (mounted) _notice('已创建本机副本。');
  });

  Future<void> _export() => _change(() async {
    final note = _active!;
    final title = note.summary.displayTitle.replaceAll(RegExp(r'\s+'), ' ');
    final stem = String.fromCharCodes(
      title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').runes.take(80),
    );
    final location = await getSaveLocation(suggestedName: 'MiNote $stem.md');
    if (location == null) return;
    final contents = DeltaToMarkdown().convert(_body.document.toDelta());
    final markdown = '# $title\n\n$contents\n';
    await File(location.path).writeAsString(markdown, flush: true);
    if (mounted) _notice('Markdown 已导出。');
  });

  Future<void> _importText() => _change(() async {
    const types = XTypeGroup(
      label: '文本和 Markdown',
      extensions: ['txt', 'md', 'markdown'],
      uniformTypeIdentifiers: [
        'public.plain-text',
        'net.daringfireball.markdown',
      ],
    );
    final file = await openFile(acceptedTypeGroups: [types]);
    if (file == null) return;
    try {
      final body = utf8
          .decode(await file.readAsBytes())
          .replaceAll('\u0000', '');
      final isMarkdown = const {
        '.md',
        '.markdown',
      }.contains(p.extension(file.name).toLowerCase());
      final imported = isMarkdown
          ? readMarkdown(body)
          : (text: body, richText: null, hasMedia: false);
      await _createNote(
        title: p.basenameWithoutExtension(file.name),
        body: imported.text,
        richText: imported.richText,
      );
    } on FormatException {
      if (mounted) _notice('此文件无法按 UTF-8 读取。');
    }
  });

  Future<void> _importCloud() => _change(() async {
    final snapshot = await showDialog<CloudSnapshot>(
      context: context,
      barrierDismissible: false,
      builder: (context) => CloudImportDialog(
        store: _store,
        profileDirectory: widget.profileDirectory,
      ),
    );
    if (!mounted || snapshot == null) return;
    _resetSearch();
    _filter = const NoteFilter(NoteCollection.xiaomi);
    _setActive(null);
    await Future.wait([_refreshCloud(), _refreshList()]);
    if (!mounted) return;
    final skipped = snapshot.skipped > 0
        ? '，跳过 ${snapshot.skipped} 条私密、加密或暂不支持的笔记'
        : '';
    _notice('已拉取 ${snapshot.notes.length} 条笔记$skipped。');
  });

  Future<void> _clearCloud() => _change(() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除小米云缓存？'),
        content: const Text('清除后可以重新拉取云端笔记。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清除缓存'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _store.clearCloud();
    if (!mounted) return;
    if (_active?.summary.source == NoteSource.xiaomi) _setActive(null);
    if (_filter.folderId != null) {
      _filter = const NoteFilter(NoteCollection.xiaomi);
    }
    await Future.wait([_refreshCloud(), _refreshList()]);
  });

  void _notice(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 4)),
      );
  }

  void _focusSearch() {
    setState(() => _showEditor = false);
    _searchFocus.requestFocus();
    _search.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _search.text.length,
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _editDelay?.cancel();
    _searchDelay?.cancel();
    unawaited(_bodyChanges?.cancel());
    _search.dispose();
    _title.dispose();
    _body.dispose();
    _searchFocus.dispose();
    _bodyFocus.dispose();
    _bodyScroll.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isMac = Platform.isMacOS;
    SingleActivator shortcut(LogicalKeyboardKey key) =>
        SingleActivator(key, control: !isMac, meta: isMac);
    return CallbackShortcuts(
      bindings: {
        shortcut(LogicalKeyboardKey.keyN): () => unawaited(_newNote()),
        shortcut(LogicalKeyboardKey.keyK): _focusSearch,
        shortcut(LogicalKeyboardKey.keyF): _focusSearch,
        shortcut(LogicalKeyboardKey.keyS): () => unawaited(_flush()),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 730;
              final compact = constraints.maxWidth < 1000;
              final list = NotesListPane(
                filter: _filter,
                folders: _cloud.folders,
                notes: _items,
                activeId: _active?.summary.id,
                loading: _loading,
                failed: _listError,
                searching: _search.text.trim().isNotEmpty,
                controller: _listScroll,
                onSelect: _selectNote,
                onRetry: _refreshList,
                mobileFilters: narrow
                    ? (selected) => unawaited(_selectFilter(selected))
                    : null,
              );
              _body.readOnly =
                  _changing ||
                  !(_active?.summary.isLocal ?? false) ||
                  (_active?.summary.isDeleted ?? false);
              final editor = NoteEditorPane(
                note: _active,
                folders: _cloud.folders,
                title: _title,
                body: _body,
                bodyFocus: _bodyFocus,
                bodyScroll: _bodyScroll,
                changing: _changing,
                dirty: _draft != null,
                saveError: _saveError,
                onPin: _pin,
                onTrash: _trash,
                onCopy: _copyToLocal,
                onExport: _export,
                onSave: _flush,
                onBack: narrow
                    ? () => setState(() => _showEditor = false)
                    : null,
              );
              final colors = Theme.of(context).colorScheme;
              final sheet = DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  border: Border.all(color: colors.outlineVariant),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(1),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: narrow
                        ? (_showEditor ? editor : list)
                        : Row(
                            children: [
                              SizedBox(width: compact ? 234 : 292, child: list),
                              const VerticalDivider(width: 1),
                              Expanded(child: editor),
                            ],
                          ),
                  ),
                ),
              );
              return Column(
                children: [
                  NotebookToolbar(
                    labels: constraints.maxWidth >= 760,
                    search: _search,
                    searchFocus: _searchFocus,
                    searchShortcut: isMac ? '⌘ K' : 'Ctrl K',
                    changing: _changing,
                    hasCloudCache: _cloud.importedAt != null,
                    onSearch: _changeSearch,
                    onNew: _newNote,
                    onCloud: _importCloud,
                    onImportText: _importText,
                    onClearCache: _clearCloud,
                  ),
                  Expanded(
                    child: Row(
                      children: [
                        if (!narrow)
                          SizedBox(
                            width: compact ? 157 : 190,
                            child: NotebookSidebar(
                              filter: _filter,
                              cloud: _cloud,
                              onSelect: _selectFilter,
                            ),
                          ),
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              narrow ? 9 : 0,
                              0,
                              narrow ? 9 : 13,
                              11,
                            ),
                            child: sheet,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
