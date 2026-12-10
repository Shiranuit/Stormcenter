import 'dart:io';

import 'package:stormcenter/app/app_state.dart';
import 'package:stormcenter/app/settings.dart';
import 'package:stormcenter/app/theme.dart';
import 'package:stormcenter/state/workspace.dart';
import 'package:stormcenter/ui/workspace_screen.dart';
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:re_editor/re_editor.dart';

/// re_editor reads defaultTargetPlatform once to pick desktop or mobile
/// key handling, and flutter_test defaults to Android.
final _linux = TargetPlatformVariant.only(TargetPlatform.linux);

void main() {
  late Directory dir;
  late Project project;
  late Workspace ws;
  final errors = <String>[];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stormcenter_ui');
    project = Project.create(p.join(dir.path, 'proj'), name: 'UI test');
    errors.clear();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ws = Workspace(project, onError: errors.add);
    addTearDown(ws.dispose);
    await tester.pumpWidget(
      AppScope(
        app: AppState(Settings.load()),
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: WorkspaceScope(workspace: ws, child: const WorkspaceScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Lets snackbars and tooltips time out so no timers are left pending.
  Future<void> drain(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  testWidgets('clicking a block edits it and keeps its anchor', variant: _linux, (tester) async {
    final a = project.createArtifact(
      title: 'Doc',
      body: 'First paragraph ^keep01\n\nSecond paragraph\n',
    );
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    await tester.tap(find.text('First paragraph'));
    await tester.pumpAndSettle();
    final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
    expect(editor.controller!.text, 'First paragraph', reason: 'editor shows the source without its anchor');

    editor.controller!.text = 'First paragraph, **edited**';
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(
      project.require(a.id).body,
      'First paragraph, **edited** ^keep01\n\nSecond paragraph\n',
    );
    expect(find.text('First paragraph, edited', findRichText: true), findsOneWidget);
    expect(errors, isEmpty);
  });

  testWidgets('Add text appends a block', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'Only one\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add text'));
    await tester.pumpAndSettle();
    tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!.text = '- a new idea';
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(project.require(a.id).body, 'Only one\n\n- a new idea\n');
  });

  testWidgets('promoting a section from the block menu', variant: _linux, (tester) async {
    final a = project.createArtifact(
      title: 'Doc',
      body: 'Intro\n\n## Beacons\nVisible from afar.\n\n## Other\nRest\n',
    );
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    // Block menus are invisible until hovered but still hit-testable; the
    // second block is the "Beacons" heading.
    await tester.tap(find.byIcon(Icons.drag_indicator_rounded).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Promote section to artifact'));
    await tester.pumpAndSettle();

    final child = project.children(a.id).single;
    expect(child.title, 'Beacons');
    expect(child.body, 'Visible from afar.\n');
    expect(project.require(a.id).body, contains('![[${child.id}|Beacons]]'));
    // The embed renders the child's content inline.
    expect(find.text('Visible from afar.', findRichText: true), findsOneWidget);
    await drain(tester);
  });

  testWidgets('creating a relation from the header', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Dragons');
    project.createArtifact(title: 'Caves', body: 'Where dragons sleep.\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'Link'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'caves');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Caves').last);
    await tester.pumpAndSettle();
    final typeField = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'Type',
    );
    await tester.enterText(typeField, 'depends-on');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    final r = project.relations.single;
    expect(r.type, 'depends-on');
    expect(r.from.artifact, a.id);
    expect(project.require(r.to.artifact).title, 'Caves');
    // The relations panel shows it.
    expect(find.text('depends-on'), findsOneWidget);
  });

  testWidgets('the questions tab lists questions', variant: _linux, (tester) async {
    final root = project.createArtifact(title: 'World');
    project.createArtifact(
      title: 'How big is a region?',
      parent: root.id,
      status: ArtifactStatus.question,
    );
    await pumpApp(tester);
    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    expect(find.text('How big is a region?'), findsOneWidget);
    expect(find.text('in World'), findsOneWidget);
  });

  testWidgets('tree drops move before, after and inside', variant: _linux, (tester) async {
    final x = project.createArtifact(title: 'X');
    final y = project.createArtifact(title: 'Y');
    final z = project.createArtifact(title: 'Z');
    await pumpApp(tester);

    ws.moveRelative(z.id, x.id, 'before');
    expect(project.children(null).map((a) => a.title), ['Z', 'X', 'Y']);
    ws.moveRelative(z.id, y.id, 'after');
    expect(project.children(null).map((a) => a.title), ['X', 'Y', 'Z']);
    ws.moveRelative(z.id, x.id, 'inside');
    expect(project.children(x.id).map((a) => a.title), ['Z']);
    ws.moveRelative(x.id, z.id, 'inside');
    expect(errors.single, contains('inside itself'));

    await tester.pumpAndSettle();
    expect(find.text('Z'), findsOneWidget, reason: 'parent auto-expanded on drop');
  });

  testWidgets('dragging tree rows reorders and nests them', variant: _linux, (tester) async {
    project.createArtifact(title: 'Xray');
    project.createArtifact(title: 'Yankee');
    final z = project.createArtifact(title: 'Zulu');
    await pumpApp(tester);

    // Drags [title]'s row to a point inside [onto]'s row, [frac] of the way down.
    Future<void> drag(String title, String onto, double frac) async {
      final target = tester.getRect(find.text(onto).first);
      final gesture = await tester.startGesture(tester.getCenter(find.text(title).first));
      await tester.pump();
      final to = Offset(target.center.dx, target.top + (target.height + 12) * frac - 6);
      await gesture.moveTo(to - const Offset(0, 20));
      await tester.pump();
      await gesture.moveTo(to);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await drag('Zulu', 'Xray', 0.1);
    expect(project.children(null).map((a) => a.title), ['Zulu', 'Xray', 'Yankee']);
    await drag('Zulu', 'Yankee', 0.9);
    expect(project.children(null).map((a) => a.title), ['Xray', 'Yankee', 'Zulu']);
    await drag('Zulu', 'Xray', 0.5);
    expect(project.artifact(z.id)!.parent, project.children(null).first.id);
    expect(errors, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('external changes on disk show up', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'Before\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    // Another process (an agent through MCP) edits the file.
    final before = ws.revision;
    await tester.runAsync(() async {
      Project.open(project.root).updateArtifact(a.id, body: 'After the agent\n');
      for (var i = 0; i < 40 && ws.revision == before; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    // The watcher's debounce timer may live in the test's fake time.
    for (var i = 0; i < 5 && ws.revision == before; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
    expect(find.text('After the agent', findRichText: true), findsOneWidget);
  });

  testWidgets('selecting text and commenting on just that text', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'Intro\n\nBeacon fires light up the hills\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Comment on the selected text (Ctrl+Alt+M)'), findsNothing);

    // Mouse-drag across part of the block selects it (it does not start an edit).
    final text = find.text('Beacon fires light up the hills', findRichText: true);
    final rect = tester.getRect(text);
    final gesture = await tester.startGesture(rect.centerLeft + const Offset(2, 0), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await gesture.moveTo(rect.center + const Offset(-40, 0));
    await tester.pump();
    await gesture.moveTo(rect.center);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byType(CodeEditor), findsNothing, reason: 'a drag selects instead of editing');

    final button = find.byTooltip('Comment on the selected text (Ctrl+Alt+M)');
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(ws.panelTab, PanelTab.comments);
    final quote = ws.commentQuote;
    expect(quote, isNotNull);
    expect('Beacon fires light up the hills', startsWith(quote!));
    expect(quote.length, greaterThan(3));

    final composer = find.byWidgetPredicate(
      (w) => w is TextField && (w.decoration?.hintText ?? '').startsWith('Comment on the selected text'),
    );
    await tester.enterText(composer, 'How far away?');
    await tester.tap(find.widgetWithText(FilledButton, 'Comment'));
    await tester.pumpAndSettle();

    final thread = project.threads.single;
    expect(thread.quote, quote);
    expect(MarkdownDoc(project.require(a.id).body).blockByAnchor(thread.anchor!)!.type, BlockType.paragraph);
    expect(find.text('“$quote”'), findsOneWidget, reason: 'the thread shows its quote');

    // The quoted words are highlighted in the document.
    final highlighted = tester.widgetList<RichText>(find.byType(RichText)).any((r) {
      var found = false;
      r.text.visitChildren((span) {
        if (span is TextSpan && span.text == quote && span.style?.backgroundColor != null) found = true;
        return !found;
      });
      return found;
    });
    expect(highlighted, isTrue);
    await drain(tester);
  });

  testWidgets('Ctrl+Alt+M comments on a selection across blocks, in the first', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'First block here\n\nSecond block there\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    final first = tester.getRect(find.text('First block here', findRichText: true));
    final second = tester.getRect(find.text('Second block there', findRichText: true));
    final gesture = await tester.startGesture(first.centerLeft + const Offset(2, 0), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await gesture.moveTo(first.center);
    await tester.pump();
    await gesture.moveTo(second.center);
    await gesture.up();
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(ws.panelTab, PanelTab.comments);
    expect(ws.commentQuote, allOf(contains('First block here'), contains('Second')));
    final doc = MarkdownDoc(project.require(a.id).body);
    expect(doc.blockByAnchor(ws.commentAnchor!), same(doc.blocks.first));
    await drain(tester);
  });

  testWidgets('commenting on a block from its menu', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'Intro\n\nThe block to discuss\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.drag_indicator_rounded).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Comment on this block'));
    await tester.pumpAndSettle();
    expect(ws.panelTab, PanelTab.comments);

    final composer = find.byWidgetPredicate(
      (w) => w is TextField && (w.decoration?.hintText ?? '').startsWith('Comment on this block'),
    );
    await tester.enterText(composer, 'Is this still true?');
    await tester.tap(find.widgetWithText(FilledButton, 'Comment'));
    await tester.pumpAndSettle();

    final thread = project.threads.single;
    expect(thread.anchor, isNotNull);
    expect(MarkdownDoc(project.require(a.id).body).blockByAnchor(thread.anchor!), isNotNull);
    expect(find.text('Is this still true?', findRichText: true), findsOneWidget);

    await tester.tap(find.byTooltip('Resolve'));
    await tester.pumpAndSettle();
    expect(project.thread(thread.id)!.resolved, isTrue);
    expect(find.text('Show 1 resolved'), findsOneWidget);
    await drain(tester);
  });

  testWidgets('Ctrl+Z undoes a promotion and Ctrl+Shift+Z redoes it', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'Intro\n\n## Part\nDetails\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.drag_indicator_rounded).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Promote section to artifact'));
    await tester.pumpAndSettle();
    expect(project.children(a.id), hasLength(1));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(project.children(a.id), isEmpty);
    expect(project.require(a.id).body, 'Intro\n\n## Part\nDetails\n');
    expect(errors.last, 'Undid: Promote');

    await tester.tap(find.byTooltip('Redo Promote (Ctrl+Shift+Z)'));
    await tester.pumpAndSettle();
    expect(project.children(a.id), hasLength(1));
    await drain(tester);
  });
}
