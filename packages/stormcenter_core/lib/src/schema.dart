import 'model.dart';
import 'template.dart';

/// What a document is (its type), where it stands (its status) and what
/// else is known about it (its fields): the project's schema, kept in
/// `fields.json`. Built-in types and the fields it defines merge with the
/// defaults here, the file winning.

/// The kinds of value a field holds.
enum FieldKind {
  /// Free text, one line.
  text,
  number,

  /// A day, `YYYY-MM-DD`.
  date,

  /// One of the field's options.
  choice,

  /// Several of the field's options.
  choices,
  checkbox,

  /// The id of another artifact.
  link;

  static FieldKind? parse(Object? v) => FieldKind.values.where((k) => k.name == v).firstOrNull;
}

/// A value a choice field, or a status, can take.
class FieldOption {
  const FieldOption(this.value, {this.label, this.color, this.description, this.icon, this.strike = false});

  final String value;
  final String? label;

  /// `#rrggbb`.
  final String? color;
  final String? description;

  /// An icon name the app knows (see the app's `iconNamed`).
  final String? icon;

  /// The title is struck through (a dropped idea).
  final bool strike;

  String get name => label ?? _humanize(value);

  factory FieldOption.fromJson(Object? json) {
    if (json is String) return FieldOption(json);
    final m = (json as Map).cast<String, Object?>();
    return FieldOption(
      '${m['value']}',
      label: m['label'] as String?,
      color: m['color'] as String?,
      description: m['description'] as String?,
      icon: m['icon'] as String?,
      strike: m['strike'] == true,
    );
  }

  Map<String, Object?> toJson() => {
    'value': value,
    'label': ?label,
    'color': ?color,
    'description': ?description,
    'icon': ?icon,
    if (strike) 'strike': true,
  };
}

/// A move from one status to another, with the name the app gives it.
class Transition {
  const Transition({this.from = const [], required this.to, required this.label, this.requires});

  /// The statuses it leaves; empty: any other.
  final List<String> from;
  final String to;
  final String label;

  /// A condition checked before moving: `answer` (the document has an
  /// `## Answer` section with text, or its answer shaped a document).
  final String? requires;

  bool leaves(String? status) => status != to && (from.isEmpty || from.contains(status));

  factory Transition.fromJson(Map<String, Object?> m) => Transition(
    from: [for (final f in (m['from'] is List ? m['from'] as List : [?m['from']])) '$f'],
    to: '${m['to']}',
    label: m['label'] as String? ?? 'Move to ${m['to']}',
    requires: m['requires'] as String?,
  );

  Map<String, Object?> toJson() => {
    if (from.isNotEmpty) 'from': from,
    'to': to,
    'label': label,
    'requires': ?requires,
  };
}

/// A field documents can carry.
class FieldDef {
  const FieldDef({
    required this.key,
    required this.kind,
    this.label,
    this.description,
    this.options = const [],
    this.open = false,
    this.types = const [],
    this.onCards = false,
    this.transitions,
    this.min,
    this.max,
    this.whole = false,
    this.requiredIn = const [],
    this.required = false,
    this.neededValues = const [],
  });

  /// Its name in the frontmatter, lowercase with hyphens.
  final String key;
  final FieldKind kind;
  final String? label;
  final String? description;

  /// Choice fields: the values allowed.
  final List<FieldOption> options;

  /// Choice fields: values outside [options] are accepted too.
  final bool open;

  /// The document types it applies to; empty: all.
  final List<String> types;

  /// Shown on whiteboard and Kanban cards.
  final bool onCards;

  /// A choice field: the moves allowed from one value to another, as a
  /// type's between its statuses; null: any. Setting a first value, or
  /// clearing it, is always allowed.
  final List<Transition>? transitions;

  /// A number field: the lowest and highest values allowed, if bounded.
  final num? min;
  final num? max;

  /// A number field: whole numbers only.
  final bool whole;

  /// Statuses a document can't be in without a value here: it can't move
  /// into one while the field is empty, nor lose its value there.
  final List<String> requiredIn;

  /// A template's field: never empty. The template gives it a starting
  /// value, documents start with it, and it can't be cleared, so a value
  /// changes only by its moves.
  final bool required;

  /// The values the field must hold in [requiredIn] (any of them); empty:
  /// any value.
  final List<String> neededValues;

  /// The field alone, without rules or the templates that have it: what
  /// a document's field of its own holds.
  FieldDef get bare => FieldDef(
    key: key,
    kind: kind,
    label: label,
    description: description,
    options: options,
    open: open,
    onCards: onCards,
  );

  /// The field as a template defines it: [bare], and whether it is
  /// [required].
  FieldDef get definition => FieldDef(
    key: key,
    kind: kind,
    label: label,
    description: description,
    options: options,
    open: open,
    onCards: onCards,
    required: required,
  );

  /// The same field with some parts changed; [clearMin], [clearMax] and
  /// [clearTransitions] unset those.
  FieldDef copyWith({
    String? label,
    String? description,
    List<FieldOption>? options,
    bool? open,
    List<String>? types,
    bool? onCards,
    List<Transition>? transitions,
    bool clearTransitions = false,
    num? min,
    bool clearMin = false,
    num? max,
    bool clearMax = false,
    bool? whole,
    List<String>? requiredIn,
    bool? required,
    List<String>? neededValues,
  }) => FieldDef(
    key: key,
    kind: kind,
    label: label ?? this.label,
    description: description ?? this.description,
    options: options ?? this.options,
    open: open ?? this.open,
    types: types ?? this.types,
    onCards: onCards ?? this.onCards,
    transitions: clearTransitions ? null : transitions ?? this.transitions,
    min: clearMin ? null : min ?? this.min,
    max: clearMax ? null : max ?? this.max,
    whole: whole ?? this.whole,
    requiredIn: requiredIn ?? this.requiredIn,
    required: required ?? this.required,
    neededValues: neededValues ?? this.neededValues,
  );

  /// Its rules, in words: moves, range, statuses that need it; empty when
  /// it has none.
  List<String> get rules => [
    if (transitions != null) '${transitions!.length} move${transitions!.length == 1 ? '' : 's'}',
    if (min != null && max != null)
      '$min to $max'
    else if (min != null)
      'at least $min'
    else if (max != null)
      'at most $max',
    if (whole) 'whole numbers',
    if (required) 'required',
    if (requiredIn.isNotEmpty) '${neededValues.isEmpty ? 'needed' : neededValues.join(' or ')} when ${requiredIn.join(', ')}',
  ];

  String get name => label ?? _humanize(key);
  bool get isChoice => kind == FieldKind.choice || kind == FieldKind.choices;

  /// The moves open from [value], in order.
  List<Transition> movesFrom(String? value) => transitions == null
      ? [
          for (final o in options)
            if (o.value != value) Transition(to: o.value, label: 'Set to ${o.name.toLowerCase()}'),
        ]
      : [
          for (final t in transitions!)
            if (t.leaves(value)) t,
        ];

  /// The shortest chain of moves from [from] to [to] (see
  /// [TypeDef.pathTo]).
  List<Transition>? pathTo(String? from, String to, {bool Function(Transition move)? allowed}) =>
      _pathTo(movesFrom, from, to, allowed);

  /// Every value reachable from [value], nearest first.
  List<({String to, List<Transition> path})> reachableFrom(String? value) => _reachable(movesFrom, value);
  FieldOption? option(String value) => options.where((o) => o.value == value).firstOrNull;
  bool appliesTo(String? type) => types.isEmpty || types.contains(type);

  factory FieldDef.fromJson(String key, Map<String, Object?> m) => FieldDef(
    key: key,
    kind: FieldKind.parse(m['type']) ?? FieldKind.text,
    label: m['label'] as String?,
    description: m['description'] as String?,
    options: [for (final o in (m['options'] as List? ?? const [])) FieldOption.fromJson(o)],
    open: m['open'] == true,
    types: [for (final t in (m['types'] as List? ?? const [])) '$t'],
    onCards: m['onCards'] == true,
    transitions: m['transitions'] is List
        ? [for (final t in m['transitions'] as List) Transition.fromJson((t as Map).cast())]
        : null,
    min: m['min'] is num ? m['min'] as num : null,
    max: m['max'] is num ? m['max'] as num : null,
    whole: m['whole'] == true,
    requiredIn: [for (final v in (m['requiredIn'] as List? ?? const [])) '$v'],
    required: m['required'] == true,
    neededValues: [for (final v in (m['neededValues'] as List? ?? const [])) '$v'],
  );

  Map<String, Object?> toJson() => {
    'type': kind.name,
    'label': ?label,
    'description': ?description,
    if (options.isNotEmpty) 'options': [for (final o in options) o.toJson()],
    if (open) 'open': true,
    if (types.isNotEmpty) 'types': types,
    if (onCards) 'onCards': true,
    if (transitions != null) 'transitions': [for (final t in transitions!) t.toJson()],
    'min': ?min,
    'max': ?max,
    if (whole) 'whole': true,
    if (requiredIn.isNotEmpty) 'requiredIn': requiredIn,
    if (required) 'required': true,
    if (neededValues.isNotEmpty) 'neededValues': neededValues,
  };
}

/// The shortest chain of moves ([movesFrom]) from [from] to [to], each
/// one [allowed] (all by default); null when there is none, empty when
/// [from] is [to].
List<Transition>? _pathTo(
  List<Transition> Function(String?) movesFrom,
  String? from,
  String to,
  bool Function(Transition move)? allowed,
) {
  if (from == to) return const [];
  final via = <String?, List<Transition>>{from: const []};
  final queue = <String?>[from];
  while (queue.isNotEmpty) {
    final at = queue.removeAt(0);
    for (final t in movesFrom(at)) {
      if (via.containsKey(t.to) || !(allowed?.call(t) ?? true)) continue;
      final path = [...via[at]!, t];
      if (t.to == to) return path;
      via[t.to] = path;
      queue.add(t.to);
    }
  }
  return null;
}

/// Every state reachable from [from] by [movesFrom], nearest first, each
/// with the chain of moves that reaches it.
List<({String to, List<Transition> path})> _reachable(List<Transition> Function(String?) movesFrom, String? from) {
  final out = <({String to, List<Transition> path})>[];
  final via = <String?, List<Transition>>{from: const []};
  final queue = <String?>[from];
  while (queue.isNotEmpty) {
    final at = queue.removeAt(0);
    for (final t in movesFrom(at)) {
      if (via.containsKey(t.to)) continue;
      final path = [...via[at]!, t];
      via[t.to] = path;
      out.add((to: t.to, path: path));
      queue.add(t.to);
    }
  }
  return out;
}

/// What a rule of a template checks on one of its fields.
enum RuleKind {
  /// A choice field (the status, say) moves only along the moves drawn.
  moves,

  /// A number field stays within a range, whole or not.
  range,

  /// A field can't be empty while the document is in some statuses.
  needed;

  static RuleKind? parse(Object? v) => RuleKind.values.where((k) => k.name == v).firstOrNull;
}

/// A rule of a template on one of its fields (see [RuleKind]).
class FieldRule {
  const FieldRule({
    required this.kind,
    required this.field,
    this.moves = const [],
    this.min,
    this.max,
    this.whole = false,
    this.when = const [],
    this.values = const [],
  });

  final RuleKind kind;

  /// The key of the field it is on.
  final String field;

  /// [RuleKind.moves]: the moves allowed between the field's values.
  final List<Transition> moves;

  /// [RuleKind.range]: the lowest and highest values, if bounded, and
  /// whether only whole numbers are allowed.
  final num? min;
  final num? max;
  final bool whole;

  /// [RuleKind.needed]: the statuses in which the field can't be empty.
  final List<String> when;

  /// [RuleKind.needed]: the values it must hold there, any of them (`is`
  /// in the file); empty: any value.
  final List<String> values;

  FieldRule copyWith({
    String? field,
    List<Transition>? moves,
    num? min,
    bool clearMin = false,
    num? max,
    bool clearMax = false,
    bool? whole,
    List<String>? when,
    List<String>? values,
  }) => FieldRule(
    kind: kind,
    field: field ?? this.field,
    moves: moves ?? this.moves,
    min: clearMin ? null : min ?? this.min,
    max: clearMax ? null : max ?? this.max,
    whole: whole ?? this.whole,
    when: when ?? this.when,
    values: values ?? this.values,
  );

  /// What it says, in a few words, for the field named [name] ([valueName]
  /// names its values).
  String describe(String name, {String Function(String status)? statusName, String Function(String value)? valueName}) => switch (kind) {
    RuleKind.moves => '$name: only the ${moves.length == 1 ? 'move' : '${moves.length} moves'} drawn',
    RuleKind.range => [
      '$name ',
      if (min != null && max != null)
        'from $min to $max'
      else if (min != null)
        'at least $min'
      else if (max != null)
        'at most $max'
      else
        'any number',
      if (whole) ', whole',
    ].join(),
    RuleKind.needed =>
      '$name ${values.isEmpty ? 'needed' : 'must be ${values.map(valueName ?? (v) => v).join(' or ')}'} when ${when.isEmpty ? '(no status yet)' : when.map(statusName ?? (s) => s).join(', ')}',
  };

  factory FieldRule.fromJson(Map<String, Object?> m) => FieldRule(
    kind: RuleKind.parse(m['rule']) ?? RuleKind.needed,
    field: '${m['field']}',
    moves: [
      if (m['moves'] is List)
        for (final t in m['moves'] as List)
          if (t is Map) Transition.fromJson(t.cast()),
    ],
    min: m['min'] is num ? m['min'] as num : null,
    max: m['max'] is num ? m['max'] as num : null,
    whole: m['whole'] == true,
    when: [for (final v in (m['when'] is List ? m['when'] as List : const [])) '$v'],
    values: [for (final v in (m['is'] is List ? m['is'] as List : const [])) '$v'],
  );

  Map<String, Object?> toJson() => {
    'rule': kind.name,
    'field': field,
    if (kind == RuleKind.moves) 'moves': [for (final t in moves) t.toJson()],
    if (kind == RuleKind.range) ...{'min': ?min, 'max': ?max, if (whole) 'whole': true},
    if (kind == RuleKind.needed) ...{'when': when, if (values.isNotEmpty) 'is': values},
  };
}

/// The icons a type (or a status) can show, by name; the app draws each.
const typeIconNames = [
  'idea', 'question', 'leaning', 'answered', 'decided', 'parked', 'dropped', //
  'flag', 'star', 'book', 'list', 'source', 'person', 'place', //
  'bug', 'task', 'build', 'bolt', 'science', 'code', 'art', 'music', //
  'image', 'video', 'map', 'globe', 'castle', 'nature', 'water', 'fire', //
  'creature', 'group', 'shield', 'target', 'puzzle', 'rocket', 'chat', 'event', //
  'note', 'warning', 'lock', 'tune', 'link', 'heart',
];

/// A type of document: its statuses, how they change, and what it is for.
class TypeDef {
  const TypeDef({
    required this.key,
    this.label,
    this.description,
    this.icon,
    this.color,
    this.statuses = const [],
    this.initial,
    this.transitions,
  });

  final String key;
  final String? label;
  final String? description;
  final String? icon;
  final String? color;

  /// Where a document of this type can stand; empty: it has no status.
  final List<FieldOption> statuses;

  /// The status a new document of this type starts in; by default the
  /// first.
  final String? initial;

  /// The moves allowed between [statuses]; null: any.
  final List<Transition>? transitions;

  String get name => label ?? _humanize(key);
  String? get start => initial ?? statuses.firstOrNull?.value;
  FieldOption? status(String? value) => statuses.where((s) => s.value == value).firstOrNull;

  /// The moves open from [status], in order.
  List<Transition> movesFrom(String? status) => transitions == null
      ? [
          for (final s in statuses)
            if (s.value != status) Transition(to: s.value, label: 'Mark as ${s.name.toLowerCase()}'),
        ]
      : [
          for (final t in transitions!)
            if (t.leaves(status)) t,
        ];

  /// The shortest chain of moves from [from] to [to], each one [allowed]
  /// (all by default): a status can be reached through others in one go
  /// (proposal → decided through favoured). Null when there is none; empty
  /// when [from] is [to].
  List<Transition>? pathTo(String? from, String to, {bool Function(Transition move)? allowed}) =>
      _pathTo(movesFrom, from, to, allowed);

  /// Every status reachable from [status], nearest first, each with the
  /// chain of moves that reaches it.
  List<({String to, List<Transition> path})> reachableFrom(String? status) => _reachable(movesFrom, status);

  factory TypeDef.fromJson(String key, Map<String, Object?> m) => TypeDef(
    key: key,
    label: m['label'] as String?,
    description: m['description'] as String?,
    icon: m['icon'] as String?,
    color: m['color'] as String?,
    statuses: [for (final o in (m['statuses'] as List? ?? const [])) FieldOption.fromJson(o)],
    initial: m['initial'] as String?,
    transitions: m['transitions'] is List
        ? [for (final t in m['transitions'] as List) Transition.fromJson((t as Map).cast())]
        : null,
  );

  Map<String, Object?> toJson() => {
    'label': ?label,
    'description': ?description,
    'icon': ?icon,
    'color': ?color,
    if (statuses.isNotEmpty) 'statuses': [for (final s in statuses) s.toJson()],
    'initial': ?initial,
    if (transitions != null) 'transitions': [for (final t in transitions!) t.toJson()],
  };
}

class ProjectSchema {
  const ProjectSchema({this.types = const {}, this.fields = const {}, this.perType = const {}});

  /// The templates as types: their statuses (the status field) and the
  /// moves between them.
  final Map<String, TypeDef> types;

  /// Every template's fields, one per key across the templates (the same
  /// key is the same field for views, filters and search): the first
  /// template's definition, the options of all, [FieldDef.types] the
  /// templates that have it. Rules are in [perType].
  final Map<String, FieldDef> fields;

  /// Each template's own fields, with its rules on them.
  final Map<String, Map<String, FieldDef>> perType;

  /// The schema of [templates]: each a type, its fields by key. [docs]'
  /// fields of their own join [fields] (without a template in their
  /// [FieldDef.types]), so views, filters and search offer them too.
  factory ProjectSchema.fromTemplates(Iterable<DocTemplate> templates, {Iterable<Artifact> docs = const []}) {
    final types = <String, TypeDef>{};
    final perType = <String, Map<String, FieldDef>>{};
    final fields = <String, FieldDef>{};
    for (final t in templates) {
      final status = t.statusField;
      final initial = t.values[DocTemplate.status];
      types[t.key] = TypeDef(
        key: t.key,
        label: t.name,
        description: t.description,
        icon: t.icon,
        color: t.color,
        statuses: status?.options ?? const [],
        initial: initial is String && status?.option(initial) != null ? initial : null,
        transitions: status == null ? null : t.rule(RuleKind.moves, DocTemplate.status)?.moves,
      );
      final own = {
        for (final e in t.effectiveFields.entries)
          if (e.key != DocTemplate.status) e.key: e.value,
      };
      perType[t.key] = own;
      for (final f in own.values) {
        final had = fields[f.key];
        fields[f.key] = had == null
            ? FieldDef(
                key: f.key,
                kind: f.kind,
                label: f.label,
                description: f.description,
                options: f.options,
                open: f.open,
                onCards: f.onCards,
                types: [t.key],
              )
            : had.copyWith(
                options: [
                  ...had.options,
                  for (final o in f.options)
                    if (had.option(o.value) == null) o,
                ],
                open: had.open || f.open,
                onCards: had.onCards || f.onCards,
                types: [...had.types, t.key],
              );
      }
    }
    for (final a in docs) {
      for (final f in a.ownFields) {
        if (perType[a.type]?.containsKey(f.key) ?? false) continue;
        final had = fields[f.key];
        fields[f.key] = had == null
            ? f.bare
            : had.copyWith(
                options: [
                  ...had.options,
                  for (final o in f.options)
                    if (had.option(o.value) == null) o,
                ],
                open: had.open || f.open,
                onCards: had.onCards || f.onCards,
              );
      }
    }
    return ProjectSchema(types: types, fields: fields, perType: perType);
  }

  /// The fields of [a]: its template's (with their rules), then its own
  /// that its template lacks.
  List<FieldDef> fieldsOf(Artifact a) {
    final template = perType[a.type] ?? const {};
    return [
      ...template.values,
      for (final f in a.ownFields)
        if (!template.containsKey(f.key)) f,
    ];
  }

  /// Field [key] of [a]: its template's, else its own.
  FieldDef? fieldOfDoc(Artifact a, String key) =>
      perType[a.type]?[key] ?? a.ownFields.where((f) => f.key == key).firstOrNull;

  /// Field [key] as a document of [type] has it (with its template's
  /// rules), or as every template shares it when [type] is null.
  FieldDef? fieldOf(String? type, String key) => type == null ? fields[key] : perType[type]?[key];

  /// Keys a field can't take: they are the frontmatter's own.
  static const reserved = {
    'id', 'title', 'kind', 'parent', 'order', 'tags', 'file', 'url', 'created', 'updated', 'type', 'status', 'fields', //
    'ownFields',
  };

  TypeDef? type(String? key) => key == null ? null : types[key];

  /// The fields a document of [type] can carry, in its template's order;
  /// none for a plain document.
  List<FieldDef> fieldsFor(String? type) => [...?perType[type]?.values];

  /// The schema as an old `fields.json` held it (null: no file), over the
  /// built-in types: a type the file defines replaces the built-in one.
  /// Read only to convert a project to templates.
  factory ProjectSchema.fromJson(Map<String, Object?>? json) {
    final types = {...builtInTypes};
    final fields = <String, FieldDef>{};
    if (json != null) {
      for (final e in ((json['types'] as Map?) ?? const {}).entries) {
        types['${e.key}'] = TypeDef.fromJson('${e.key}', (e.value as Map).cast());
      }
      for (final e in ((json['fields'] as Map?) ?? const {}).entries) {
        fields['${e.key}'] = FieldDef.fromJson('${e.key}', (e.value as Map).cast());
      }
    }
    return ProjectSchema(types: types, fields: fields);
  }

  /// What an old `fields.json` held: the fields, and the types that
  /// differ from the built-in ones.
  Map<String, Object?> toJson() => {
    'version': 1,
    'types': {
      for (final t in types.values)
        if (builtInTypes[t.key] == null || !_same(builtInTypes[t.key]!.toJson(), t.toJson())) t.key: t.toJson(),
    },
    'fields': {for (final f in fields.values) f.key: f.toJson()},
  };

  /// Why [value] can't go in field [key] of a document of [type] with
  /// fields [own] of its own, or null if it can. [exists] tells whether an
  /// artifact id is known.
  String? check(String key, Object? value, String? type, {List<FieldDef> own = const [], bool Function(String id)? exists}) {
    final f = (type == null ? null : perType[type]?[key]) ?? own.where((f) => f.key == key).firstOrNull;
    if (f == null) {
      final has = [...fieldsFor(type).map((f) => f.key), ...own.map((f) => f.key)];
      final what = type == null ? 'This plain document' : 'This $type';
      return 'There is no field "$key" on it${has.isEmpty ? '' : ' (its fields: ${has.join(', ')})'}. $what can be given a field of its own first';
    }
    if (value == null) return null;
    String? choice(Object? v) =>
        v is String && (f.open || f.option(v) != null)
            ? null
            : '"$v" is not one of ${f.name}: ${f.options.map((o) => o.value).join(', ')}';
    return switch (f.kind) {
      FieldKind.text => value is String ? null : '${f.name} takes text',
      FieldKind.number => switch (value) {
        final num n when f.whole && n != n.roundToDouble() => '${f.name} takes a whole number, not $n',
        final num n when f.min != null && n < f.min! => '${f.name} is at least ${f.min}, not $n',
        final num n when f.max != null && n > f.max! => '${f.name} is at most ${f.max}, not $n',
        num() => null,
        _ => '${f.name} takes a number',
      },
      FieldKind.date =>
        value is String && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) && DateTime.tryParse(value) != null
            ? null
            : '${f.name} takes a date like 2026-12-31',
      FieldKind.checkbox => value is bool ? null : '${f.name} takes true or false',
      FieldKind.choice => choice(value),
      FieldKind.choices =>
        value is List ? value.map(choice).nonNulls.firstOrNull : '${f.name} takes a list of options',
      FieldKind.link =>
        value is String && (exists?.call(value) ?? true) ? null : '${f.name} takes the id of an existing artifact',
    };
  }

  // ------------------------------------------------------------ built in

  static const question = 'question';
  static const idea = 'idea';

  /// The built-in types and statuses (see [builtInTypes]).
  static const open = 'open';
  static const leaning = 'leaning';
  static const answered = 'answered';
  static const proposal = 'proposal';
  static const favoured = 'favoured';
  static const decided = 'decided';
  static const parked = 'parked';
  static const dropped = 'dropped';

  static const builtInTypes = {
    question: TypeDef(
      key: question,
      description: 'Something to find out. Its document says what is asked and why, and holds the answer once found.',
      icon: 'question',
      color: '#d08700',
      statuses: [
        FieldOption(open, color: '#d08700', icon: 'question', description: 'Not answered yet.'),
        FieldOption(
          leaning,
          color: '#8e6ac8',
          icon: 'leaning',
          description: 'A tentative answer exists (under ## Leaning); the question stays open.',
        ),
        FieldOption(
          answered,
          color: '#3a9ad9',
          icon: 'answered',
          description: 'The document holds the answer (under ## Answer).',
        ),
      ],
      transitions: [
        Transition(from: [open], to: leaning, label: 'Lean towards an answer'),
        Transition(from: [leaning], to: open, label: 'Drop the leaning'),
        Transition(from: [open, leaning], to: answered, label: 'Mark answered', requires: 'answer'),
        Transition(from: [answered], to: open, label: 'Reopen'),
      ],
    ),
    idea: TypeDef(
      key: idea,
      description: 'A proposal: something the design could include.',
      icon: 'idea',
      statuses: [
        FieldOption(proposal, color: '#8d7b6b', icon: 'idea', description: 'Proposed; nothing chosen yet.'),
        FieldOption(favoured, color: '#8e6ac8', icon: 'leaning', description: 'Preferred so far, not decided.'),
        FieldOption(decided, color: '#2e9a5c', icon: 'decided', description: 'Settled by the user. It changes only by deciding again.'),
        FieldOption(parked, color: '#6b7fa8', icon: 'parked', description: 'Set aside for later: neither pursued nor rejected.'),
        FieldOption(
          dropped,
          color: '#c0504d',
          icon: 'dropped',
          strike: true,
          description: 'Considered and rejected; kept so that it is not proposed again.',
        ),
      ],
    ),
  };
}

String _humanize(String key) {
  final words = key.replaceAll(RegExp(r'[-_]+'), ' ').trim();
  return words.isEmpty ? key : '${words[0].toUpperCase()}${words.substring(1)}';
}

bool _same(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length && a.keys.every((k) => b.containsKey(k) && _same(a[k], b[k]));
  }
  if (a is List && b is List) {
    return a.length == b.length && [for (var i = 0; i < a.length; i++) _same(a[i], b[i])].every((x) => x);
  }
  return a == b;
}

extension ArtifactTyping on Artifact {
  bool isA(String t) => type == t;
  bool get isQuestion => type == ProjectSchema.question;

  /// An open question, leaning or not.
  bool get isOpenQuestion => isQuestion && (status == ProjectSchema.open || status == ProjectSchema.leaning);
}
