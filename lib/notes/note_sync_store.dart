part of 'note_store.dart';

const _cloudTextVersionKey = 'cloud_text_version';
const _cloudTextVersion = '1';

class CloudCacheState {
  const CloudCacheState(this.accountKey, this.tags);

  final String? accountKey;
  final Map<String, String> tags;
}

enum ConflictResolution { keepBoth, useLocal, useCloud }

class NoteConflict {
  const NoteConflict({
    required this.copyId,
    required this.remoteId,
    this.cloudTag,
    this.cloudTitle,
    this.cloudBody,
    this.cloudRich,
  });

  final String copyId, remoteId;
  final String? cloudTag, cloudTitle, cloudBody, cloudRich;
}

extension NoteCloudSyncStore on NoteStore {
  Future<bool> resolveConflict(String id, ConflictResolution resolution) =>
      _run((db) {
        var resolved = false;
        _transaction(db, () {
          final record = db.select(
            'SELECT * FROM note_conflicts WHERE copy_id = ?',
            [id],
          ).firstOrNull;
          final copy = db.select(
            'SELECT * FROM notes WHERE id = ? AND source = 0',
            [id],
          ).firstOrNull;
          if (record == null || copy == null) return;
          if (resolution == ConflictResolution.useLocal) {
            final account = db
                .select('SELECT account_key FROM cloud_state WHERE id = 1')
                .firstOrNull;
            if (account?['account_key'] == null ||
                account?['account_key'] != record['account_key']) {
              return;
            }
            final remote = db.select(
              'SELECT * FROM notes WHERE id = ? AND source = 1',
              [record['remote_id']],
            ).firstOrNull;
            if (remote == null || remote['cloud_tag'] != record['cloud_tag']) {
              _recordConflict(
                db,
                id,
                record['remote_id'] as String,
                remote?['cloud_tag'] as String?,
                remote?['title'] as String?,
                remote?['body'] as String?,
                remote?['rich_text'] as String?,
              );
              return;
            }
            if (!const {'mdNote', 'note'}.contains(remote['cloud_format']) ||
                remote['cloud_pending'] != 0) {
              return;
            }
            final title = (copy['title'] as String).replaceFirst(
              RegExp(r'（冲突副本）$'),
              '',
            );
            db.execute(
              '''UPDATE notes SET title = ?, body = ?, preview = ?, rich_text = ?, modified_at = ?,
          cloud_pending = 1, cloud_revision = cloud_revision + 1 WHERE id = ?''',
              [
                title,
                copy['body'],
                copy['preview'],
                copy['rich_text'],
                DateTime.now().millisecondsSinceEpoch,
                remote['id'],
              ],
            );
          }
          if (resolution != ConflictResolution.keepBoth) {
            db.execute('UPDATE notes SET deleted_at = ? WHERE id = ?', [
              DateTime.now().millisecondsSinceEpoch,
              id,
            ]);
          }
          db.execute('DELETE FROM note_conflicts WHERE copy_id = ?', [id]);
          resolved = true;
        });
        return resolved;
      });
  Future<Note> queueUpload(String id) => _run((db) => _queueUpload(db, id));

  Future<void> queueCloudTrash(String id) => _run((db) {
    db.execute(
      '''UPDATE notes SET deleted_at = ?, cloud_pending = 4, cloud_revision = cloud_revision + 1
      WHERE id = ? AND cloud_id IS NOT NULL AND cloud_format IN ('mdNote', 'note') AND deleted_at = 0''',
      [DateTime.now().millisecondsSinceEpoch, id],
    );
  });

  Future<List<Note>> pendingCloud() => _run(
    (db) => db
        .select(
          'SELECT * FROM notes WHERE source = 1 AND cloud_pending != 0 ORDER BY modified_at, id',
        )
        .map(_note)
        .toList(),
  );

  Future<int> mergeCloud({
    required String accountKey,
    required Set<String> cloudIds,
    required List<Note> changed,
    required List<NoteFolder> folders,
  }) => _run((db) {
    var conflicts = 0;
    _transaction(db, () {
      final account = db.select(
        'SELECT account_key FROM cloud_state WHERE id = 1',
      );
      final existingKey = account.isEmpty
          ? null
          : account.first['account_key'] as String?;
      if (existingKey != null && existingKey != accountKey) {
        throw StateError('Cloud account mismatch');
      }

      final byCloudId = {
        for (final row in db.select(
          'SELECT * FROM notes WHERE source = 1 AND cloud_id IS NOT NULL',
        ))
          row['cloud_id'] as String: row,
      };
      final unlinked = {
        for (final row in db.select(
          'SELECT * FROM notes WHERE source = 1 AND cloud_id IS NULL AND cloud_pending = 3',
        ))
          if (row['upload_key'] case final String key) key: row,
      };
      for (final row in byCloudId.values) {
        if (cloudIds.contains(row['cloud_id'])) continue;
        final pending = CloudPending.values[row['cloud_pending'] as int];
        if (pending == CloudPending.trash) {
          _finishTrash(db, row['id'] as String);
          continue;
        }
        if (pending == CloudPending.edit) {
          _conflictCopy(db, row);
          conflicts++;
        }
        db.execute('DELETE FROM notes WHERE id = ?', [row['id']]);
      }

      for (final note in changed) {
        final link = note.cloud!;
        final prior = byCloudId[link.id];
        final acknowledged = prior == null ? unlinked[link.uploadKey] : null;
        if (acknowledged != null) {
          _acknowledgeNote(
            db,
            acknowledged['id'] as String,
            link,
            acknowledged['upload_revision'] as int? ?? -1,
          );
          continue;
        }
        if (prior == null) {
          _insert(db, [note]);
          continue;
        }
        final pending = CloudPending.values[prior['cloud_pending'] as int];
        if (pending == CloudPending.edit && prior['cloud_tag'] != link.tag) {
          _conflictCopy(db, prior, remote: note);
          conflicts++;
        } else if (pending == CloudPending.edit ||
            (pending == CloudPending.trash && prior['cloud_tag'] == link.tag)) {
          continue;
        } else if (pending == CloudPending.trash) {
          _conflictCopy(db, prior, remote: note);
          conflicts++;
        }
        _replaceRemote(db, prior['id'] as String, note);
      }
      db.execute('DELETE FROM cloud_folders');
      final folderInsert = db.prepare(
        'INSERT INTO cloud_folders (id, name) VALUES (?, ?)',
      );
      try {
        for (final folder in folders) {
          folderInsert.execute([folder.id, folder.name]);
        }
      } finally {
        folderInsert.close();
      }
      db.execute(
        '''INSERT INTO cloud_state (id, imported_at, account_key) VALUES (1, ?, ?)
            ON CONFLICT(id) DO UPDATE SET imported_at = excluded.imported_at, account_key = excluded.account_key''',
        [DateTime.now().millisecondsSinceEpoch, accountKey],
      );
      db.execute(
        'INSERT OR REPLACE INTO preferences (key, value) VALUES (?, ?)',
        [_cloudTextVersionKey, _cloudTextVersion],
      );
    });
    return conflicts;
  });

  Future<bool> beginCreate(String id, int revision) => _run((db) {
    db.execute(
      '''UPDATE notes SET cloud_pending = 3, upload_revision = cloud_revision
      WHERE id = ? AND cloud_pending = 2 AND cloud_revision = ?''',
      [id, revision],
    );
    return db.updatedRows > 0;
  });

  Future<void> acknowledge(String id, CloudLink link, int revision) =>
      _run((db) => _acknowledgeNote(db, id, link, revision));

  Future<void> confirmTrash(String id) => _run((db) => _finishTrash(db, id));
}

Note _queueUpload(Database db, String id) {
  final rows = db.select(
    '''UPDATE notes SET source = 1, cloud_format = 'mdNote', cloud_pending = 2, upload_key = id
    WHERE id = ? AND source = 0 AND deleted_at = 0 RETURNING *''',
    [id],
  );
  if (rows.isEmpty) throw StateError('The note is not available to publish');
  return _note(rows.first);
}

void _conflictCopy(Database db, Row row, {Note? remote}) {
  final copy = Note.local(
    title: '${row['title']}（冲突副本）',
    body: row['body'] as String,
    richText: row['rich_text'] as String?,
  );
  _insert(db, [copy]);
  _recordConflict(
    db,
    copy.summary.id,
    row['id'] as String,
    remote?.cloud?.tag,
    remote?.summary.title,
    remote?.body,
    remote?.richText,
  );
}

void _recordConflict(
  Database db,
  String copyId,
  String remoteId,
  String? tag,
  String? title,
  String? body,
  String? rich,
) {
  final state = db
      .select('SELECT account_key FROM cloud_state WHERE id = 1')
      .firstOrNull;
  db.execute(
    '''INSERT INTO note_conflicts (copy_id, remote_id, cloud_tag, account_key, cloud_title, cloud_body, cloud_rich)
    VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT(copy_id) DO UPDATE SET cloud_tag = excluded.cloud_tag,
    cloud_title = excluded.cloud_title, cloud_body = excluded.cloud_body, cloud_rich = excluded.cloud_rich''',
    [copyId, remoteId, tag, state?['account_key'], title, body, rich],
  );
}

void _acknowledgeNote(Database db, String id, CloudLink link, int revision) {
  db.execute(
    '''UPDATE notes SET cloud_id = ?, cloud_tag = ?, cloud_format = ?, cloud_extra = ?,
    upload_revision = NULL, cloud_pending = CASE WHEN cloud_pending = 4 THEN 4 WHEN cloud_revision = ? THEN 0 ELSE 1 END
    WHERE id = ? AND source = 1''',
    [link.id, link.tag, link.format, link.extraInfo, revision, id],
  );
}

void _finishTrash(Database db, String id) => db.execute(
  '''UPDATE notes SET source = 0,
  cloud_id = NULL, cloud_tag = NULL, cloud_format = NULL, cloud_extra = NULL, cloud_pending = 0, upload_key = NULL
  WHERE id = ? AND cloud_pending = 4''',
  [id],
);

void _replaceRemote(Database db, String id, Note note) {
  final summary = note.summary;
  final link = note.cloud!;
  db.execute(
    '''UPDATE notes SET title = ?, body = ?, preview = ?, modified_at = ?, folder_id = ?,
    pinned_at = ?, omitted_content = ?, rich_text = ?, cloud_id = ?, cloud_tag = ?, cloud_format = ?,
    cloud_extra = ?, cloud_pending = 0, deleted_at = 0, cloud_revision = cloud_revision + 1 WHERE id = ?''',
    [
      summary.title,
      note.body,
      summary.preview,
      summary.modifiedAt,
      summary.folderId,
      summary.pinnedAt,
      note.hasOmittedContent ? 1 : 0,
      note.richText,
      link.id,
      link.tag,
      link.format,
      link.extraInfo,
      id,
    ],
  );
}
