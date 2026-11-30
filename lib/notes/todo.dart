enum TodoPending { clean, create, confirmingCreate, edit, delete, conflict }

typedef TodoStep = ({String text, bool done});

class TodoText {
  const TodoText({
    required this.title,
    this.steps = const [],
    this.completedAt = 0,
  });

  factory TodoText.fromJson(Map<String, Object?> json) => TodoText(
    title: json['title'] as String,
    steps: [
      for (final step in json['steps'] as List)
        (text: step['text'] as String, done: step['done'] == true),
    ],
    completedAt: json['completedAt'] as int,
  );

  final String title;
  final List<TodoStep> steps;
  final int completedAt;
  bool get done => completedAt > 0;

  Map<String, Object?> toJson() => {
    'title': title,
    'completedAt': completedAt,
    'steps': [
      for (final step in steps) {'text': step.text, 'done': step.done},
    ],
  };

  TodoText complete(bool done, int timestamp) => TodoText(
    title: title,
    completedAt: done ? timestamp : 0,
    steps: [for (final step in steps) (text: step.text, done: done)],
  );

  TodoText toggleStep(int index, int timestamp) {
    final changed = [
      for (var i = 0; i < steps.length; i++)
        i == index ? (text: steps[i].text, done: !steps[i].done) : steps[i],
    ];
    final done = changed.every((step) => step.done);
    return TodoText(
      title: title,
      steps: changed,
      completedAt: done ? (this.done ? completedAt : timestamp) : 0,
    );
  }

  String get markdown => [
    if (done) '已完成' else '未完成',
    title,
    for (final step in steps) '- [${step.done ? 'x' : ' '}] ${step.text}',
  ].join('\n');
}

class TodoRemote {
  const TodoRemote({
    required this.id,
    required this.eTag,
    required this.record,
    this.text,
    this.clientId,
    this.modifiedAt = 0,
    this.reminderAt = 0,
    this.readOnly = false,
  });

  final String id, eTag;
  final Map<String, Object?> record;
  final TodoText? text;
  final int? clientId;
  final int modifiedAt, reminderAt;
  final bool readOnly;
}

class TodoItem {
  const TodoItem({
    required this.id,
    required this.text,
    required this.modifiedAt,
    required this.pending,
    required this.revision,
    this.remoteId,
    this.eTag,
    this.clientId,
    this.serverText,
    this.serverETag,
    this.reminderAt = 0,
    this.readOnly = false,
  });

  final String id;
  final TodoText text;
  final int modifiedAt, revision, reminderAt;
  final String? remoteId, eTag, serverETag;
  final int? clientId;
  final TodoText? serverText;
  final TodoPending pending;
  final bool readOnly;

  bool get isCloud => remoteId != null || pending != TodoPending.clean;
}
