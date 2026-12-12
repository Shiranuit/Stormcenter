import 'kanban_view.dart';
import 'model.dart';

/// A column of a Kanban board.
///
/// A **plain** column lists its cards by hand. A **tied** column shows every
/// document carrying a value: a tag ([field] `tags`), a status, a type, or
/// a value of one of the project's fields. Its [cards] only rank them, and
/// [Project.readKanban] fills in the actual members.
class KanbanColumn {
  KanbanColumn({required this.id, required this.title, String? tag, String? field, String? value, List<String>? cards})
    : field = tag != null ? 'tags' : field,
      value = tag ?? value,
      cards = cards ?? [];

  final String id;
  String title;

  /// What the column is tied to: `tags`, `status`, `type` or a field's
  /// key, with [value]; both null for a plain column.
  String? field;
  String? value;

  /// The tag this column is tied to, if it is tied to a tag.
  String? get tag => field == 'tags' ? value : null;
  set tag(String? t) {
    field = t == null ? null : 'tags';
    value = t;
  }

  /// The tie written as in [KanbanColumnSpec]: `combat` for a tag,
  /// `status:open` for anything else.
  String? get tie => field == null ? null : (field == 'tags' ? value : '$field:$value');

  /// Plain: the cards. Tied: as read, the members in order; as stored, the
  /// ranking.
  final List<String> cards;

  bool get isTied => field != null && value != null;

  factory KanbanColumn.fromJson(Map<String, Object?> json) {
    final tag = json['tag'];
    final field = json['field'];
    final value = json['value'];
    return KanbanColumn(
      id: json['id'] as String,
      title: json['title'] as String? ?? '',
      tag: tag is String && tag.isNotEmpty ? tag : null,
      field: field is String && field.isNotEmpty && value != null ? field : null,
      value: field is String && value != null ? '$value' : null,
      cards: [
        for (final c in (json['cards'] as List? ?? json['order'] as List? ?? const [])) '$c',
      ],
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    if (isTied) ...{
      if (field == 'tags') 'tag': value else ...{'field': field, 'value': value},
      'order': cards,
    } else
      'cards': cards,
  };
}

/// What a Kanban's tied columns draw from: documents in [folder] (at any
/// depth), carrying any of [tags], and of any of [types]. All empty means
/// the whole project.
class KanbanScope {
  const KanbanScope({this.folder, this.tags = const [], this.types = const []});
  final String? folder;
  final List<String> tags;
  final List<String> types;

  bool get isEmpty => folder == null && tags.isEmpty && types.isEmpty;

  /// Its type when it has exactly one (a board of one kind: its statuses
  /// are the columns'), else null.
  String? get type => types.length == 1 ? types.single : null;

  /// Whether [a]'s tags and type fit (its folder is checked apart).
  bool fits(Artifact a) => (tags.isEmpty || tags.any(a.hasTag)) && (types.isEmpty || types.contains(a.type));

  KanbanScope copyWith({String? folder, bool clearFolder = false, List<String>? tags, List<String>? types}) => KanbanScope(
    folder: clearFolder ? null : folder ?? this.folder,
    tags: tags ?? this.tags,
    types: types ?? this.types,
  );

  /// `tag` and `type` hold one value, or a list of several.
  factory KanbanScope.fromJson(Object? json) {
    if (json is! Map) return const KanbanScope();
    String? text(Object? v) => v is String && v.isNotEmpty ? v : null;
    List<String> list(Object? v) => [
      if (v is List) ...v.map(text).nonNulls else ?text(v),
    ];
    return KanbanScope(folder: text(json['folder']), tags: list(json['tag']), types: list(json['type']));
  }

  Map<String, Object?> toJson() => {
    'folder': ?folder,
    if (tags.isNotEmpty) 'tag': tags.length == 1 ? tags.single : tags,
    if (types.isNotEmpty) 'type': types.length == 1 ? types.single : types,
  };
}

/// One column in [Project.setKanbanColumns]: an existing [id] (or title)
/// keeps its cards; [tag] ties the column to a tag (`combat`), a status
/// (`status:open`), a type (`type:idea`) or a field's value
/// (`priority:P1`); null leaves it plain.
typedef KanbanColumnSpec = ({String? id, String title, String? tag});

/// How a new Kanban starts.
enum KanbanTemplate {
  /// Now / Next / Later, plain columns: priorities for this board only.
  priority,

  /// Open / Leaning / Answered: questions by status, scoped to the folder
  /// the Kanban is created in.
  questions,

  /// A single plain column.
  empty,
}

/// Payload of a `kanban` artifact (`boards/<id>.kanban.json`): columns of
/// cards, each card a reference to an artifact. An artifact appears at
/// most once per Kanban.
class Kanban {
  Kanban({List<KanbanColumn>? columns, this.scope = const KanbanScope(), List<KanbanView>? views})
    : columns = columns ?? [],
      views = views ?? [];

  static const formatVersion = 3;
  static const defaultColumns = ['Now', 'Next', 'Later'];

  final List<KanbanColumn> columns;
  KanbanScope scope;

  /// Ways of looking at the cards, as tabs; none means one, the columns as
  /// they are.
  final List<KanbanView> views;

  KanbanView? view(String idOrName) {
    final lower = idOrName.trim().toLowerCase();
    return views.where((v) => v.id == idOrName).firstOrNull ??
        views.where((v) => v.name.toLowerCase() == lower).firstOrNull;
  }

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
    views: [
      for (final v in (json['views'] as List? ?? const [])) KanbanView.fromJson((v as Map).cast()),
    ],
  );

  Map<String, Object?> toJson() => {
    'version': formatVersion,
    if (!scope.isEmpty) 'scope': scope.toJson(),
    'columns': [for (final c in columns) c.toJson()],
    if (views.isNotEmpty) 'views': [for (final v in views) v.toJson()],
  };
}
