/// A column of a Kanban board.
///
/// A **plain** column lists its cards by hand. A **tied** column ([tag] set)
/// shows every document carrying that tag; its [cards] only rank them, and
/// [Project.readKanban] fills in the actual members.
class KanbanColumn {
  KanbanColumn({required this.id, required this.title, this.tag, List<String>? cards})
    : cards = cards ?? [];

  final String id;
  String title;

  /// The tag this column is tied to, or null for a plain column.
  String? tag;

  /// Plain: the cards. Tied: as read, the members in order; as stored, the
  /// ranking.
  final List<String> cards;

  bool get isTied => tag != null;

  factory KanbanColumn.fromJson(Map<String, Object?> json) {
    final tag = json['tag'];
    return KanbanColumn(
      id: json['id'] as String,
      title: json['title'] as String? ?? '',
      tag: tag is String && tag.isNotEmpty ? tag : null,
      cards: [
        for (final c in (json['cards'] as List? ?? json['order'] as List? ?? const [])) '$c',
      ],
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    if (tag != null) ...{'tag': tag, 'order': cards} else 'cards': cards,
  };
}

/// What a Kanban's tied columns draw from: documents in [folder] (at any
/// depth) and/or carrying [tag]. Both null means the whole project.
class KanbanScope {
  const KanbanScope({this.folder, this.tag});
  final String? folder;
  final String? tag;

  bool get isEmpty => folder == null && tag == null;

  factory KanbanScope.fromJson(Object? json) {
    if (json is! Map) return const KanbanScope();
    final folder = json['folder'];
    final tag = json['tag'];
    return KanbanScope(
      folder: folder is String && folder.isNotEmpty ? folder : null,
      tag: tag is String && tag.isNotEmpty ? tag : null,
    );
  }

  Map<String, Object?> toJson() => {'folder': ?folder, 'tag': ?tag};
}

/// One column in [Project.setKanbanColumns]: an existing [id] (or title)
/// keeps its cards; [tag] ties the column to a tag, null leaves it plain.
typedef KanbanColumnSpec = ({String? id, String title, String? tag});

/// How a new Kanban starts.
enum KanbanTemplate {
  /// Now / Next / Later, plain columns: priorities for this board only.
  priority,

  /// Open / Answered / Decided, tied to the built-in tags, scoped to the
  /// folder the Kanban is created in.
  questions,

  /// A single plain column.
  empty,
}

/// Payload of a `kanban` artifact (`boards/<id>.kanban.json`): columns of
/// cards, each card a reference to an artifact. An artifact appears at
/// most once per Kanban.
class Kanban {
  Kanban({List<KanbanColumn>? columns, this.scope = const KanbanScope()})
    : columns = columns ?? [];

  static const formatVersion = 2;
  static const defaultColumns = ['Now', 'Next', 'Later'];

  final List<KanbanColumn> columns;
  KanbanScope scope;

  KanbanColumn? column(String idOrTitle) {
    for (final c in columns) {
      if (c.id == idOrTitle) return c;
    }
    final lower = idOrTitle.trim().toLowerCase();
    for (final c in columns) {
      if (c.title.toLowerCase() == lower) return c;
    }
    return null;
  }

  /// Column holding [artifactId], if any.
  KanbanColumn? columnOf(String artifactId) {
    for (final c in columns) {
      if (c.cards.contains(artifactId)) return c;
    }
    return null;
  }

  /// Tags of the tied columns, left to right.
  List<String> get columnTags => [for (final c in columns) ?c.tag];

  factory Kanban.fromJson(Map<String, Object?> json) => Kanban(
    scope: KanbanScope.fromJson(json['scope']),
    columns: [
      for (final c in (json['columns'] as List? ?? const []))
        KanbanColumn.fromJson((c as Map).cast()),
    ],
  );

  Map<String, Object?> toJson() => {
    'version': formatVersion,
    if (!scope.isEmpty) 'scope': scope.toJson(),
    'columns': [for (final c in columns) c.toJson()],
  };
}
