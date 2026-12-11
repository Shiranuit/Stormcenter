import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:re_editor/re_editor.dart';
import 'package:re_highlight/languages/markdown.dart';
import 'package:re_highlight/styles/atom-one-dark.dart';
import 'package:re_highlight/styles/atom-one-light.dart';

import '../../app/theme.dart';

const _fontSize = 13.0;
const _lineHeight = 1.55;

/// A code-editor-grade markdown editor (re_editor): syntax highlighting,
/// line numbers, find/replace (Ctrl+F), line moves (Alt+↑/↓), and fast with
/// large documents.
///
/// With [grow], it sizes itself to its content (between [minLines] and
/// [maxLines]) so it can sit inline in a scrolling page; otherwise it fills
/// its parent and scrolls on its own.
class MarkdownEditor extends StatefulWidget {
  const MarkdownEditor({
    super.key,
    required this.controller,
    this.focusNode,
    this.lineNumbers = false,
    this.grow = false,
    this.minLines = 3,
    this.maxLines = 24,
    this.autofocus = false,
    this.hint,
    this.reservedKeys = const [],
    this.onPaste,
  });

  final CodeLineEditingController controller;
  final FocusNode? focusNode;
  final bool lineNumbers;
  final bool grow;
  final int minLines;
  final int maxLines;
  final bool autofocus;
  final String? hint;

  /// Keys the editor must leave to its ancestors (e.g. Ctrl+Enter to save,
  /// Esc to cancel), which it would otherwise handle itself.
  final List<SingleActivator> reservedKeys;

  /// Runs on paste before the usual text paste, which happens only when it
  /// returns false (it pasted something else itself, a picture say).
  final Future<bool> Function()? onPaste;

  @override
  State<MarkdownEditor> createState() => _MarkdownEditorState();
}

class _MarkdownEditorState extends State<MarkdownEditor> {
  late final CodeFindController _find;
  late int _lines;

  @override
  void initState() {
    super.initState();
    // Created here, not lazily in build: it notifies the text controller.
    _find = CodeFindController(widget.controller);
    _lines = widget.controller.lineCount;
    if (widget.grow) widget.controller.addListener(_resize);
  }

  void _resize() {
    final lines = widget.controller.lineCount;
    if (lines == _lines || !mounted) return;
    _lines = lines;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_resize);
    _find.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final theme = Map.of(dark ? atomOneDarkTheme : atomOneLightTheme);
    // The editor paints its own background; keep the app's surface instead.
    theme['root'] = (theme['root'] ?? const TextStyle()).copyWith(
      backgroundColor: Colors.transparent,
      color: scheme.onSurface,
    );

    final editor = CodeEditor(
      controller: widget.controller,
      findController: _find,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      wordWrap: true,
      hint: widget.hint,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      chunkAnalyzer: const NonCodeChunkAnalyzer(),
      shortcutsActivatorsBuilder: _ReservingShortcuts(widget.reservedKeys),
      shortcutOverrideActions: widget.onPaste == null
          ? null
          : {
              CodeShortcutPasteIntent: CallbackAction<CodeShortcutPasteIntent>(
                onInvoke: (_) async {
                  if (!await widget.onPaste!()) widget.controller.paste();
                  return null;
                },
              ),
            },
      style: CodeEditorStyle(
        fontSize: _fontSize,
        fontHeight: _lineHeight,
        fontFamily: monoFont,
        textColor: scheme.onSurface,
        hintTextColor: scheme.outline,
        backgroundColor: Colors.transparent,
        selectionColor: scheme.primary.withValues(alpha: 0.22),
        cursorColor: scheme.primary,
        cursorLineColor: scheme.primary.withValues(alpha: 0.05),
        codeTheme: CodeHighlightTheme(
          languages: {'markdown': CodeHighlightThemeMode(mode: langMarkdown)},
          theme: theme,
        ),
      ),
      indicatorBuilder: widget.lineNumbers
          ? (context, editing, chunk, notifier) => DefaultCodeLineNumber(
              controller: editing,
              notifier: notifier,
              textStyle: TextStyle(fontFamily: monoFont, fontSize: 11.5, color: scheme.outline),
              focusedTextStyle: TextStyle(fontFamily: monoFont, fontSize: 11.5, color: scheme.onSurfaceVariant),
            )
          : null,
      findBuilder: (context, controller, readOnly) => _FindPanel(controller: controller, readOnly: readOnly),
    );

    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.6)),
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(6), child: editor),
    );
    if (!widget.grow) return box;

    final lines = widget.controller.lineCount.clamp(widget.minLines, widget.maxLines);
    // Wrapped lines take more room; give some slack so short edits never scroll.
    final height = lines * _fontSize * _lineHeight * 1.08 + 18 + (_find.value == null ? 0 : 40);
    return SizedBox(height: height, child: box);
  }
}

class _ReservingShortcuts extends CodeShortcutsActivatorsBuilder {
  const _ReservingShortcuts(this.reserved);
  final List<SingleActivator> reserved;

  @override
  List<ShortcutActivator>? build(CodeShortcutType type) =>
      const DefaultCodeShortcutsActivatorsBuilder().build(type)?.where((a) {
        if (a is! SingleActivator) return true;
        return !reserved.any(
          (r) =>
              r.trigger == a.trigger &&
              r.control == a.control &&
              r.shift == a.shift &&
              r.alt == a.alt &&
              r.meta == a.meta,
        );
      }).toList();
}

/// Find (and replace) bar shown above the editor on Ctrl+F.
class _FindPanel extends StatelessWidget implements PreferredSizeWidget {
  const _FindPanel({required this.controller, required this.readOnly});

  final CodeFindController controller;
  final bool readOnly;

  @override
  Size get preferredSize => Size(
    double.infinity,
    controller.value == null ? 0 : (controller.value!.replaceMode ? 72 : 38),
  );

  @override
  Widget build(BuildContext context) {
    final value = controller.value;
    if (value == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final result = value.result;
    final count = result == null || result.matches.isEmpty
        ? 'No results'
        : '${result.index + 1} of ${result.matches.length}';

    Widget field(TextEditingController c, FocusNode f, String hint) => SizedBox(
      width: 220,
      height: 28,
      child: TextField(
        controller: c,
        focusNode: f,
        style: const TextStyle(fontSize: 12.5),
        decoration: InputDecoration(
          hintText: hint,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(5)),
        ),
      ),
    );

    Widget toggle(String label, bool on, VoidCallback onTap, String tip) => Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
          decoration: BoxDecoration(
            color: on ? scheme.secondaryContainer : null,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(label, style: const TextStyle(fontFamily: monoFont, fontSize: 11.5)),
        ),
      ),
    );

    Widget icon(IconData i, String tip, VoidCallback onTap) => IconButton(
      tooltip: tip,
      iconSize: 16,
      visualDensity: VisualDensity.compact,
      onPressed: onTap,
      icon: Icon(i),
    );

    return Container(
      color: scheme.surfaceContainer,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (!readOnly)
                icon(value.replaceMode ? Icons.unfold_less_rounded : Icons.find_replace_rounded, 'Replace', controller.toggleMode),
              field(controller.findInputController, controller.findInputFocusNode, 'Find'),
              const SizedBox(width: 4),
              toggle('Aa', value.option.caseSensitive, controller.toggleCaseSensitive, 'Match case'),
              toggle('.*', value.option.regex, controller.toggleRegex, 'Regular expression'),
              const SizedBox(width: 6),
              Text(count, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
              icon(Icons.keyboard_arrow_up_rounded, 'Previous', controller.previousMatch),
              icon(Icons.keyboard_arrow_down_rounded, 'Next', controller.nextMatch),
              icon(Icons.close_rounded, 'Close (Esc)', controller.close),
            ],
          ),
          if (value.replaceMode)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  field(controller.replaceInputController, controller.replaceInputFocusNode, 'Replace'),
                  TextButton(onPressed: controller.replaceMatch, child: const Text('Replace')),
                  TextButton(onPressed: controller.replaceAllMatches, child: const Text('All')),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The VS Code CLI, if installed (`code` on PATH; under WSL it opens the
/// Windows VS Code through its WSL remote).
final Future<String?> vsCodeCommand = () async {
  for (final candidate in ['code', 'code-insiders']) {
    try {
      final r = await Process.run('which', [candidate]);
      if (r.exitCode == 0 && (r.stdout as String).trim().isNotEmpty) return candidate;
    } on ProcessException {
      return null;
    }
  }
  return null;
}();

Future<void> openInVsCode(String command, String path) async {
  await Process.start(command, [path], mode: ProcessStartMode.detached);
}
