import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../state/workspace.dart';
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
/// `{"tap": "visible text", "index": 0}`, `{"waitAgent": ms}`, `{"wait": ms}`, `{"shot": "out.png"}`,
/// `{"profileOpen": 40}` (opens that many artifacts and prints timings), `{"exit": true}`.
Future<void> runDriver(String scriptPath, AppState app) async {
  final steps = (jsonDecode(File(scriptPath).readAsStringSync()) as List).cast<Map>();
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
    case {'rightClick': final String text}:
      _tapText(text, index: (step['index'] as int?) ?? 0, secondary: true);
    case {'profileOpen': final int count}:
      await _profileOpen(_ws(app), count);
    case {'undo': true}:
      _ws(app).undo();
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
void _tapText(String query, {int index = 0, bool secondary = false}) {
  final hits = <RenderBox>[];
  void visit(Element e) {
    final w = e.widget;
    final text = switch (w) {
      RichText() => w.text.toPlainText(),
      _ => null,
    };
    if (text != null && text.contains(query)) {
      final box = e.renderObject;
      if (box is RenderBox && box.hasSize && box.attached) hits.add(box);
    }
    e.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement!.visitChildElements(visit);
  if (hits.length <= index) throw StateError('No text "$query" on screen');
  final at = hits[index].localToGlobal(hits[index].size.center(Offset.zero));
  final binding = GestureBinding.instance;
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
