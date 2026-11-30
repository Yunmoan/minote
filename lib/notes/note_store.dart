import 'dart:convert';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import '../app_identity.dart';
import 'note.dart';
import 'todo.dart';

part 'note_sync_store.dart';
part 'todo_store.dart';

class NoteStore {
  NoteStore(this.path);

  final String path;

  static const pageSize = 60;
  static const _summaryColumns = '''
    id, source, title, preview, created_at, modified_at,
    folder_id, pinned_at, deleted_at
  ''';

  Future<void> initialize() => _run((db) {
    db.execute('PRAGMA journal_mode = WAL');
    _transaction(db, () {
      final version = db.select('PRAGMA user_version').first.values.first;
      if (version is! int || version < 0 || version > 4) {
        throw StateError('Unsupported notebook schema');
      }
      if (version == 1) {
        db.execute('ALTER TABLE notes ADD COLUMN rich_text TEXT;');
      }
      if (version == 0) {
        db.execute('''
        CREATE TABLE notes (
          id TEXT NOT NULL PRIMARY KEY,
          source INTEGER NOT NULL CHECK (source IN (0, 1)),
          title TEXT NOT NULL,
          body TEXT NOT NULL,
          preview TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          modified_at INTEGER NOT NULL,
          folder_id TEXT,
          pinned_at INTEGER NOT NULL DEFAULT 0,
          deleted_at INTEGER NOT NULL DEFAULT 0,
          omitted_content INTEGER NOT NULL DEFAULT 0,
          rich_text TEXT
        );
        CREATE INDEX notes_order ON notes (
          deleted_at, pinned_at DESC, modified_at DESC, id
        );
        CREATE INDEX notes_source_order ON notes (
          source, deleted_at, pinned_at DESC, modified_at DESC, id
        );
        CREATE INDEX notes_folder_order ON notes (
          folder_id, deleted_at, pinned_at DESC, modified_at DESC, id
        );
        CREATE TABLE cloud_folders (id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL);
        CREATE TABLE cloud_state (
          id INTEGER PRIMARY KEY CHECK (id = 1), imported_at INTEGER NOT NULL
        );
        CREATE VIRTUAL TABLE notes_fts USING fts5(
          title, body, content='notes', content_rowid='rowid', tokenize='trigram'
        );
        CREATE TRIGGER notes_insert AFTER INSERT ON notes BEGIN
          INSERT INTO notes_fts (rowid, title, body) VALUES (new.rowid, new.title, new.body);
        END;
        CREATE TRIGGER notes_delete AFTER DELETE ON notes BEGIN
          INSERT INTO notes_fts (notes_fts, rowid, title, body)
          VALUES ('delete', old.rowid, old.title, old.body);
        END;
        CREATE TRIGGER notes_update AFTER UPDATE OF title, body ON notes BEGIN
          INSERT INTO notes_fts (notes_fts, rowid, title, body)
          VALUES ('delete', old.rowid, old.title, old.body);
          INSERT INTO notes_fts (rowid, title, body) VALUES (new.rowid, new.title, new.body);
        END;
      ''');
      }
      if (version < 3) {
        db.execute('''
        ALTER TABLE notes ADD COLUMN cloud_id TEXT;
        ALTER TABLE notes ADD COLUMN cloud_tag TEXT;
        ALTER TABLE notes ADD COLUMN cloud_format TEXT;
        ALTER TABLE notes ADD COLUMN cloud_extra TEXT;
        ALTER TABLE notes ADD COLUMN cloud_pending INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE notes ADD COLUMN cloud_revision INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE notes ADD COLUMN upload_key TEXT;
        ALTER TABLE notes ADD COLUMN upload_revision INTEGER;
        ALTER TABLE cloud_state ADD COLUMN account_key TEXT;
        CREATE UNIQUE INDEX notes_cloud_id ON notes(cloud_id) WHERE cloud_id IS NOT NULL;
        CREATE TABLE preferences (key TEXT NOT NULL PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE note_conflicts (
          copy_id TEXT NOT NULL PRIMARY KEY, remote_id TEXT NOT NULL, cloud_tag TEXT,
          account_key TEXT, cloud_title TEXT, cloud_body TEXT, cloud_rich TEXT
        );
        UPDATE notes SET cloud_id = substr(id, 8) WHERE source = 1 AND id LIKE 'xiaomi:%';
      ''');
      }
      if (version < 4) {
        db.execute('''
          CREATE TABLE todos (
            id TEXT NOT NULL PRIMARY KEY,
            remote_id TEXT UNIQUE,
            etag TEXT,
            content TEXT NOT NULL,
            modified_at INTEGER NOT NULL,
            reminder_at INTEGER NOT NULL DEFAULT 0,
            read_only INTEGER NOT NULL DEFAULT 0,
            pending INTEGER NOT NULL DEFAULT 0,
            revision INTEGER NOT NULL DEFAULT 0,
            sent_revision INTEGER,
            sent_content TEXT,
            client_id INTEGER,
            conflict_content TEXT,
            conflict_etag TEXT
          );
          PRAGMA user_version = 4;
        ''');
      }
    });
  });

  Future<NotesPage> list({
    required NoteFilter filter,
    String search = '',
    int offset = 0,
  }) => _run((db) {
    final conditions = <String>[];
    final params = <Object?>[];
    final isTrash = filter.collection == NoteCollection.trash;
    conditions.add(isTrash ? 'deleted_at > 0' : 'deleted_at = 0');
    switch (filter.collection) {
      case NoteCollection.pinned:
        conditions.add('pinned_at > 0');
      case NoteCollection.local:
        conditions.add('source = 0');
      case NoteCollection.trash:
        break;
      case NoteCollection.conflicts:
        conditions.add('id IN (SELECT copy_id FROM note_conflicts)');
      case NoteCollection.xiaomi:
        conditions.add('source = 1');
        if (filter.folderId != null) {
          conditions.add('folder_id = ?');
          params.add(filter.folderId);
        }
      case NoteCollection.all:
        break;
    }

    final query = search.trim();
    if (query.runes.length >= 3) {
      conditions.add(
        'rowid IN (SELECT rowid FROM notes_fts WHERE notes_fts MATCH ?)',
      );
      params.add('"${query.replaceAll('"', '""')}"');
    } else if (query.isNotEmpty) {
      // A trigram index cannot represent one or two Chinese characters.
      conditions.add(
        '(instr(lower(title), lower(?)) > 0 OR instr(lower(body), lower(?)) > 0)',
      );
      params.addAll([query, query]);
    }

    final order = isTrash
        ? 'deleted_at DESC'
        : 'pinned_at DESC, modified_at DESC';
    final rows = db.select(
      '''
      SELECT $_summaryColumns FROM notes
      WHERE ${conditions.join(' AND ')}
      ORDER BY $order, id LIMIT ? OFFSET ?
    ''',
      [...params, pageSize + 1, offset],
    );
    return NotesPage(
      rows.take(pageSize).map(_summary).toList(),
      rows.length > pageSize,
    );
  });

  Future<List<TodoItem>> listTodos() => _run(
    (db) => db
        .select(
          'SELECT * FROM todos WHERE pending != ? ORDER BY modified_at DESC, id',
          [TodoPending.delete.index],
        )
        .map(_todo)
        .toList(),
  );

  Future<Note?> read(String id) => _run((db) {
    final rows = db.select('SELECT * FROM notes WHERE id = ?', [id]);
    return rows.isEmpty ? null : _note(rows.first);
  });

  Future<Note> createLocal({
    String? draftId,
    String title = '',
    String body = '',
    String? richText,
    bool sync = false,
  }) => _run((db) {
    final note = Note.local(
      id: draftId,
      title: title,
      body: body,
      richText: richText,
    );
    var saved = note;
    _transaction(db, () {
      _insert(db, [note]);
      if (sync) saved = _queueUpload(db, note.summary.id);
    });
    return saved;
  });

  Future<Note> saveLocal(
    String id,
    String title,
    String body, {
    String? richText,
    String? expectedCloudTag,
    int? expectedCloudRevision,
  }) => _run((db) {
    final rows = db.select(
      '''
      UPDATE notes SET title = ?, body = ?, preview = ?, modified_at = ?, rich_text = ?,
        cloud_revision = cloud_revision + 1,
        cloud_pending = CASE WHEN source = 1 AND cloud_id IS NOT NULL THEN 1 ELSE cloud_pending END
      WHERE id = ? AND deleted_at = 0 AND (source = 0 OR (cloud_format IN ('mdNote', 'note') AND omitted_content = 0
        AND (cloud_tag IS ? OR cloud_revision = ?)))
      RETURNING *
    ''',
      [
        title,
        body,
        notePreview(body),
        DateTime.now().millisecondsSinceEpoch,
        richText,
        id,
        expectedCloudTag,
        expectedCloudRevision,
      ],
    );
    if (rows.isEmpty &&
        (expectedCloudTag != null || expectedCloudRevision != null)) {
      final copy = Note.local(
        title: '$title（冲突副本）',
        body: body,
        richText: richText,
      );
      _insert(db, [copy]);
      final remote = db.select(
        'SELECT * FROM notes WHERE id = ? AND source = 1',
        [id],
      ).firstOrNull;
      _recordConflict(
        db,
        copy.summary.id,
        id,
        remote?['cloud_tag'] as String?,
        remote?['title'] as String?,
        remote?['body'] as String?,
        remote?['rich_text'] as String?,
      );
      return copy;
    }
    if (rows.isEmpty) throw StateError('Local note is no longer editable');
    return _note(rows.first);
  });

  Future<Note?> setPinned(String id, bool pinned) => _run((db) {
    final rows = db.select(
      '''
      UPDATE notes SET pinned_at = ? WHERE id = ? AND source = 0 AND deleted_at = 0
      RETURNING *
    ''',
      [pinned ? DateTime.now().millisecondsSinceEpoch : 0, id],
    );
    return rows.isEmpty ? null : _note(rows.first);
  });

  Future<void> setTrashed(String id, bool trashed) => _run((db) {
    db.execute('UPDATE notes SET deleted_at = ? WHERE id = ? AND source = 0', [
      trashed ? DateTime.now().millisecondsSinceEpoch : 0,
      id,
    ]);
  });

  Future<CloudLibrary> cloudLibrary() => _run((db) {
    final state = db.select(
      'SELECT imported_at, account_key FROM cloud_state WHERE id = 1',
    );
    final folders = db.select(
      'SELECT id, name FROM cloud_folders ORDER BY name, id',
    );
    return CloudLibrary(
      connected: state.firstOrNull?['account_key'] != null,
      importedAt: state.isEmpty
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              state.first['imported_at'] as int,
            ),
      folders: folders
          .map((row) => NoteFolder(row['id'] as String, row['name'] as String))
          .toList(),
    );
  });

  Future<void> replaceCloud({
    required List<Note> notes,
    required List<NoteFolder> folders,
  }) => _run((db) {
    _transaction(db, () {
      _deleteCloud(db);
      _insert(db, notes);
      final statement = db.prepare(
        'INSERT INTO cloud_folders (id, name) VALUES (?, ?)',
      );
      try {
        for (final folder in folders) {
          statement.execute([folder.id, folder.name]);
        }
      } finally {
        statement.close();
      }
      db.execute('INSERT INTO cloud_state (id, imported_at) VALUES (1, ?)', [
        DateTime.now().millisecondsSinceEpoch,
      ]);
    });
  });

  Future<void> clearCloud() => _run(
    (db) => _transaction(db, () {
      db.execute(
        '''UPDATE notes SET source = 0, cloud_id = NULL, cloud_tag = NULL,
          cloud_format = NULL, cloud_extra = NULL, cloud_pending = 0, upload_key = NULL,
          upload_revision = NULL, folder_id = NULL
          WHERE source = 1 AND cloud_pending != 0''',
      );
      db.execute('DELETE FROM note_conflicts');
      _detachTodos(db);
      _deleteCloud(db);
    }),
  );

  Future<NoteConflict?> conflictFor(String id) => _run((db) {
    final row = db.select('SELECT * FROM note_conflicts WHERE copy_id = ?', [
      id,
    ]).firstOrNull;
    if (row == null) return null;
    return NoteConflict(
      copyId: id,
      remoteId: row['remote_id'] as String,
      cloudTag: row['cloud_tag'] as String?,
      cloudTitle: row['cloud_title'] as String?,
      cloudBody: row['cloud_body'] as String?,
      cloudRich: row['cloud_rich'] as String?,
    );
  });

  Future<CloudCacheState> syncCache() => _run((db) {
    final state = db.select('SELECT account_key FROM cloud_state WHERE id = 1');
    final account = state.firstOrNull?['account_key'] as String?;
    final decoder = db.select('SELECT value FROM preferences WHERE key = ?', [
      _cloudTextVersionKey,
    ]);
    if (decoder.firstOrNull?['value'] != _cloudTextVersion) {
      return CloudCacheState(account, const {});
    }
    final rows = db.select(
      'SELECT cloud_id, cloud_tag FROM notes WHERE cloud_id IS NOT NULL AND cloud_tag IS NOT NULL',
    );
    return CloudCacheState(account, {
      for (final row in rows)
        row['cloud_id'] as String: row['cloud_tag'] as String,
    });
  });

  Future<String?> preference(String key) => _run((db) {
    final rows = db.select('SELECT value FROM preferences WHERE key = ?', [
      key,
    ]);
    return rows.isEmpty ? null : rows.first['value'] as String;
  });

  Future<void> savePreference(String key, String value) => _run(
    (db) => db.execute(
      'INSERT INTO preferences (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      [key, value],
    ),
  );

  Future<T> _run<T>(T Function(Database db) operation) {
    final dbPath = path;
    return Isolate.run(
      () => _withDatabase(dbPath, operation),
      debugName: '$appDisplayName SQLite',
    );
  }
}

T _withDatabase<T>(String path, T Function(Database db) operation) {
  final db = sqlite3.open(path);
  try {
    db.execute('PRAGMA busy_timeout = 4000');
    return operation(db);
  } finally {
    db.close();
  }
}

void _transaction(Database db, void Function() operation) {
  db.execute('BEGIN IMMEDIATE');
  try {
    operation();
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  }
}

NoteSummary _summary(Row row) => NoteSummary(
  id: row['id'] as String,
  source: NoteSource.values[row['source'] as int],
  title: row['title'] as String,
  preview: row['preview'] as String,
  createdAt: row['created_at'] as int,
  modifiedAt: row['modified_at'] as int,
  folderId: row['folder_id'] as String?,
  pinnedAt: row['pinned_at'] as int,
  deletedAt: row['deleted_at'] as int,
);

Note _note(Row row) => Note(
  summary: _summary(row),
  body: row['body'] as String,
  richText: row['rich_text'] as String?,
  cloud: row['source'] == 1
      ? CloudLink(
          id: row['cloud_id'] as String?,
          tag: row['cloud_tag'] as String?,
          format: row['cloud_format'] as String?,
          extraInfo: row['cloud_extra'] as String?,
          pending: CloudPending.values[row['cloud_pending'] as int],
          revision: row['cloud_revision'] as int,
          uploadKey: row['upload_key'] as String?,
        )
      : null,
  hasOmittedContent: row['omitted_content'] == 1,
);

void _insert(Database db, List<Note> notes) {
  final statement = db.prepare('''
    INSERT INTO notes (
      id, source, title, body, preview, created_at, modified_at,
      folder_id, pinned_at, deleted_at, omitted_content, rich_text,
      cloud_id, cloud_tag, cloud_format, cloud_extra, upload_key
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  ''');
  try {
    for (final note in notes) {
      final summary = note.summary;
      statement.execute([
        summary.id,
        summary.source.index,
        summary.title,
        note.body,
        summary.preview,
        summary.createdAt,
        summary.modifiedAt,
        summary.folderId,
        summary.pinnedAt,
        summary.deletedAt,
        note.hasOmittedContent ? 1 : 0,
        note.richText,
        note.cloud?.id,
        note.cloud?.tag,
        note.cloud?.format,
        note.cloud?.extraInfo,
        note.cloud?.uploadKey,
      ]);
    }
  } finally {
    statement.close();
  }
}

void _deleteCloud(Database db) => db.execute('''
  DELETE FROM notes WHERE source = 1;
  DELETE FROM cloud_folders;
  DELETE FROM cloud_state;
''');
