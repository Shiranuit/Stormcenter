import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

import 'style.dart';

/// The text of a search, coloured as it is typed (see
/// [QueryAssist.queryParts]): a finished filter or tag reads as a chip in
/// its value's colour, `OR` and parentheses stand out, an excluded term
/// shows in red.
class QueryController extends TextEditingController {
  QueryController(this.project, {super.text});

  /// The project whose properties, statuses and tags the search knows.
  final Project Function() project;

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final scheme = Theme.of(context).colorScheme;
    final Project p;
    try {
      p = project();
    } catch (_) {
      return TextSpan(style: style, text: text);
    }
    final parts = p.queryParts(text);
    final caret = selection.isValid && selection.isCollapsed ? selection.baseOffset : -1;
    final spans = <InlineSpan>[];
    var at = 0;
    for (final part in parts) {
      if (part.start > at) spans.add(TextSpan(text: text.substring(at, part.start)));
      final piece = text.substring(part.start, part.end);
      // Still being typed: coloured, not yet a chip.
      final typing = caret >= part.start && caret <= part.end;
      spans.add(TextSpan(text: piece, style: _styleOf(p, part, scheme, typing)));
      at = part.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }

  static TextStyle? _styleOf(Project p, QueryPart part, ColorScheme scheme, bool typing) {
    switch (part.kind) {
      case QueryPartKind.word:
        return part.negated ? TextStyle(color: scheme.error) : null;
      case QueryPartKind.phrase:
        return TextStyle(fontStyle: FontStyle.italic, color: part.negated ? scheme.error : scheme.tertiary);
      case QueryPartKind.operator || QueryPartKind.group:
        return TextStyle(fontWeight: FontWeight.w700, color: part.negated ? scheme.error : scheme.primary);
      case QueryPartKind.filter || QueryPartKind.tag:
        final color = part.negated ? scheme.error : queryValueColor(p, part.key, part.value, scheme);
        return TextStyle(
          color: color,
          fontWeight: FontWeight.w600,
          decoration: part.negated ? TextDecoration.lineThrough : null,
          decorationColor: color,
          background: typing ? null : (Paint()..color = color.withValues(alpha: 0.16)),
        );
    }
  }
}

/// The colour of value [value] of property [key] in a search: a status's
/// or option's own colour, a tag's, else the accent.
Color queryValueColor(Project p, String? key, String? value, ColorScheme scheme) {
  if (key == 'tags' && value != null && value.isNotEmpty) return tagColor(p, value);
  final first = value?.split(',').first.replaceFirst(RegExp(r'^(>=|<=|>|<)'), '');
  if (key == 'status') {
    for (final t in p.schema.types.values) {
      if (t.status(first) case final s?) return statusColor(s, scheme);
    }
  }
  if (key != null) {
    for (final o in p.schema.fields[key]?.options ?? const <FieldOption>[]) {
      if (o.value == first) return hexColor(o.color) ?? scheme.primary;
    }
  }
  return scheme.primary;
}

/// A search box that colours what is typed and suggests how to go on:
/// properties, their values, tags and `OR`, shown under it. Tab or a click
/// takes a suggestion.
class QueryField extends StatefulWidget {
  const QueryField({
    super.key,
    required this.controller,
    this.hint,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
    this.dense = false,
    this.prefixIcon = Icons.search_rounded,
  });

  final QueryController controller;
  final String? hint;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;

  /// Smaller, for a bar (a Kanban view's filter).
  final bool dense;
  final IconData prefixIcon;

  @override
  State<QueryField> createState() => _QueryFieldState();
}

class _QueryFieldState extends State<QueryField> {
  late final FocusNode _focus = widget.focusNode ?? FocusNode();
  List<QuerySuggestion> _suggestions = const [];

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_update);
    _focus.addListener(_update);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_update);
    _focus.removeListener(_update);
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  void _update() {
    final c = widget.controller;
    final next = !_focus.hasFocus || !c.selection.isValid || !c.selection.isCollapsed
        ? const <QuerySuggestion>[]
        : c.project().suggestQuery(c.text, c.selection.baseOffset);
    if (mounted) setState(() => _suggestions = next);
  }

  void _take(QuerySuggestion s) {
    final c = widget.controller;
    final text = c.text.replaceRange(s.start, s.end, s.text);
    c.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: s.start + s.text.length));
    widget.onChanged?.call(text);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final project = widget.controller.project();
    final field = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.tab && _suggestions.isNotEmpty) {
          _take(_suggestions.first);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: TextField(
        controller: widget.controller,
        focusNode: _focus,
        autofocus: widget.autofocus,
        style: widget.dense ? const TextStyle(fontSize: 13) : null,
        decoration: InputDecoration(
          isDense: widget.dense,
          hintText: widget.hint,
          prefixIcon: Icon(widget.prefixIcon, size: widget.dense ? 16 : 18),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
      ),
    );
    // The field keeps its place whether suggestions show or not: moved in
    // the tree, it would be rebuilt and lose the focus at each keystroke.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field,
        if (_suggestions.isNotEmpty) const SizedBox(height: 6),
        // A click on a suggestion counts as inside the field: it keeps the
        // focus, so the suggestions stay until the click takes one.
        if (_suggestions.isNotEmpty) TextFieldTapRegion(child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (i, s) in _suggestions.indexed)
              _SuggestionChip(
                suggestion: s,
                color: s.value == null ? scheme.primary : queryValueColor(project, s.key, s.value, scheme),
                first: i == 0,
                onTap: () => _take(s),
              ),
          ],
        )),
      ],
    );
  }
}

class _SuggestionChip extends StatelessWidget {
  const _SuggestionChip({required this.suggestion, required this.color, required this.first, required this.onTap});
  final QuerySuggestion suggestion;
  final Color color;
  final bool first;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: color.withValues(alpha: first ? 0.2 : 0.1),
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(suggestion.label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color)),
              if (suggestion.detail != null) ...[
                const SizedBox(width: 6),
                Text(suggestion.detail!, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
              ],
              if (first) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    border: Border.all(color: scheme.outlineVariant),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text('Tab', style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
