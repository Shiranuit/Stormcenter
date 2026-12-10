import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'ids.dart';

/// One undoable action: the previous bytes of every file it touched
/// (null when the file did not exist).
class UndoStep {
  UndoStep(this.label);
  final String label;
  final changes = <String, Uint8List?>{};

  /// Contents right after the step, to detect later changes made elsewhere
  /// (e.g. by an agent through another process).
  final after = <String, Uint8List?>{};

  /// Renames the step performed, in order, as (from, to). Large files are
  /// journalled this way instead of by content.
  final moves = <(String, String)>[];

  bool get isEmpty => changes.isEmpty && moves.isEmpty;
}

class JournalConflict implements Exception {
  JournalConflict(this.label, this.path);
  final String label;
  final String path;
}

/// Records file contents before they change inside a transaction, so the
/// whole transaction can be undone and redone. Outside a transaction
/// nothing is recorded (the MCP server never opens one).
class Journal {
  Journal(this.holdDir);

  /// Where large files removed by an undo wait, so a redo can move them back.
  final String holdDir;

  final _undo = <UndoStep>[];

  /// Every path a recorded step touched, in order. [mark] and [touchedSince]
  /// let an outside recording leave out paths someone else changed.
  final _touched = <String>[];

  int get mark => _touched.length;

  Set<String> touchedSince(int mark) =>
      _touched.sublist(mark.clamp(0, _touched.length)).toSet();
  final _redo = <UndoStep>[];
  UndoStep? _open;
  int _depth = 0;

  static const maxSteps = 100;

  String? get undoLabel => _undo.isEmpty ? null : _undo.last.label;
  String? get redoLabel => _redo.isEmpty ? null : _redo.last.label;

  void begin(String label) {
    if (_depth++ == 0) _open = UndoStep(label);
  }

  void end() {
    if (--_depth > 0) return;
    final step = _open;
    _open = null;
    if (step == null || step.isEmpty) return;
    _commit(step);
  }

  void _commit(UndoStep step) {
    for (final path in step.changes.keys) {
      step.after[path] = _read(path);
    }
    _touched
      ..addAll(step.changes.keys)
      ..addAll([
        for (final (from, to) in step.moves) ...[from, to],
      ]);
    _undo.add(step);
    if (_undo.length > maxSteps) _undo.removeAt(0);
    _redo.clear();
  }

  /// Records a step whose previous contents were captured elsewhere (e.g.
  /// a snapshot taken before an agent ran in another process).
  void push(UndoStep step) {
    if (!step.isEmpty) _commit(step);
  }

  /// Call before renaming [from] to [to].
  void rememberMove(String from, String to) => _open?.moves.add((from, to));

  /// Call before changing [path].
  void remember(String path) {
    final step = _open;
    if (step == null || step.changes.containsKey(path)) return;
    final file = File(path);
    step.changes[path] = file.existsSync() ? file.readAsBytesSync() : null;
  }

  /// Restores the last step; returns its label, or null if there was none.
  String? undo() => _swap(_undo, _redo);

  String? redo() => _swap(_redo, _undo);

  /// Throws [JournalConflict] (and forgets both histories) when a file the
  /// step touched has changed since.
  String? _swap(List<UndoStep> from, List<UndoStep> to) {
    if (from.isEmpty || _open != null) return null;
    final step = from.removeLast();
    String? conflict;
    for (final path in step.changes.keys) {
      if (!_same(_read(path), step.after[path])) conflict = path;
    }
    for (final (_, dst) in step.moves) {
      if (!File(dst).existsSync()) conflict = dst;
    }
    if (conflict != null) {
      _undo.clear();
      _redo.clear();
      throw JournalConflict(step.label, conflict);
    }

    final inverse = UndoStep(step.label);
    for (final (src, dst) in step.moves.reversed) {
      Directory(p.dirname(src)).createSync(recursive: true);
      File(dst).renameSync(src);
      inverse.moves.add((dst, src));
    }
    for (final path in step.changes.keys.toList().reversed) {
      final file = File(path);
      final before = step.changes[path];
      if (before == null) {
        if (!file.existsSync()) {
          inverse.changes[path] = null;
        } else if (file.lengthSync() > _largeFile) {
          // Keep big media out of memory: park it for a redo.
          final hold = p.join(holdDir, '${newId(10)}${p.extension(path)}');
          Directory(holdDir).createSync(recursive: true);
          file.renameSync(hold);
          inverse.moves.add((path, hold));
        } else {
          inverse.changes[path] = file.readAsBytesSync();
          file.deleteSync();
        }
      } else {
        inverse.changes[path] = _read(path);
        Directory(p.dirname(path)).createSync(recursive: true);
        final tmp = File('$path.tmp-${newId(6)}')
          ..writeAsBytesSync(before, flush: true);
        tmp.renameSync(path);
      }
      inverse.after[path] = before;
    }
    to.add(inverse);
    return step.label;
  }

  static const _largeFile = 1 << 20;

  static Uint8List? _read(String path) {
    final file = File(path);
    return file.existsSync() ? file.readAsBytesSync() : null;
  }

  static bool _same(Uint8List? a, Uint8List? b) {
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
