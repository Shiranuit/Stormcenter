/// How a Kanban view lays its cards out.
enum KanbanLayout {
  /// Columns of cards, side by side; a sub-group makes swimlanes.
  board,

  /// A row per document, a column per property; groups are row groups.
  table,

  /// Compact rows under group headings.
  list;

  static KanbanLayout parse(Object? v) => values.where((l) => l.name == v).firstOrNull ?? board;
}

/// What a view draws its cards from.
enum KanbanSource {
  /// The cards on the Kanban: its plain columns and what its tied columns
  /// pull in.
  board,

  /// Every document in the Kanban's scope (its folder, tag and type; the
  /// whole project when it has none), on the Kanban or not.
  scope;

  static KanbanSource parse(Object? v) => values.where((s) => s.name == v).firstOrNull ?? board;
}

/// One sort key of a view: a field's key, or `title`, `status`, `type`,
/// `created`, `updated`.
class KanbanSort {
  const KanbanSort(this.key, {this.descending = false});
  final String key;
  final bool descending;

  factory KanbanSort.fromJson(Object? json) => json is Map
      ? KanbanSort('${json['key']}', descending: json['descending'] == true)
      : KanbanSort('$json');

  Map<String, Object?> toJson() => {'key': key, if (descending) 'descending': true};

  /// `priority` or `-updated` (descending), as the MCP tools write it.
  factory KanbanSort.parse(String text) =>
      text.startsWith('-') ? KanbanSort(text.substring(1), descending: true) : KanbanSort(text);

  @override
  String toString() => '${descending ? '-' : ''}$key';
}

/// A way of looking at a Kanban's cards: which of them ([filter], over
/// [source]), in what groups ([group], then [subgroup]: swimlanes on a
/// board), in what order ([sort], or by hand), showing which properties,
/// laid out as [layout].
class KanbanView {
  KanbanView({
    required this.id,
    required this.name,
    this.layout = KanbanLayout.board,
    this.source = KanbanSource.board,
    this.filter = '',
    this.group,
    this.subgroup,
    List<KanbanSort>? sort,
    List<String>? properties,
    List<String>? hidden,
    this.hideEmpty = false,
    Map<String, List<String>>? order,
  }) : sort = sort ?? [],
       properties = properties ?? [],
       hidden = hidden ?? [],
       order = order ?? {};

  final String id;
  String name;
  KanbanLayout layout;
  KanbanSource source;

  /// Which cards show, in the search syntax ([Project.parseQuery]), with
  /// `key:a,b` for any of several values, `key:>3` or `due:<2027-01-01` to
  /// compare, and `key:any` for any value. Empty: all of them.
  String filter;

  /// What makes the groups (the columns of a board): null for the Kanban's
  /// own columns, else `status`, `type`, `tags` or a field's key, one group
  /// a value and one for none.
  String? group;

  /// A second grouping inside each group: swimlanes on a board.
  String? subgroup;

  /// Sort keys, first first; empty for the order cards were put in by hand.
  final List<KanbanSort> sort;

  /// The properties a card (or a row) shows: field keys, `status`, `type`,
  /// `tags`, `folder`, `created`, `updated`.
  final List<String> properties;

  /// Group values (or column ids) not shown.
  final List<String> hidden;

  /// Whether groups and lanes without a card are left out.
  bool hideEmpty;

  /// The hand-made order within each group of a field, by group value.
  /// (In the Kanban's own columns, the columns keep the order.)
  final Map<String, List<String>> order;

  factory KanbanView.fromJson(Map<String, Object?> json) {
    String? text(Object? v) => v is String && v.isNotEmpty ? v : null;
    List<String> strings(Object? v) => [for (final s in (v as List? ?? const [])) '$s'];
    return KanbanView(
      id: json['id'] as String,
      name: json['name'] as String? ?? 'View',
      layout: KanbanLayout.parse(json['layout']),
      source: KanbanSource.parse(json['source']),
      filter: json['filter'] as String? ?? '',
      group: text(json['group']),
      subgroup: text(json['subgroup']),
      sort: [for (final s in (json['sort'] as List? ?? const [])) KanbanSort.fromJson(s)],
      properties: strings(json['properties']),
      hidden: strings(json['hidden']),
      hideEmpty: json['hideEmpty'] == true,
      order: {
        for (final e in ((json['order'] as Map?) ?? const {}).entries) '${e.key}': strings(e.value),
      },
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    if (layout != KanbanLayout.board) 'layout': layout.name,
    if (source != KanbanSource.board) 'source': source.name,
    if (filter.isNotEmpty) 'filter': filter,
    'group': ?group,
    'subgroup': ?subgroup,
    if (sort.isNotEmpty) 'sort': [for (final s in sort) s.toJson()],
    if (properties.isNotEmpty) 'properties': properties,
    if (hidden.isNotEmpty) 'hidden': hidden,
    if (hideEmpty) 'hideEmpty': true,
    if (order.isNotEmpty) 'order': order,
  };
}

/// A lane of a resolved group: the cards of one [ViewGroups.lanes] value.
typedef ViewLane = ({String key, List<String> cards});

/// One group of a resolved view: a column of a board, a heading of a table
/// or a list. [key] is the group's value ('' for none), or the column's id
/// when the view shows the Kanban's own columns ('' then holds documents
/// in scope that are on no column).
class ViewGroup {
  ViewGroup({required this.key, required this.title, this.color, this.column, required this.lanes});
  final String key;
  final String title;

  /// `#rrggbb`, from the value's option or status.
  final String? color;

  /// The Kanban's column it shows, when grouped by columns.
  final String? column;

  /// Its cards, a lane each; one lane, keyed '', without a sub-group.
  final List<ViewLane> lanes;

  /// Every card of the group, lane by lane (a card in two lanes, twice).
  List<String> get cards => [for (final l in lanes) ...l.cards];
}

/// A view worked out: its groups left to right, and the lanes (key, title,
/// colour) each group is cut into, top to bottom.
class ViewGroups {
  ViewGroups({required this.view, required this.groups, required this.lanes, required this.total});
  final KanbanView view;
  final List<ViewGroup> groups;
  final List<({String key, String title, String? color})> lanes;

  /// How many documents the view shows.
  final int total;
}
