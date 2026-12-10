import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainstorm_core/brainstorm_core.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../state/workspace.dart';
import '../ui/dialogs.dart';

final screenshotKey = GlobalKey();

/// Development driver: runs a JSON list of steps from [scriptPath] against
/// the running app, so the UI can be exercised and screenshotted headless
/// (`BRAINSTORM_DRIVE=steps.json`). Steps:
///
/// `{"open": "<title substring or id>", "anchor": "..."}`,
/// `{"tab": "tree|questions|parked"}`, `{"expand": "<title substring>"}`,
/// `{"palette": true}`, `{"link": true}`, `{"pop": true}`,
/// `{"mutate": "status:question"}`, `{"wait": ms}`, `{"shot": "out.png"}`,
/// `{"exit": true}`.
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
    case {'link': true}:
      final ws = _ws(app);
      showLinkDialog(_innerContext(context), from: Endpoint(ws.current!.id));
    case {'pop': true}:
      navigatorKey.currentState!.maybePop();
    case {'mutate': final String what}:
      final ws = _ws(app);
      final id = ws.current!.id;
      if (what.startsWith('status:')) {
        ws.mutate((p) => p.updateArtifact(id, status: ArtifactStatus.tryParse(what.substring(7))));
      }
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
