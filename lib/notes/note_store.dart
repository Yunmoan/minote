import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import 'note.dart';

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
      if (version == 2) return;
      if (version == 1) {
        db.execute(
          'ALTER TABLE notes ADD COLUMN rich_text TEXT; PRAGMA user_version = 2;',
        );
        return;
      }
      if (version != 0) throw StateError('Unsupported notebook schema');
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
        PRAGMA user_version = 2;
      ''');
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
      case NoteCollection.local || NoteCollection.trash:
        conditions.add('source = 0');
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

  Future<Note?> read(String id) => _run((db) {
    final rows = db.select('SELECT * FROM notes WHERE id = ?', [id]);
    return rows.isEmpty ? null : _note(rows.first);
  });

  Future<Note> createLocal({
    String title = '',
    String body = '',
    String? richText,
  }) => _run((db) {
    final note = Note.local(title: title, body: body, richText: richText);
    _insert(db, [note]);
    return note;
  });

  Future<Note> saveLocal(
    String id,
    String title,
    String body, {
    String? richText,
  }) => _run((db) {
    final rows = db.select(
      '''
      UPDATE notes SET title = ?, body = ?, preview = ?, modified_at = ?, rich_text = ?
      WHERE id = ? AND source = 0 AND deleted_at = 0
      RETURNING *
    ''',
      [
        title,
        body,
        notePreview(body),
        DateTime.now().millisecondsSinceEpoch,
        richText,
        id,
      ],
    );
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
    final state = db.select('SELECT imported_at FROM cloud_state WHERE id = 1');
    final folders = db.select(
      'SELECT id, name FROM cloud_folders ORDER BY name, id',
    );
    return CloudLibrary(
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

  Future<void> clearCloud() =>
      _run((db) => _transaction(db, () => _deleteCloud(db)));

  Future<T> _run<T>(T Function(Database db) operation) {
    final dbPath = path;
    return Isolate.run(
      () => _withDatabase(dbPath, operation),
      debugName: 'MiNote SQLite',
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
  hasOmittedContent: row['omitted_content'] == 1,
);

void _insert(Database db, List<Note> notes) {
  final statement = db.prepare('''
    INSERT INTO notes (
      id, source, title, body, preview, created_at, modified_at,
      folder_id, pinned_at, deleted_at, omitted_content, rich_text
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
