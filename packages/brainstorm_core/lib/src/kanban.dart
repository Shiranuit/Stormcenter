/// A column of a Kanban board: an ordered list of artifact ids.
class KanbanColumn {
  KanbanColumn({required this.id, required this.title, List<String>? cards})
    : cards = cards ?? [];

  final String id;
  String title;
  final List<String> cards;

  factory KanbanColumn.fromJson(Map<String, Object?> json) => KanbanColumn(
    id: json['id'] as String,
    title: json['title'] as String? ?? '',
    cards: [for (final c in (json['cards'] as List? ?? const [])) '$c'],
  );

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'cards': cards};
}

/// Payload of a `kanban` artifact (`boards/<id>.kanban.json`): columns of
/// cards, each card a reference to an artifact. An artifact appears at
/// most once per Kanban.
class Kanban {
  Kanban({List<KanbanColumn>? columns}) : columns = columns ?? [];

  static const formatVersion = 1;
  static const defaultColumns = ['Now', 'Next', 'Later'];

  final List<KanbanColumn> columns;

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

  factory Kanban.fromJson(Map<String, Object?> json) => Kanban(
    columns: [
      for (final c in (json['columns'] as List? ?? const []))
        KanbanColumn.fromJson((c as Map).cast()),
    ],
  );

  Map<String, Object?> toJson() => {
    'version': formatVersion,
    'columns': [for (final c in columns) c.toJson()],
  };
}
