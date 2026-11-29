import 'dart:math';

enum NoteSource { local, xiaomi }

enum NoteCollection { all, pinned, local, xiaomi, trash }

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
    this.hasOmittedContent = false,
  });

  factory Note.local({String title = '', String body = '', String? richText}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final random = Random.secure();
    final suffix = List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return Note(
      summary: NoteSummary(
        id: 'local:$suffix',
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
  final bool hasOmittedContent;
}

class NotesPage {
  const NotesPage(this.items, this.hasMore);

  final List<NoteSummary> items;
  final bool hasMore;
}

class CloudLibrary {
  const CloudLibrary({required this.folders, this.importedAt});

  final List<NoteFolder> folders;
  final DateTime? importedAt;
}

String notePreview(String body) =>
    String.fromCharCodes(body.trimLeft().runes.take(220))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trimRight();
