import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../state/workspace.dart';
import '../ui/board/board_canvas.dart';
import '../ui/dialogs.dart';

final screenshotKey = GlobalKey();

/// Development driver: runs a JSON list of steps from [scriptPath] against
/// the running app, so the UI can be exercised and screenshotted headless
/// (`STORMCENTER_DRIVE=steps.json`). Steps:
///
/// `{"open": "<title substring or id>", "anchor": "..."}`,
/// `{"tab": "tree|questions|parked"}`, `{"expand": "<title substring>"}`,
/// `{"palette": true}`, `{"link": true}`, `{"pop": true}`,
/// `{"mutate": "status:question"}`, `{"panel": "links|comments|claude"}`,
/// `{"comment": "text", "on": "block snippet"}`, `{"chat": "message"}`,
/// `{"tap": "visible text", "index": 0}`, `{"dragAt": [x1, y1, x2, y2]}`, `{"type": "text"}` (into the focused field), `{"waitAgent": ms}`, `{"wait": ms}`, `{"shot": "out.png"}`,
/// `{"profileOpen": 40}` (opens that many artifacts and prints timings), `{"exit": true}`.
Future<void> runDriver(String scriptPath, AppState app) async {
  final steps = (jsonDecode(File(scriptPath).readAsStringSync()) as List).cast<Map>();
  // Framework errors (layout overflows, failed builds) and uncaught ones go
  // to stderr too, where a driven run can see them.
  final previous = FlutterError.onError;
  String top(StackTrace? stack) => (stack?.toString() ?? '').split('\n').take(12).join('\n');
  FlutterError.onError = (details) {
    final context = details.context == null ? '' : ' (${details.context})';
    stderr.writeln('driver: flutter error: ${details.exceptionAsString().split('\n').first}$context\n${top(details.stack)}');
    previous?.call(details);
  };
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    stderr.writeln('driver: uncaught error: $error\n${top(stack)}');
    return false;
  };
  await Future<void>.delayed(const Duration(milliseconds: 800));
  for (final step in steps) {
    try {
      await _run(step.cast<String, Object?>(), app);
    } catch (e, st) {
      stderr.writeln('driver step $step failed: $e\n$st');
    }
    await _settle();
  }
}

Workspace _ws(AppState app) =>
    app.workspace ?? (throw StateError('No project open'));

Artifact _find(Workspace ws, String query) {
  final direct = ws.project.artifact(query);
  if (direct != null) return direct;
  final q = query.toLowerCase();
  return ws.project.artifacts.firstWhere(
    (a) => a.title.toLowerCase().contains(q),
    orElse: () => throw StateError('No artifact matching "$query"'),
  );
}

Future<void> _run(Map<String, Object?> step, AppState app) async {
  final context = navigatorKey.currentContext!;
  switch (step) {
    case {'open': final String query}:
      final ws = _ws(app);
      ws.open(_find(ws, query).id, anchor: step['anchor'] as String?);
    case {'tab': final String tab}:
      _ws(app).tab = SidebarTab.values.byName(tab);
    case {'expand': final String query}:
      final ws = _ws(app);
      final a = _find(ws, query);
      ws.expanded.add(a.id);
      ws.reveal(a.id);
      ws.open(a.id);
    case {'palette': true}:
      showSearchPalette(_innerContext(context));
    case {'palette': final String query}:
      showSearchPalette(_innerContext(context), query: query);
    case {'showTag': final String tag}:
      _ws(app).showTag(tag);
    case {'link': true}:
      final ws = _ws(app);
      showLinkDialog(_innerContext(context), from: Endpoint(ws.current!.id));
    case {'pop': true}:
      navigatorKey.currentState!.maybePop();
    case {'mutate': final String what}:
      final ws = _ws(app);
      final id = ws.current!.id;
      if (what.startsWith('tag:')) {
        final a = ws.current!;
        ws.mutate(label: 'Tag', (p) => p.updateArtifact(id, tags: [...a.tags, what.substring(4)]));
      } else if (what.startsWith('place:')) {
        // Puts the artifact titled after "place:" on the open board.
        final target = ws.project.artifacts.firstWhere((a) => a.title == what.substring(6));
        ws.mutate(
          label: 'Add to board',
          (p) => p.placeOnBoard(id, [
            BoardNode(id: '', type: BoardNodeType.artifact, artifact: target.id, x: 0, y: 450, w: 420, h: 300),
          ]),
        );
      }
    case {'panel': final String tab}:
      _ws(app).panelTab = PanelTab.values.byName(tab);
    case {'comment': final String body}:
      final ws = _ws(app);
      final a = ws.current!;
      final snippet = step['on'] as String?;
      final anchor = snippet == null ? null : ws.mutate(label: 'Anchor block', (p) => p.anchorBlock(a.id, snippet: snippet));
      final thread = ws.mutate(label: 'Comment', (p) => p.comment(artifactId: a.id, anchor: anchor, author: 'user', body: body),
      );
      ws.showComments();
      if (thread != null && body.contains('@claude')) ws.agent.replyInThread(thread);
    case {'chat': final String message}:
      final ws = _ws(app);
      ws.panelTab = PanelTab.claude;
      ws.agent.send(message, viewing: ws.current);
    case {'waitAgent': final int ms}:
      final ws = _ws(app);
      final end = DateTime.now().add(Duration(milliseconds: ms));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      while (DateTime.now().isBefore(end) &&
          (ws.agent.chatRunning || ws.agent.threadRuns.isNotEmpty)) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    case {'tap': final String text}:
      _tapText(text, index: (step['index'] as int?) ?? 0);
    case {'tapTooltip': final String text}:
      _tapText(text, index: (step['index'] as int?) ?? 0, byTooltip: true);
    case {'hover': final String text}:
      // The mouse over the text: its tooltip shows after a moment.
      _tapText(text, index: (step['index'] as int?) ?? 0, hover: true);
    case {'shiftDragFrom': [final num x0, final num y0], 'to': [final num x1, final num y1]}:
      // A shift-drag (marquee selection) between two window positions.
      HardwareKeyboard.instance.handleKeyEvent(
        const KeyDownEvent(physicalKey: PhysicalKeyboardKey.shiftLeft, logicalKey: LogicalKeyboardKey.shiftLeft, timeStamp: Duration.zero),
      );
      final binding = GestureBinding.instance;
      final from = Offset(x0.toDouble(), y0.toDouble());
      final to = Offset(x1.toDouble(), y1.toDouble());
      binding.handlePointerEvent(PointerDownEvent(position: from, pointer: 9002, kind: PointerDeviceKind.mouse));
      for (var i = 1; i <= 8; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 16));
        binding.handlePointerEvent(
          PointerMoveEvent(position: Offset.lerp(from, to, i / 8)!, delta: (to - from) / 8, pointer: 9002, kind: PointerDeviceKind.mouse, buttons: kPrimaryButton),
        );
      }
      binding.handlePointerEvent(PointerUpEvent(position: to, pointer: 9002, kind: PointerDeviceKind.mouse));
      HardwareKeyboard.instance.handleKeyEvent(
        const KeyUpEvent(physicalKey: PhysicalKeyboardKey.shiftLeft, logicalKey: LogicalKeyboardKey.shiftLeft, timeStamp: Duration.zero),
      );
    case {'dragFrom': [final num x0, final num y0], 'to': [final num x1, final num y1]}:
      // A mouse drag between two window positions, in small steps.
      final binding = GestureBinding.instance;
      final from = Offset(x0.toDouble(), y0.toDouble());
      final to = Offset(x1.toDouble(), y1.toDouble());
      binding.handlePointerEvent(PointerDownEvent(position: from, pointer: 9001, kind: PointerDeviceKind.mouse));
      for (var i = 1; i <= 12; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 16));
        final at = Offset.lerp(from, to, i / 12)!;
        binding.handlePointerEvent(
          PointerMoveEvent(position: at, delta: (to - from) / 12, pointer: 9001, kind: PointerDeviceKind.mouse, buttons: kPrimaryButton),
        );
      }
      binding.handlePointerEvent(PointerUpEvent(position: to, pointer: 9001, kind: PointerDeviceKind.mouse));
    case {'showCard': final String title}:
      // Centres the open board on the card of the document titled so.
      final ws = _ws(app);
      BoardCanvasState? canvas;
      void visit(Element e) {
        if (e is StatefulElement && e.state is BoardCanvasState && (e.state as BoardCanvasState).widget.depth == 0) {
          canvas = e.state as BoardCanvasState;
        }
        e.visitChildren(visit);
      }
      WidgetsBinding.instance.rootElement!.visitChildren(visit);
      final c = canvas ?? (throw StateError('No board open'));
      final board = ws.project.readBoard(c.widget.boardId);
      final node = board.nodes.firstWhere(
        (n) => ws.project.artifact(n.artifact ?? '')?.title.startsWith(title) ?? false,
        orElse: () => throw StateError('No card "$title"'),
      );
      c.showNode(node.id, zoom: (step['zoom'] as num?)?.toDouble() ?? 1);
    case {'showAt': [final num x, final num y]}:
      // Centres the open board on a point, in board units.
      BoardCanvasState? canvas;
      void visit(Element e) {
        if (e is StatefulElement && e.state is BoardCanvasState && (e.state as BoardCanvasState).widget.depth == 0) {
          canvas = e.state as BoardCanvasState;
        }
        e.visitChildren(visit);
      }
      WidgetsBinding.instance.rootElement!.visitChildren(visit);
      (canvas ?? (throw StateError('No board open'))).showPoint(
        Offset(x.toDouble(), y.toDouble()),
        zoom: (step['zoom'] as num?)?.toDouble() ?? 1,
      );
    case {'tapAt': [final num x, final num y]}:
      await _clickAt(Offset(x.toDouble(), y.toDouble()));
    case {'dragAt': [final num x1, final num y1, final num x2, final num y2]}:
      await _dragAt(Offset(x1.toDouble(), y1.toDouble()), Offset(x2.toDouble(), y2.toDouble()));
    case {'doubleTapAt': [final num x, final num y]}:
      final at = Offset(x.toDouble(), y.toDouble());
      await _clickAt(at);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await _clickAt(at);
    case {'scrollAt': [final num x, final num y], 'dy': final num dy}:
      // A mouse wheel turn (negative dy zooms in on the boards).
      GestureBinding.instance.handlePointerEvent(
        PointerScrollEvent(position: Offset(x.toDouble(), y.toDouble()), scrollDelta: Offset(0, dy.toDouble())),
      );
    case {'zoomBench': [final num x, final num y], 'turns': final int turns}:
      // Wheel turns in, then out, one per frame; reports frame times.
      final timings = <ui.FrameTiming>[];
      void collect(List<ui.FrameTiming> t) => timings.addAll(t);
      SchedulerBinding.instance.addTimingsCallback(collect);
      final at = Offset(x.toDouble(), y.toDouble());
      for (var i = 0; i < turns * 2; i++) {
        GestureBinding.instance.handlePointerEvent(
          PointerScrollEvent(position: at, scrollDelta: Offset(0, i < turns ? -60 : 60)),
        );
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      SchedulerBinding.instance.removeTimingsCallback(collect);
      String stats(Iterable<Duration> ds) {
        final ms = ds.map((d) => d.inMicroseconds / 1000).toList()..sort();
        if (ms.isEmpty) return 'none';
        final avg = ms.reduce((a, b) => a + b) / ms.length;
        return 'avg ${avg.toStringAsFixed(1)} p90 ${ms[(ms.length * 0.9).floor().clamp(0, ms.length - 1)].toStringAsFixed(1)} '
            'max ${ms.last.toStringAsFixed(1)} ms';
      }
      stderr.writeln('driver: zoomBench ${timings.length} frames; build ${stats(timings.map((t) => t.buildDuration))}; '
          'raster ${stats(timings.map((t) => t.rasterDuration))}; total ${stats(timings.map((t) => t.totalSpan))}');
    case {'hoverAt': [final num x, final num y]}:
      GestureBinding.instance.handlePointerEvent(
        PointerHoverEvent(position: Offset(x.toDouble(), y.toDouble()), kind: PointerDeviceKind.mouse),
      );
    case {'rightClickAt': [final num x, final num y]}:
      await _clickAt(Offset(x.toDouble(), y.toDouble()), buttons: kSecondaryMouseButton);
    case {'rightClick': final String text}:
      _tapText(text, index: (step['index'] as int?) ?? 0, secondary: true);
    case {'profileOpen': final int count}:
      await _profileOpen(_ws(app), count);
    case {'undo': true}:
      _ws(app).undo();
    case {'type': final String text}:
      // Into the field that has the keyboard, as if typed.
      final field = FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>();
      if (field == null) throw StateError('no text field has the keyboard');
      field.userUpdateTextEditingValue(
        TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length)),
        SelectionChangedCause.keyboard,
      );
    case {'wait': final int ms}:
      await Future<void>.delayed(Duration(milliseconds: ms));
    case {'shot': final String path}:
      await _screenshot(path);
    case {'exit': true}:
      exit(0);
    default:
      stderr.writeln('driver: unknown step $step');
  }
}

/// A context below the WorkspaceScope (dialogs need it).
BuildContext _innerContext(BuildContext navigatorContext) {
  BuildContext? found;
  void visit(Element e) {
    if (found != null) return;
    if (e.widget is WorkspaceScope) {
      e.visitChildElements((child) => found ??= child);
      return;
    }
    e.visitChildElements(visit);
  }

  (navigatorContext as Element).visitChildElements(visit);
  return found ?? navigatorContext;
}

/// Taps (or, with [secondary], right-clicks) the centre of the [index]th
/// visible text containing [query].
/// A primary mouse click at a window position.
Future<void> _clickAt(Offset at, {int buttons = kPrimaryButton}) async {
  final binding = GestureBinding.instance;
  binding.handlePointerEvent(
    PointerDownEvent(position: at, pointer: 9002, kind: PointerDeviceKind.mouse, buttons: buttons),
  );
  await Future<void>.delayed(const Duration(milliseconds: 30));
  binding.handlePointerEvent(PointerUpEvent(position: at, pointer: 9002, kind: PointerDeviceKind.mouse));
}

/// A mouse drag from [from] to [to], in ten steps.
Future<void> _dragAt(Offset from, Offset to) async {
  final binding = GestureBinding.instance;
  binding.handlePointerEvent(
    PointerDownEvent(position: from, pointer: 9003, kind: PointerDeviceKind.mouse, buttons: kPrimaryButton),
  );
  for (var i = 1; i <= 10; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 16));
    final at = Offset.lerp(from, to, i / 10)!;
    binding.handlePointerEvent(
      PointerMoveEvent(position: at, pointer: 9003, kind: PointerDeviceKind.mouse, buttons: kPrimaryButton),
    );
  }
  await Future<void>.delayed(const Duration(milliseconds: 30));
  binding.handlePointerEvent(PointerUpEvent(position: to, pointer: 9003, kind: PointerDeviceKind.mouse));
}

void _tapText(String query, {int index = 0, bool secondary = false, bool byTooltip = false, bool hover = false}) {
  final hits = <RenderBox>[];
  void visit(Element e) {
    final w = e.widget;
    final text = switch (w) {
      RichText() => w.text.toPlainText(),
      Tooltip(:final message?) when byTooltip => message,
      _ => null,
    };
    if (text != null && (byTooltip ? text == query : text.contains(query))) {
      final box = e.renderObject;
      if (box is RenderBox && box.hasSize && box.attached) hits.add(box);
    }
    e.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement!.visitChildElements(visit);
  if (hits.length <= index) throw StateError('No text "$query" on screen');
  final at = hits[index].localToGlobal(hits[index].size.center(Offset.zero));
  final binding = GestureBinding.instance;
  if (hover) {
    binding.handlePointerEvent(PointerAddedEvent(position: at, kind: PointerDeviceKind.mouse, device: 9001));
    binding.handlePointerEvent(PointerHoverEvent(position: at, kind: PointerDeviceKind.mouse, device: 9001));
    return;
  }
  final kind = secondary ? PointerDeviceKind.mouse : PointerDeviceKind.touch;
  binding.handlePointerEvent(
    PointerDownEvent(position: at, pointer: 9000, kind: kind, buttons: secondary ? kSecondaryMouseButton : kPrimaryButton),
  );
  binding.handlePointerEvent(PointerUpEvent(position: at, pointer: 9000, kind: kind));
}

/// Opens [count] artifacts one after another and reports how long each
/// takes to show (open → end of frame), and the frames' build and raster
/// times, on stderr.
Future<void> _profileOpen(Workspace ws, int count) async {
  final timings = <ui.FrameTiming>[];
  void collect(List<ui.FrameTiming> t) => timings.addAll(t);
  SchedulerBinding.instance.addTimingsCallback(collect);
  final ids = ws.project.artifacts.map((a) => a.id).toList()..sort();
  final walls = <(int, String)>[];
  for (final id in ids.take(count)) {
    final sw = Stopwatch()..start();
    ws.open(id);
    await WidgetsBinding.instance.endOfFrame;
    walls.add((sw.elapsedMilliseconds, ws.project.artifact(id)!.title));
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  // Frame timings arrive in batches.
  await Future<void>.delayed(const Duration(seconds: 1));
  SchedulerBinding.instance.removeTimingsCallback(collect);

  String stats(Iterable<int> ms) {
    final l = ms.toList()..sort();
    if (l.isEmpty) return 'n/a';
    return 'avg ${l.reduce((a, b) => a + b) ~/ l.length} ms, median ${l[l.length ~/ 2]} ms, max ${l.last} ms';
  }

  walls.sort((a, b) => b.$1.compareTo(a.$1));
  stderr
    ..writeln('profileOpen: ${walls.length} opens')
    ..writeln('  open → frame: ${stats(walls.map((w) => w.$1))}')
    ..writeln('  build:  ${stats(timings.map((t) => t.buildDuration.inMilliseconds))}')
    ..writeln('  raster: ${stats(timings.map((t) => t.rasterDuration.inMilliseconds))}')
    ..writeln('  slowest: ${walls.take(5).map((w) => '${w.$1} ms "${w.$2}"').join(', ')}');
}

Future<void> _settle() async {
  await Future<void>.delayed(const Duration(milliseconds: 400));
  await WidgetsBinding.instance.endOfFrame;
}

Future<void> _screenshot(String path) async {
  await _settle();
  final boundary = screenshotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  File(path).writeAsBytesSync(bytes!.buffer.asUint8List());
  stderr.writeln('driver: wrote $path');
}
