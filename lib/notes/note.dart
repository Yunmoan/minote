import 'dart:math';

enum NoteSource { local, xiaomi }

enum CloudPending { clean, edit, create, confirmCreate, trash }

class CloudLink {
  const CloudLink({
    this.id,
    this.tag,
    this.format,
    this.extraInfo,
    this.pending = CloudPending.clean,
    this.revision = 0,
    this.uploadKey,
  });

  final String? id, tag, format, extraInfo, uploadKey;
  final CloudPending pending;
  final int revision;
  bool get writable => format == 'mdNote' || format == 'note';
}

enum NoteCollection { all, pinned, local, xiaomi, trash, conflicts }

class NoteFilter {
  const NoteFilter(this.collection, {this.folderId});

  final NoteCollection collection;
  final String? folderId;

  @override
  bool operator ==(Object other) =>
      other is NoteFilter &&
      other.collection == collection &&
      other.folderId == folderId;

  @override
  int get hashCode => Object.hash(collection, folderId);
}

class NoteFolder {
  const NoteFolder(this.id, this.name);

  final String id;
  final String name;
}

class NoteSummary {
  const NoteSummary({
    required this.id,
    required this.source,
    required this.title,
    required this.preview,
    required this.createdAt,
    required this.modifiedAt,
    this.folderId,
    this.pinnedAt = 0,
    this.deletedAt = 0,
  });

  final String id;
  final NoteSource source;
  final String title;
  final String preview;
  final int createdAt;
  final int modifiedAt;
  final String? folderId;
  final int pinnedAt;
  final int deletedAt;

  bool get isLocal => source == NoteSource.local;
  bool get isPinned => pinnedAt > 0;
  bool get isDeleted => deletedAt > 0;
  String get displayTitle => title.trim().isEmpty ? '无标题' : title.trim();
}

class Note {
  const Note({
    required this.summary,
    required this.body,
    this.richText,
    this.cloud,
    this.hasOmittedContent = false,
  });

  factory Note.local({
    String? id,
    String title = '',
    String body = '',
    String? richText,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return Note(
      summary: NoteSummary(
        id: id ?? newLocalId(),
        source: NoteSource.local,
        title: title,
        preview: notePreview(body),
        createdAt: now,
        modifiedAt: now,
      ),
      body: body,
      richText: richText,
    );
  }

  final NoteSummary summary;
  final String body;
  final String? richText;
  final CloudLink? cloud;
  final bool hasOmittedContent;

  bool get editable =>
      !summary.isDeleted &&
      (summary.isLocal || (cloud?.writable == true && !hasOmittedContent));
}

String newLocalId() {
  final random = Random.secure();
  final suffix = List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return 'local:$suffix';
}

class NotesPage {
  const NotesPage(this.items, this.hasMore);

  final List<NoteSummary> items;
  final bool hasMore;
}

class CloudLibrary {
  const CloudLibrary({
    required this.folders,
    this.importedAt,
    this.connected = false,
  });

  final List<NoteFolder> folders;
  final DateTime? importedAt;
  final bool connected;
}

String notePreview(String body) =>
    String.fromCharCodes(body.trimLeft().runes.take(220))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trimRight();
