part of 'note_store.dart';

extension NotebookTodos on NoteStore {
  Future<List<TodoItem>> listTodos() => _run(
    (db) => db
        .select(
          'SELECT * FROM todos WHERE pending != ? ORDER BY modified_at DESC, id',
          [TodoPending.delete.index],
        )
        .map(_todo)
        .toList(),
  );

  Future<TodoItem> createTodo(TodoText text, {bool sync = false}) => _run((db) {
    final id = newLocalId();
    return _todo(
      db.select(
        'INSERT INTO todos (id, content, modified_at, pending) VALUES (?, ?, ?, ?) RETURNING *',
        [
          id,
          _encodeTodo(text),
          DateTime.now().millisecondsSinceEpoch,
          sync ? TodoPending.create.index : TodoPending.clean.index,
        ],
      ).single,
    );
  });

  Future<TodoItem?> saveTodo(TodoItem item, TodoText text) => _run((db) {
    final rows = db.select(
      '''UPDATE todos SET content = ?, modified_at = ?, revision = revision + 1,
          pending = CASE WHEN remote_id IS NOT NULL THEN ? ELSE pending END
          WHERE id = ? AND revision = ? AND read_only = 0 AND pending NOT IN (?, ?)
          RETURNING *''',
      [
        _encodeTodo(text),
        DateTime.now().millisecondsSinceEpoch,
        TodoPending.edit.index,
        item.id,
        item.revision,
        TodoPending.conflict.index,
        TodoPending.delete.index,
      ],
    );
    return rows.isEmpty ? null : _todo(rows.single);
  });

  Future<bool> removeTodo(TodoItem item) => _run((db) {
    if (item.readOnly ||
        item.pending == TodoPending.conflict ||
        item.pending == TodoPending.confirmingCreate) {
      return false;
    }
    if (item.remoteId == null) {
      db.execute('DELETE FROM todos WHERE id = ? AND revision = ?', [
        item.id,
        item.revision,
      ]);
    } else {
      db.execute(
        'UPDATE todos SET pending = ?, revision = revision + 1 WHERE id = ? AND revision = ?',
        [TodoPending.delete.index, item.id, item.revision],
      );
    }
    return db.updatedRows == 1;
  });

  Future<List<TodoItem>> pendingTodos() => _run(
    (db) => db
        .select(
          'SELECT * FROM todos WHERE pending BETWEEN ? AND ? ORDER BY modified_at, id',
          [TodoPending.create.index, TodoPending.delete.index],
        )
        .map(_todo)
        .toList(),
  );

  Future<int> mergeTodos(String account, Map<String, TodoRemote> records) =>
      _run((db) {
        var conflicts = 0;
        _transaction(db, () {
          _requireTodoAccount(db, account);
          final rows = db.select(
            'SELECT * FROM todos WHERE remote_id IS NOT NULL OR client_id IS NOT NULL',
          );
          final known = <String>{};
          final byClient = {
            for (final remote in records.values)
              if (remote.clientId case final id? when remote.text != null)
                id: remote,
          };
          for (final row in rows) {
            final current = _todo(row);
            final linked = current.remoteId;
            if (linked == null) {
              final remote = byClient[current.clientId];
              if (remote != null &&
                  row['sent_content'] == _encodeTodo(remote.text!)) {
                _acknowledgeTodo(
                  db,
                  current.id,
                  remote,
                  row['sent_revision'] as int,
                );
                known.add(remote.id);
              }
              continue;
            }
            known.add(linked);
            final remote = records[linked];
            if (remote?.text != null && remote!.eTag == current.eTag) continue;
            if (current.pending == TodoPending.clean) {
              _replaceTodo(db, current.id, remote);
              continue;
            }
            if (current.pending == TodoPending.delete && remote?.text == null) {
              _replaceTodo(db, current.id, null);
              continue;
            }
            final tag = remote?.text == null ? null : remote!.eTag;
            if (current.pending != TodoPending.conflict ||
                current.serverETag != tag) {
              db.execute(
                '''UPDATE todos SET pending = ?, conflict_content = ?, conflict_etag = ?,
                    reminder_at = ?, read_only = ?, revision = revision + 1 WHERE id = ?''',
                [
                  TodoPending.conflict.index,
                  remote?.text == null ? null : _encodeTodo(remote!.text!),
                  tag,
                  remote?.reminderAt ?? 0,
                  remote?.readOnly == true ? 1 : 0,
                  current.id,
                ],
              );
              conflicts++;
            }
          }
          for (final remote in records.values) {
            if (known.contains(remote.id) || remote.text == null) continue;
            db.execute(
              '''INSERT INTO todos (id, remote_id, etag, content, modified_at, reminder_at, read_only)
                 VALUES (?, ?, ?, ?, ?, ?, ?)''',
              [
                'xiaomi-todo:${remote.id}',
                remote.id,
                remote.eTag,
                _encodeTodo(remote.text!),
                remote.modifiedAt,
                remote.reminderAt,
                remote.readOnly ? 1 : 0,
              ],
            );
          }
        });
        return conflicts;
      });

  Future<bool> beginTodoCreate(TodoItem item, int clientId) => _run((db) {
    db.execute(
      '''UPDATE todos SET pending = ?, client_id = ?, sent_revision = revision, sent_content = content
          WHERE id = ? AND revision = ? AND pending = ?''',
      [
        TodoPending.confirmingCreate.index,
        clientId,
        item.id,
        item.revision,
        TodoPending.create.index,
      ],
    );
    return db.updatedRows == 1;
  });

  Future<void> retryTodoCreate(String id) => _run(
    (db) => db.execute(
      '''UPDATE todos SET pending = ?, sent_revision = NULL, sent_content = NULL, client_id = NULL
        WHERE id = ? AND pending = ?''',
      [TodoPending.create.index, id, TodoPending.confirmingCreate.index],
    ),
  );

  Future<void> acceptTodo(TodoItem item, TodoRemote remote) =>
      _run((db) => _acknowledgeTodo(db, item.id, remote, item.revision));

  Future<void> acceptTodoDeletion(String id) => _run(
    (db) => db.execute('DELETE FROM todos WHERE id = ? AND pending = ?', [
      id,
      TodoPending.delete.index,
    ]),
  );

  Future<bool> resolveTodo(TodoItem item, ConflictResolution choice) =>
      _run((db) {
        var resolved = false;
        _transaction(db, () {
          final row = db.select('SELECT * FROM todos WHERE id = ?', [
            item.id,
          ]).firstOrNull;
          if (row == null ||
              row['revision'] != item.revision ||
              row['pending'] != TodoPending.conflict.index) {
            return;
          }
          final tag = row['conflict_etag'] as String?;
          if (choice == ConflictResolution.useLocal) {
            if (tag == null || row['read_only'] != 0) return;
            db.execute(
              '''UPDATE todos SET etag = ?, pending = ?, conflict_content = NULL, conflict_etag = NULL,
                  revision = revision + 1 WHERE id = ?''',
              [tag, TodoPending.edit.index, item.id],
            );
          } else {
            if (choice == ConflictResolution.keepBoth) {
              db.execute(
                'INSERT INTO todos (id, content, modified_at) VALUES (?, ?, ?)',
                [
                  newLocalId(),
                  row['content'],
                  DateTime.now().millisecondsSinceEpoch,
                ],
              );
            }
            if (tag == null) {
              _replaceTodo(db, item.id, null);
            } else {
              db.execute(
                '''UPDATE todos SET etag = ?, content = conflict_content, pending = 0,
                    conflict_content = NULL, conflict_etag = NULL, revision = revision + 1 WHERE id = ?''',
                [tag, item.id],
              );
            }
          }
          resolved = true;
        });
        return resolved;
      });
}

TodoItem _todo(Row row) => TodoItem(
  id: row['id'] as String,
  remoteId: row['remote_id'] as String?,
  eTag: row['etag'] as String?,
  clientId: row['client_id'] as int?,
  text: _decodeTodo(row['content'] as String),
  modifiedAt: row['modified_at'] as int,
  revision: row['revision'] as int,
  reminderAt: row['reminder_at'] as int,
  readOnly: row['read_only'] == 1,
  pending: TodoPending.values[row['pending'] as int],
  serverText: row['conflict_content'] == null
      ? null
      : _decodeTodo(row['conflict_content'] as String),
  serverETag: row['conflict_etag'] as String?,
);

TodoText _decodeTodo(String content) =>
    TodoText.fromJson(jsonDecode(content) as Map<String, Object?>);

String _encodeTodo(TodoText text) => jsonEncode(text.toJson());

void _requireTodoAccount(Database db, String account) {
  final row = db
      .select('SELECT account_key FROM cloud_state WHERE id = 1')
      .firstOrNull;
  if (row?['account_key'] != account) throw StateError('Todo account mismatch');
}

void _replaceTodo(Database db, String id, TodoRemote? remote) {
  if (remote?.text == null) {
    db.execute('DELETE FROM todos WHERE id = ?', [id]);
    return;
  }
  db.execute(
    '''UPDATE todos SET etag = ?, content = ?, modified_at = ?, reminder_at = ?, read_only = ?,
        revision = revision + 1 WHERE id = ?''',
    [
      remote!.eTag,
      _encodeTodo(remote.text!),
      remote.modifiedAt,
      remote.reminderAt,
      remote.readOnly ? 1 : 0,
      id,
    ],
  );
}

void _acknowledgeTodo(Database db, String id, TodoRemote remote, int revision) {
  db.execute(
    '''UPDATE todos SET remote_id = ?, etag = ?, reminder_at = ?, read_only = ?,
        pending = CASE WHEN pending = ? THEN ? WHEN revision = ? THEN 0 ELSE ? END,
        sent_revision = NULL, sent_content = NULL, client_id = NULL
        WHERE id = ?''',
    [
      remote.id,
      remote.eTag,
      remote.reminderAt,
      remote.readOnly ? 1 : 0,
      TodoPending.delete.index,
      TodoPending.delete.index,
      revision,
      TodoPending.edit.index,
      id,
    ],
  );
}

void _detachTodos(Database db) {
  db.execute('DELETE FROM todos WHERE remote_id IS NOT NULL AND pending = 0');
  db.execute('''UPDATE todos SET remote_id = NULL, etag = NULL, pending = 0, sent_revision = NULL,
        sent_content = NULL, client_id = NULL, conflict_content = NULL, conflict_etag = NULL,
        revision = revision + 1, reminder_at = 0, read_only = 0
        WHERE pending != 0''');
}
