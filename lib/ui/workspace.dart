import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../app_identity.dart';
import '../cloud/xiaomi_notes.dart';
import '../cloud/cloud_sync.dart';
import '../cloud/xiaomi_web_session.dart';
import '../notes/note.dart';
import '../notes/note_store.dart';
import '../notes/note_text.dart';
import '../notes/todo.dart';
import 'cloud_import_dialog.dart';
import 'conflict_dialog.dart';
import 'format_preview.dart';
import 'notebook_preferences.dart';
import 'rich_note_editor.dart' show noteEmbedBuilders;
import 'todo_pane.dart';
import 'workspace_panes.dart';

class Workspace extends StatefulWidget {
  const Workspace({
    super.key,
    required this.store,
    required this.profileDirectory,
    this.preferences = const NotebookPreferences(),
    this.onPreferencesChanged,
    this.customTitleBar = false,
  });

  final NoteStore store;
  final String profileDirectory;
  final NotebookPreferences preferences;
  final Future<void> Function(NotebookPreferences)? onPreferencesChanged;
  final bool customTitleBar;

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

const _editorSaveInterval = Duration(seconds: 3);

class _WorkspaceState extends State<Workspace> with WindowListener {
  final _search = TextEditingController();
  final _title = TextEditingController();
  final _body = quill.QuillController.basic();
  final _searchFocus = FocusNode();
  final _titleFocus = FocusNode();
  final _bodyFocus = FocusNode();
  final _bodyScroll = ScrollController();
  final _listScroll = ScrollController();
  final _todoPane = GlobalKey<TodoPaneState>();
  late final AppLifecycleListener _lifecycle;
  NoteFilter _filter = const NoteFilter(NoteCollection.all);
  CloudLibrary _cloud = const CloudLibrary(folders: []);
  List<NoteSummary> _items = [];
  Note? _active;
  NoteConflict? _activeConflict;
  _Draft? _draft;
  String? _newDraftId;
  bool _newDraftInCloud = false;
  StreamSubscription<quill.DocChange>? _bodyChanges;
  int _revision = 0;
  String _committedTitle = '';
  bool _settingEditor = false;
  Future<bool>? _saving;
  Timer? _editDelay;
  Timer? _blurSaveDelay;
  Timer? _searchDelay;
  Timer? _autoSyncTimer;
  DateTime? _scheduledSync;
  bool _syncAgain = false;
  XiaomiWebSession? _backgroundSession;
  bool _connected = false;
  bool _syncing = false;
  bool _connecting = false;
  bool _needsLogin = false;
  String? _syncStatus;
  String _lastSearch = '';
  int _listRequest = 0;
  int _navigationRequest = 0;
  bool _hasMore = false;
  bool _loading = false;
  bool _listReady = false;
  bool _listError = false;
  bool _saveError = false;
  bool _changing = false;
  bool _showEditor = false;
  bool _closing = false;
  bool? _todoCompleted;
  List<TodoItem>? _todos;
  int _todoRequest = 0;
  String? _todoSyncError;

  NoteStore get _store => widget.store;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onExitRequested: _onExitRequested);
    if (widget.customTitleBar) {
      windowManager.addListener(this);
      unawaited(windowManager.setPreventClose(true));
    }
    _listScroll.addListener(_loadMoreOnScroll);
    _title.addListener(_titleChanged);
    _titleFocus.addListener(_editorFocusChanged);
    _bodyFocus.addListener(_editorFocusChanged);
    unawaited(_refreshList());
    unawaited(_refreshCloud());
  }

  Future<void> _refreshCloud() async {
    try {
      final cloud = await _store.cloudLibrary();
      if (mounted) {
        final justConnected = !_connected && cloud.connected && !_syncing;
        setState(() {
          _cloud = cloud;
          _connected = cloud.connected;
        });
        _scheduleSync(justConnected ? const Duration(seconds: 1) : null);
      }
    } catch (_) {
      if (mounted) _notice('无法读取小米云缓存信息。');
    }
  }

  Future<void> _refreshList({bool more = false}) async {
    if (!mounted) return;
    final request = ++_listRequest;
    final offset = more ? _items.length : 0;
    _loading = true;
    try {
      final page = await _store.list(
        filter: _filter,
        search: _search.text,
        offset: offset,
      );
      if (!mounted || request != _listRequest) return;
      setState(() => _acceptList(page, append: more));
    } catch (_) {
      if (!mounted || request != _listRequest) return;
      _loading = false;
      if (!_listReady) setState(() => _listError = true);
    }
  }

  void _acceptList(NotesPage page, {bool append = false}) {
    _items = append ? [..._items, ...page.items] : page.items;
    _hasMore = page.hasMore;
    _loading = false;
    _listError = false;
    _listReady = true;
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
    if (value == _lastSearch) return;
    _lastSearch = value;
    _navigationRequest++;
    if (_todoCompleted != null) {
      setState(() {});
      return;
    }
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
    _lastSearch = '';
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
    final active = _active;
    if (active == null || !active.editable) return;
    final showSaving = _draft == null || _saveError;
    _draft = (id: active.summary.id, revision: ++_revision);
    _saveError = false;
    if (showSaving) setState(() {});
    _editDelay ??= Timer(_editorSaveInterval, () => unawaited(_flush()));
  }

  void _editorFocusChanged() {
    _blurSaveDelay?.cancel();
    if (_titleFocus.hasFocus || _bodyFocus.hasFocus) return;
    _blurSaveDelay = Timer(
      const Duration(milliseconds: 60),
      () => unawaited(_flush()),
    );
  }

  Future<bool> _flush() {
    _editDelay?.cancel();
    _editDelay = null;
    if (_saving case final task?) return task;
    if (_draft == null) return Future.value(true);
    return _saving = _writeDrafts().whenComplete(() => _saving = null);
  }

  Future<bool> _writeDrafts() async {
    while (_draft != null) {
      final draft = _draft!;
      try {
        final document = _body.document;
        final body = document
            .toPlainText(noteEmbedBuilders)
            .replaceFirst(RegExp(r'\n$'), '');
        final rich = jsonEncode(document.toDelta().toJson());
        final isNew = draft.id == _newDraftId;
        if (isNew && _committedTitle.trim().isEmpty && body.trim().isEmpty) {
          if (mounted) setState(() => _draft = null);
          break;
        }
        final saved = isNew
            ? await _store.createLocal(
                draftId: draft.id,
                title: _committedTitle,
                body: body,
                richText: rich,
                sync: _connected && _newDraftInCloud,
              )
            : await _store.saveLocal(
                draft.id,
                _committedTitle,
                body,
                richText: rich,
                expectedCloudTag: _active?.cloud?.tag,
                expectedCloudRevision: _active?.cloud?.revision,
              );
        if (isNew) _newDraftId = null;
        if (_draft == draft) _draft = null;
        if (mounted) {
          setState(() {
            if (_active?.summary.id == draft.id) _active = saved;
            _saveError = false;
          });
          if (saved.summary.id != draft.id) {
            if (_draft case final next? when next.id == draft.id) {
              _draft = (id: saved.summary.id, revision: next.revision);
            }
            _notice('云端已有更新。本机修改保存在冲突副本。');
            unawaited(_loadConflict(saved.summary.id));
          }
          if (saved.cloud != null) _scheduleSync(Duration.zero);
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

  @override
  void onWindowClose() => unawaited(_closeWindow());

  @override
  void onWindowBlur() => unawaited(_flush());

  Future<void> _closeWindow() async {
    if (_closing) return;
    _closing = true;
    try {
      if (!await _flush()) {
        if (mounted) _notice('保存失败。请重试后再关闭窗口。');
        return;
      }
      await windowManager.setPreventClose(false);
      await windowManager.close();
    } finally {
      _closing = false;
    }
  }

  Future<void> _change(Future<void> Function() operation) async {
    if (_changing) return;
    _navigationRequest++;
    setState(() => _changing = true);
    try {
      if (await _flush() && mounted) await operation();
    } catch (_) {
      if (mounted) _notice('操作未完成，请重试。');
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  Future<void> _navigate(Future<VoidCallback?> Function() prepare) async {
    if (_changing) return;
    final request = ++_navigationRequest;
    bool current() => mounted && request == _navigationRequest;
    try {
      if (!await _flush() || !current()) return;
      final show = await prepare();
      if (show != null && current() && await _flush() && current()) show();
    } catch (_) {
      if (current()) _notice('无法打开此页面，请重试。');
    }
  }

  void _setActive(Note? note) {
    if (note == null && _active == null) {
      setState(() => _showEditor = false);
      return;
    }
    if (_newDraftId != note?.summary.id) _newDraftId = null;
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
      _activeConflict = null;
      _showEditor = note != null;
    });
    if (note?.summary.isLocal == true) {
      unawaited(_loadConflict(note!.summary.id));
    }
  }

  Future<void> _loadConflict(String id) async {
    final conflict = await _store.conflictFor(id);
    if (mounted && _active?.summary.id == id) {
      setState(() => _activeConflict = conflict);
    }
  }

  Future<void> _openConflict() => _change(() async {
    final cached = _activeConflict;
    final note = _active;
    if (cached == null || note == null) return;
    final choice = await showDialog<ConflictResolution>(
      context: context,
      builder: (context) => ConflictDialog(local: note, conflict: cached),
    );
    if (!mounted || choice == null) return;
    if (!await _store.resolveConflict(note.summary.id, choice)) {
      await _loadConflict(note.summary.id);
      if (mounted) _notice('云端版本有更新，请重新查看差异。');
      return;
    }
    if (!mounted) return;
    if (choice == ConflictResolution.keepBoth) {
      setState(() => _activeConflict = null);
    } else {
      final remote = await _store.read(cached.remoteId);
      if (mounted) _setActive(remote);
    }
    if (choice == ConflictResolution.useLocal) {
      _scheduleSync(const Duration(seconds: 1));
    }
    await _refreshList();
  });

  Future<void> _selectFilter(NoteFilter filter) => _navigate(() async {
    if (_filter == filter && _todoCompleted == null) return null;
    final page = await _store.list(filter: filter);
    return () {
      _listRequest++;
      _resetSearch();
      _filter = filter;
      _todoCompleted = null;
      _acceptList(page);
      _setActive(null);
    };
  });

  Future<void> _selectTodo(bool completed) => _navigate(() async {
    if (_todoCompleted == completed) return null;
    final items = _todos ?? await _store.listTodos();
    return () {
      if (_todoCompleted == null) {
        _resetSearch();
        _setActive(null);
      }
      setState(() {
        _todos ??= items;
        _todoCompleted = completed;
      });
    };
  });

  Future<void> _refreshTodos() async {
    if (!mounted) return;
    final request = ++_todoRequest;
    try {
      final items = await _store.listTodos();
      if (mounted && request == _todoRequest) setState(() => _todos = items);
    } catch (_) {
      if (mounted && request == _todoRequest && _todoCompleted != null) {
        _notice('暂时无法刷新待办。');
      }
    }
  }

  void _newItem() {
    if (_todoCompleted == null) {
      unawaited(_newNote());
    } else {
      unawaited(_todoPane.currentState?.create());
    }
  }

  Future<void> _selectNote(String id) => _navigate(() async {
    if (_active?.summary.id == id) {
      return () => setState(() => _showEditor = true);
    }
    final note = await _store.read(id);
    return () {
      if (note == null) {
        _notice('这条笔记已移除。');
        unawaited(_refreshList());
      } else {
        _setActive(note);
      }
    };
  });

  Future<void> _newNote() => _navigate(() async {
    final note = Note.local();
    final sync = _connected && widget.preferences.newNotesInCloud;
    final filter = _filter.collection == NoteCollection.all
        ? _filter
        : NoteFilter(sync ? NoteCollection.xiaomi : NoteCollection.local);
    final page = filter != _filter || _search.text.isNotEmpty
        ? await _store.list(filter: filter)
        : null;
    return () {
      if (page != null) {
        _listRequest++;
        _acceptList(page);
      }
      _filter = filter;
      _newDraftId = note.summary.id;
      _newDraftInCloud = sync;
      _resetSearch();
      _setActive(note);
      _focusNewNote(note.summary.id);
    };
  });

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
    _todoCompleted = null;
    _resetSearch();
    if (_filter.collection != NoteCollection.all) {
      _filter = const NoteFilter(NoteCollection.local);
    }
    _setActive(note);
    _focusNewNote(note.summary.id);
    await _refreshList();
  }

  void _focusNewNote(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _active?.summary.id == id) {
        _bodyFocus.requestFocus();
      }
    });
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
    if (_newDraftId == note.id) {
      _setActive(null);
      return;
    }
    if (!note.isLocal) {
      if (_active!.cloud?.id == null) {
        _notice('这条笔记正在等待云端确认。');
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('移到小米云最近删除？'),
          content: const Text('下一次同步后，这条笔记会移到手机和云端的最近删除。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('移到最近删除'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await _store.queueCloudTrash(note.id);
      _scheduleSync(const Duration(seconds: 1));
    } else {
      await _store.setTrashed(note.id, !note.isDeleted);
    }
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
    final location = await getSaveLocation(
      suggestedName: '$appDisplayName $stem.md',
    );
    if (location == null) return;
    final contents = writeMarkdown(_body.document);
    final markdown = '# $title\n\n$contents\n';
    await File(location.path).writeAsString(markdown, flush: true);
    if (mounted) _notice('Markdown 已导出。');
  });

  Future<void> _importText() => _change(() async {
    const types = XTypeGroup(
      label: '文本、Markdown 和 HTML',
      extensions: ['txt', 'md', 'markdown', 'html', 'htm'],
      uniformTypeIdentifiers: [
        'public.plain-text',
        'net.daringfireball.markdown',
        'public.html',
      ],
    );
    final file = await openFile(acceptedTypeGroups: [types]);
    if (file == null) return;
    try {
      final body = utf8
          .decode(await file.readAsBytes())
          .replaceAll('\u0000', '');
      final imported = switch (p.extension(file.name).toLowerCase()) {
        '.md' || '.markdown' => readMarkdown(body),
        '.html' || '.htm' => readNoteMarkup(body),
        _ => (text: body, richText: null, hasMedia: false),
      };
      if (!mounted) return;
      final accept = await showDialog<bool>(
        context: context,
        builder: (context) => FormatPreview(
          title: file.name,
          original: body,
          parsed: imported,
          importing: true,
        ),
      );
      if (accept != true || !mounted) return;
      await _createNote(
        title: p.basenameWithoutExtension(file.name),
        body: imported.text,
        richText: imported.richText,
      );
    } on FormatException {
      if (mounted) _notice('此文件无法按 UTF-8 读取。');
    }
  });

  Future<void> _previewNote() => _change(() async {
    final note = _active!;
    final formatted = jsonEncode(_body.document.toDelta().toJson());
    final markdown = writeMarkdown(_body.document);
    await showDialog<void>(
      context: context,
      builder: (context) => FormatPreview(
        title: note.summary.displayTitle,
        modifiedAt: note.summary.modifiedAt > 0
            ? DateTime.fromMillisecondsSinceEpoch(note.summary.modifiedAt)
            : null,
        original: markdown,
        parsed: (
          text: note.body,
          richText: formatted,
          hasMedia: note.hasOmittedContent,
        ),
      ),
    );
  });

  Future<void> _publishNote() => _change(() async {
    final note = await _store.queueUpload(_active!.summary.id);
    if (!mounted) return;
    if (_filter.collection == NoteCollection.local) {
      _filter = const NoteFilter(NoteCollection.xiaomi);
    }
    setState(() => _active = note);
    _scheduleSync(const Duration(seconds: 1));
    await _refreshList();
    if (mounted) _notice('已加入小米云同步队列。');
  });

  void _scheduleSync([Duration? delay]) {
    if (!mounted) return;
    if (!_connected || _needsLogin || !widget.preferences.autoSync) {
      _autoSyncTimer?.cancel();
      _scheduledSync = null;
      return;
    }
    final wait = delay ?? Duration(minutes: widget.preferences.syncMinutes);
    final due = DateTime.now().add(wait);
    final scheduled = _scheduledSync;
    if (scheduled != null && !due.isBefore(scheduled)) return;
    _autoSyncTimer?.cancel();
    _scheduledSync = due;
    _autoSyncTimer = Timer(wait, () {
      _scheduledSync = null;
      unawaited(_syncInBackground());
    });
  }

  Future<void> _syncInBackground({bool manual = false}) async {
    if (!mounted) return;
    if (_syncing) {
      _syncAgain = true;
      return;
    }
    if (_connecting) {
      _scheduleSync(const Duration(seconds: 5));
      return;
    }
    setState(() {
      _syncing = true;
      _syncStatus = '正在同步';
    });
    XiaomiWebSession? session;
    var reconnect = false;
    try {
      if (!await _flush() || !mounted) return;
      session = await XiaomiWebSession.open(
        profileDirectory: widget.profileDirectory,
        background: true,
      );
      _backgroundSession = session;
      final cutoff = DateTime.now().add(const Duration(seconds: 12));
      while (mounted &&
          !session.isClosed &&
          !session.isOnNotesPage &&
          DateTime.now().isBefore(cutoff)) {
        await Future<void>.delayed(const Duration(milliseconds: 180));
      }
      if (!mounted) return;
      if (!session.isOnNotesPage) throw const CloudImportException('暂时无法连接小米云');
      final report = await CloudSync(_store)
          .synchronize(session: session, onProgress: (_) {});
      if (!mounted) return;
      await _showSyncResult(report, manual: manual);
    } on XiaomiSignInRequired {
      reconnect = manual;
      if (mounted) {
        setState(() {
          _needsLogin = true;
          _syncStatus = '小米云待登录';
        });
      }
    } on CloudImportException catch (error) {
      if (mounted) {
        setState(() => _syncStatus = '同步待重试');
        if (manual) _notice(error.message);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _syncStatus = '同步待重试');
        if (manual) _notice('同步暂时失败。');
      }
      debugPrint('$appDisplayName background sync: ${error.runtimeType}');
    } finally {
      try {
        await session?.close();
      } catch (_) {
        /* already closed */
      }
      _backgroundSession = null;
      if (mounted) {
        setState(() => _syncing = false);
        _scheduleSync(_syncAgain ? Duration.zero : null);
        _syncAgain = false;
      }
    }
    if (reconnect && mounted) await _connectCloud();
  }

  Future<void> _importCloud() => _connected && !_needsLogin
      ? _syncInBackground(manual: true)
      : _connectCloud();

  Future<void> _connectCloud() => _change(() async {
    if (_syncing) return;
    CloudSyncReport? report;
    _connecting = true;
    try {
      report = await showDialog<CloudSyncReport>(
        context: context,
        barrierDismissible: false,
        builder: (context) => CloudImportDialog(
          store: _store,
          profileDirectory: widget.profileDirectory,
        ),
      );
    } finally {
      _connecting = false;
    }
    if (!mounted || report == null) return;
    _resetSearch();
    _filter = const NoteFilter(NoteCollection.xiaomi);
    _setActive(null);
    setState(() => _needsLogin = false);
    await _showSyncResult(report, manual: true);
  });

  Future<void> _showSyncResult(
    CloudSyncReport report, {
    required bool manual,
  }) async {
    final prior = _active;
    if (prior != null && !prior.summary.isLocal && _draft == null) {
      final latest = await _store.read(prior.summary.id);
      if (mounted && _draft == null && _active == prior) {
        if (latest != null &&
            latest.body == prior.body &&
            latest.richText == prior.richText &&
            latest.summary.title == prior.summary.title) {
          setState(() => _active = latest);
        } else {
          _setActive(latest);
        }
      }
    }
    await Future.wait([
      _refreshCloud(),
      _refreshList(),
      if (_todos != null) _refreshTodos(),
    ]);
    if (!mounted) return;
    final suffix = report.conflicts > 0
        ? ' · ${report.conflicts} 处冲突'
        : report.pending > 0
        ? ' · ${report.pending} 条待确认'
        : '';
    setState(() {
      _todoSyncError = report.todoError;
      _syncStatus = report.encrypted
          ? '加密笔记库 · 只读同步'
          : report.todoError != null
          ? '待办同步待重试'
          : (report.todos?.conflicts ?? 0) > 0
          ? '待办有同步冲突'
          : report.conflicts > 0 || report.pending > 0
          ? '同步完成$suffix'
          : null;
    });
    if (manual || report.conflicts > 0) {
      final todoStatus = (report.todos?.uploaded ?? 0) > 0
          ? ' · 待办写回 ${report.todos!.uploaded}'
          : '';
      _notice(
        '笔记拉取 ${report.downloaded} · 写回 ${report.uploaded}$todoStatus$suffix',
      );
    }
  }

  Future<void> _preferences() => _change(() async {
    var disconnect = false;
    final chosen = await showDialog<NotebookPreferences>(
      context: context,
      builder: (context) => PreferencesDialog(
        initial: widget.preferences,
        connected: _connected,
        onDisconnect: () {
          disconnect = true;
          Navigator.pop(context);
        },
      ),
    );
    if (!mounted) return;
    if (disconnect) {
      await _disconnectCloud();
    } else if (chosen != null) {
      await widget.onPreferencesChanged?.call(chosen);
    }
  });

  Future<void> _clearCloud() => _change(_disconnectCloud);

  Future<void> _disconnectCloud() async {
    if (_syncing) {
      _notice('请等这次同步结束再断开。');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('断开小米云？'),
        content: const Text('云端缓存会从此设备移除。待同步的笔记和待办会保存在本机。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('断开'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_syncing) {
      _notice('请等这次同步结束再断开。');
      return;
    }
    await _store.clearCloud();
    if (!mounted) return;
    setState(() {
      _todoSyncError = null;
    });
    if (_active?.summary.source == NoteSource.xiaomi) _setActive(null);
    if (_filter.folderId != null) {
      _filter = const NoteFilter(NoteCollection.xiaomi);
    }
    await Future.wait([
      _refreshCloud(),
      _refreshList(),
      if (_todos != null) _refreshTodos(),
    ]);
  }

  @override
  void didUpdateWidget(covariant Workspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preferences.autoSync != widget.preferences.autoSync ||
        oldWidget.preferences.syncMinutes != widget.preferences.syncMinutes) {
      _autoSyncTimer?.cancel();
      _scheduledSync = null;
      _scheduleSync();
    }
  }

  void _notice(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 4)),
      );
  }

  void _focusSearch() {
    _navigationRequest++;
    setState(() => _showEditor = false);
    _searchFocus.requestFocus();
    _search.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _search.text.length,
    );
  }

  @override
  void dispose() {
    if (widget.customTitleBar) windowManager.removeListener(this);
    _lifecycle.dispose();
    _editDelay?.cancel();
    _blurSaveDelay?.cancel();
    _searchDelay?.cancel();
    _autoSyncTimer?.cancel();
    unawaited(_backgroundSession?.close());
    unawaited(_bodyChanges?.cancel());
    _search.dispose();
    _title.dispose();
    _body.dispose();
    _searchFocus.dispose();
    _titleFocus.dispose();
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
        shortcut(LogicalKeyboardKey.keyN): _newItem,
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
                loading: !_listReady,
                failed: _listError,
                searching: _search.text.trim().isNotEmpty,
                controller: _listScroll,
                onSelect: _selectNote,
                onRetry: _refreshList,
                mobileFilters: narrow
                    ? (selected) => unawaited(_selectFilter(selected))
                    : null,
              );
              _body.readOnly = _changing || !(_active?.editable ?? false);
              final editor = NoteEditorPane(
                note: _active,
                folders: _cloud.folders,
                title: _title,
                titleFocus: _titleFocus,
                body: _body,
                bodyFocus: _bodyFocus,
                bodyScroll: _bodyScroll,
                changing: _changing,
                dirty: _draft != null,
                newDraft: _newDraftId != null,
                saveError: _saveError,
                onPin: _pin,
                onTrash: _trash,
                onCopy: _copyToLocal,
                onExport: _export,
                onPreview: _previewNote,
                onConflict: _activeConflict == null ? null : _openConflict,
                onPublish:
                    _connected &&
                        (_active?.summary.isLocal ?? false) &&
                        _newDraftId == null &&
                        !(_active?.summary.isDeleted ?? true)
                    ? _publishNote
                    : null,
                onSave: _flush,
                onBack: narrow
                    ? () => _navigate(
                        () async =>
                            () => setState(() => _showEditor = false),
                      )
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
                    child: _todoCompleted != null
                        ? TodoPane(
                            key: _todoPane,
                            store: _store,
                            items: _todos!,
                            completed: _todoCompleted!,
                            connected: _connected,
                            search: _search.text,
                            syncError: _todoSyncError,
                            onSection: _selectTodo,
                            onSync: _importCloud,
                            onRefresh: _refreshTodos,
                            onChanged: () => _scheduleSync(Duration.zero),
                            onBack: narrow
                                ? () => unawaited(_selectFilter(_filter))
                                : null,
                          )
                        : narrow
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
                    labels:
                        constraints.maxWidth >=
                        (widget.customTitleBar ? 855 : 760),
                    customTitleBar: widget.customTitleBar,
                    todoMode: _todoCompleted != null,
                    search: _search,
                    searchFocus: _searchFocus,
                    searchShortcut: isMac ? '⌘ K' : 'Ctrl K',
                    changing: _changing,
                    hasCloudCache: _cloud.importedAt != null,
                    onSearch: _changeSearch,
                    onNew: _newItem,
                    onCloud: _importCloud,
                    onImportText: _importText,
                    onClearCache: _clearCloud,
                    onSettings: _preferences,
                    onSwitchSurface: () => _todoCompleted == null
                        ? unawaited(_selectTodo(false))
                        : unawaited(_selectFilter(_filter)),
                    syncing: _syncing,
                    connected: _connected,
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
                              syncStatus: _syncStatus,
                              onSelect: _selectFilter,
                              todoCompleted: _todoCompleted,
                              onTodo: _selectTodo,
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
