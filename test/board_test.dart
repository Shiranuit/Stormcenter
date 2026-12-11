import 'dart:io';

import 'package:stormcenter/app/app_state.dart';
import 'package:stormcenter/app/settings.dart';
import 'package:stormcenter/app/theme.dart';
import 'package:stormcenter/state/workspace.dart';
import 'package:stormcenter/ui/board/board_canvas.dart';
import 'package:stormcenter/ui/document/document_view.dart';
import 'package:stormcenter/ui/style.dart';
import 'package:stormcenter/ui/workspace_screen.dart';
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late Project project;
  late Workspace ws;
  late Artifact board;
  late Artifact a;
  late Artifact b;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stormcenter_board');
    project = Project.create(p.join(dir.path, 'proj'), name: 'Board test');
    board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    a = project.createArtifact(title: 'Alpha', body: 'alpha body\n');
    b = project.createArtifact(title: 'Beta', body: 'beta body\n');
    project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: a.id, x: 100, y: 100, w: 240, h: 160),
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: b.id, x: 500, y: 100, w: 240, h: 160),
    ]);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<Offset> pumpBoard(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Undo reports what it undid through onError: that is no failure.
    ws = Workspace(project, onError: (m) => m.startsWith('Undid') ? null : fail(m));
    addTearDown(ws.dispose);
    // Identity view: world coordinates equal canvas coordinates.
    ws.boardViews[board.id] = const BoardViewport();
    ws.open(board.id);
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
    return tester.getTopLeft(find.byType(BoardCanvas).first);
  }

  Board saved() => project.readBoard(board.id);

  testWidgets('renders artifact cards', (tester) async {
    await pumpBoard(tester);
    expect(find.text('Alpha'), findsWidgets);
    expect(find.text('beta body', findRichText: true), findsOneWidget);
  });

  testWidgets('sticky tool creates a sticky and edits its text', (tester) async {
    final origin = await pumpBoard(tester);
    await tester.tap(find.byTooltip('Sticky note'));
    await tester.pump();
    await tester.tapAt(origin + const Offset(300, 500));
    await tester.pumpAndSettle();

    final sticky = saved().nodes.singleWhere((n) => n.type == BoardNodeType.sticky);
    expect(sticky.x, 300 - 90);
    await tester.enterText(find.byType(TextField).last, 'Fire spreads');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(saved().node(sticky.id)!.text, 'Fire spreads');
  });

  testWidgets('a shape tool draws the shape as big as the drag; a click draws none', (tester) async {
    final origin = await pumpBoard(tester);
    await tester.tap(find.byTooltip('Ellipse'));
    await tester.pump();
    await tester.tapAt(origin + const Offset(300, 500));
    await tester.pumpAndSettle();
    expect(saved().nodes.where((n) => n.type == BoardNodeType.shape), isEmpty, reason: 'a click draws nothing');

    final gesture = await tester.startGesture(origin + const Offset(300, 500));
    await gesture.moveBy(const Offset(40, 20));
    await tester.pump();
    await gesture.moveTo(origin + const Offset(520, 620));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    final shape = saved().nodes.singleWhere((n) => n.type == BoardNodeType.shape);
    expect((shape.shape, shape.x, shape.y, shape.w, shape.h), ('ellipse', 300.0, 500.0, 220.0, 120.0));
  });

  testWidgets('a selected card resizes from any corner, the opposite one staying', (tester) async {
    final origin = await pumpBoard(tester);
    final alpha = saved().nodes.firstWhere((n) => n.artifact == a.id);
    await tester.tapAt(origin + const Offset(200, 160));
    await tester.pumpAndSettle();
    // Alpha is 100,100 240×160: drag its top-left corner up and left.
    final gesture = await tester.startGesture(origin + const Offset(100, 100));
    await gesture.moveBy(const Offset(-10, -10));
    await tester.pump();
    await gesture.moveTo(origin + const Offset(60, 40));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    final n = saved().node(alpha.id)!;
    expect((n.x, n.y, n.w, n.h), (60.0, 40.0, 280.0, 220.0));
    expect(ws.undoLabel, 'Resize');
  });

  testWidgets('a text box ends where its words do', (tester) async {
    final origin = await pumpBoard(tester);
    await tester.tap(find.byTooltip('Text'));
    await tester.pump();
    await tester.tapAt(origin + const Offset(300, 500));
    await tester.pumpAndSettle();
    final text = saved().nodes.singleWhere((n) => n.type == BoardNodeType.text);
    await tester.enterText(find.byType(TextField).last, 'One line');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final one = saved().node(text.id)!.h;
    expect(one, inInclusiveRange(24, 32), reason: 'one 18px line');

    await tester.tapAt(origin + Offset(310, saved().node(text.id)!.y + 10));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(origin + Offset(310, saved().node(text.id)!.y + 10));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Three\nlines\nnow');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(saved().node(text.id)!.h, greaterThan(one * 2.5));
  });

  testWidgets('dragging a node moves it', (tester) async {
    final origin = await pumpBoard(tester);
    await tester.dragFrom(origin + const Offset(200, 150), const Offset(60, 40));
    await tester.pumpAndSettle();
    final node = saved().nodes.firstWhere((n) => n.artifact == a.id);
    expect(node.x, closeTo(160, 1));
    expect(node.y, closeTo(140, 1));
  });

  testWidgets('dragging the connect handle links two artifacts', (tester) async {
    final origin = await pumpBoard(tester);
    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pumpAndSettle();
    // Handle sits 16px right of the selected node's right edge, mid-height.
    final gesture = await tester.startGesture(origin + const Offset(340 + 16, 180), kind: PointerDeviceKind.mouse);
    await gesture.moveTo(origin + const Offset(450, 180));
    await gesture.moveTo(origin + const Offset(600, 180));
    await gesture.up();
    await tester.pumpAndSettle();

    final edge = saved().edges.single;
    expect(edge.relation, isNotNull);
    final r = project.relation(edge.relation!)!;
    expect(r.from.artifact, a.id);
    expect(r.to.artifact, b.id);
    expect(find.text('related'), findsOneWidget, reason: 'relation type in the selection bar');
  });

  testWidgets('Ctrl+G frames the selection; dragging the frame by its title moves what it holds', (tester) async {
    final origin = await pumpBoard(tester);
    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tapAt(origin + const Offset(600, 150));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    // The new frame's title is being edited.
    await tester.enterText(find.byType(TextField).last, 'Pair');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final frame = saved().nodes.singleWhere((n) => n.type == BoardNodeType.frame);
    expect((frame.text, frame.x, frame.y, frame.w, frame.h), ('Pair', 60.0, -20.0, 720.0, 320.0));
    expect(find.text('Pair'), findsOneWidget, reason: 'its title is drawn');

    // Its title band (board y -20 to 60), clear of the tool palette.
    await tester.dragFrom(origin + const Offset(700, 40), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect([for (final n in saved().nodes) n.y], [80.0, 200.0, 200.0]);

    ws.undo();
    await tester.pumpAndSettle();
    expect([for (final n in saved().nodes) n.y], [-20.0, 100.0, 100.0]);

    // Inside the frame, away from its title, a drag pans instead.
    await tester.dragFrom(origin + const Offset(400, 230), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect([for (final n in saved().nodes) n.y], [-20.0, 100.0, 100.0]);
  });

  testWidgets('dragging a card out of a frame takes it out; dragging it back in puts it back', (tester) async {
    final ids = [for (final n in saved().nodes) n.id];
    final frame = project.frameNodes(board.id, ids, title: 'Pair');
    final origin = await pumpBoard(tester);
    BoardNode f() => saved().node(frame.id)!;
    expect((f().x, f().w), (60.0, 720.0));

    // Beta, dragged well below the frame, leaves it; the frame shrinks to Alpha.
    await tester.dragFrom(origin + const Offset(600, 150), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(f().members, [ids[0]]);
    expect((f().x, f().w), (60.0, 320.0));

    // Dropped back on the frame, it joins again and the frame wraps both.
    await tester.dragFrom(origin + const Offset(600, 650), const Offset(-380, -480));
    await tester.pumpAndSettle();
    expect(f().members, [ids[0], ids[1]]);
    expect(f().h, greaterThan(320));
  });

  testWidgets('the group tool groups what it is dragged around, or drops an empty group', (tester) async {
    final groupTool = find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith('Group:'));
    final origin = await pumpBoard(tester);
    await tester.tap(groupTool);
    await tester.pump();
    final gesture = await tester.startGesture(origin + const Offset(80, 80), kind: PointerDeviceKind.mouse);
    await gesture.moveTo(origin + const Offset(400, 200));
    await gesture.moveTo(origin + const Offset(780, 320));
    await gesture.up();
    await tester.pumpAndSettle();
    final frame = saved().nodes.singleWhere((n) => n.type == BoardNodeType.frame);
    expect(frame.members, hasLength(2));
    // Its title is being edited.
    await tester.enterText(find.byType(TextField).last, 'Both');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(saved().node(frame.id)!.text, 'Both');

    // A click on empty space drops an empty group.
    await tester.tap(groupTool);
    await tester.pump();
    await tester.tapAt(origin + const Offset(900, 700));
    await tester.pumpAndSettle();
    final frames = saved().nodes.where((n) => n.type == BoardNodeType.frame).toList();
    expect(frames, hasLength(2));
    final empty = frames.singleWhere((f) => f.id != frame.id);
    expect(empty.members, isEmpty);
    expect((empty.w, empty.h), (900.0, 600.0));
  });

  testWidgets('zoomed far out, a group is a tile with its name; double-click zooms back in', (tester) async {
    final ids = [for (final n in saved().nodes) n.id];
    project.frameNodes(board.id, ids, title: 'Pair');
    await pumpBoard(tester);
    final state = tester.state<BoardCanvasState>(find.byType(BoardCanvas).first);
    final alpha = find.descendant(of: find.byType(BoardCanvas), matching: find.text('Alpha'));
    expect(alpha, findsWidgets);

    state.zoomBy(0.15);
    await tester.pumpAndSettle();
    expect(alpha, findsNothing, reason: 'its cards are not drawn');
    expect(find.text('Pair'), findsOneWidget);
    expect(find.text('2 cards'), findsOneWidget);

    // A click anywhere on the tile picks the group; a double-click shows it.
    final centre = tester.getCenter(find.text('Pair'));
    await tester.tapAt(centre);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(centre);
    await tester.pumpAndSettle();
    expect(alpha, findsWidgets, reason: 'zoomed in on the group');
  });

  testWidgets('F follows a selected connector to the card it points to; Shift+F goes back', (tester) async {
    final ids = [for (final n in saved().nodes) n.id];
    project.connectOnBoard(board.id, ids[0], ids[1], relationType: 'expands');
    final origin = await pumpBoard(tester);
    final state = tester.state<BoardCanvasState>(find.byType(BoardCanvas).first);
    // The connector runs between the cards' facing sides, at y 180.
    await tester.tapAt(origin + const Offset(420, 180));
    await tester.pump();
    expect(find.textContaining('F: go to the card'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    expect(state.selection, {ids[1]});
    // From a card with a single connector, F goes to its other end.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    expect(state.selection, {ids[0]});
  });

  testWidgets('a selected connector can be straightened, coloured and bent', (tester) async {
    final ids = [for (final n in saved().nodes) n.id];
    project.connectOnBoard(board.id, ids[0], ids[1], relationType: 'expands');
    final origin = await pumpBoard(tester);
    // Curved by default, it still runs straight between side-by-side cards.
    await tester.tapAt(origin + const Offset(420, 180));
    await tester.pump();
    await tester.tap(find.byTooltip('Straight'));
    await tester.pumpAndSettle();
    expect(saved().edges.single.style, BoardEdge.straight);
    await tester.tap(find.byTooltip('Colour of its relation type'));
    await tester.pumpAndSettle();
    expect(saved().edges.single.color, isNull);

    // Pulling the handle halfway along makes a bend.
    final gesture = await tester.startGesture(origin + const Offset(420, 180));
    await gesture.moveTo(origin + const Offset(420, 300));
    await gesture.moveTo(origin + const Offset(420, 400));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(saved().edges.single.points, [(420.0, 400.0)]);
    expect(find.byTooltip('Remove its bends (double-click one to remove it)'), findsOneWidget);

    // Moving both cards moves the bend along.
    project.updateBoardNodes(board.id, [
      {'id': ids[0], 'x': 100, 'y': 200},
      {'id': ids[1], 'x': 500, 'y': 200},
    ]);
    expect(saved().edges.single.points, [(420.0, 500.0)]);
  });

  testWidgets('the spotlight dims what the selected card is not connected to', (tester) async {
    final c = project.createArtifact(title: 'Gamma', body: 'gamma body\n');
    project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: c.id, x: 100, y: 400, w: 240, h: 160),
    ]);
    final ids = [for (final n in saved().nodes) n.id];
    project.connectOnBoard(board.id, ids[0], ids[1], relationType: 'expands');
    final origin = await pumpBoard(tester);
    double opacity(String title) => tester
        .widget<AnimatedOpacity>(
          find
              .ancestor(
                of: find.descendant(of: find.byType(BoardCanvas), matching: find.text(title)).first,
                matching: find.byType(AnimatedOpacity),
              )
              .first,
        )
        .opacity;

    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pumpAndSettle();
    expect(opacity('Gamma'), 1, reason: 'off until asked for');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.pumpAndSettle();
    expect(ws.spotlight, isTrue);
    expect([opacity('Alpha'), opacity('Beta'), opacity('Gamma')], [1, 1, lessThan(0.5)]);

    // With nothing selected, nothing is dimmed.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(opacity('Gamma'), 1);

    await tester.tap(find.byTooltip("Spotlight on: what the selection isn't connected to is dimmed (L)"));
    await tester.pumpAndSettle();
    expect(ws.spotlight, isFalse);
  });

  testWidgets('double-clicking a card opens it in a window over the board', (tester) async {
    final origin = await pumpBoard(tester);
    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Open as the page'), findsOneWidget);
    expect(ws.current?.id, board.id, reason: 'the board stays open beneath');

    // A link followed inside the window opens there, with a way back.
    ws.open(b.id);
    await tester.pumpAndSettle();
    expect(ws.current?.id, board.id);
    expect(find.text('beta body', findRichText: true), findsNWidgets(2), reason: 'on its card and in the window');
    await tester.tap(find.widgetWithText(TextButton, 'Alpha'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, 'Alpha'), findsNothing);

    // It can fill the window.
    final small = tester.getSize(find.byType(DocumentView).last).width;
    await tester.tap(find.byTooltip('Fill the window'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(DocumentView).last).width, greaterThan(small));

    // Clicking outside the window closes it.
    await tester.tapAt(const Offset(5, 995));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Open as the page'), findsNothing);
    expect(ws.current?.id, board.id);
  });

  testWidgets('a window can become the page', (tester) async {
    final origin = await pumpBoard(tester);
    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open as the page'));
    await tester.pumpAndSettle();
    expect(ws.current?.id, a.id);
    expect(find.byTooltip('Open as the page'), findsNothing);
    expect(ws.openInWindow, isNull);
  });

  testWidgets('hovering a tag on a card shows what it means; clicking it selects the card', (tester) async {
    project.updateArtifact(a.id, tags: ['combat']);
    project.setTagDescription('combat', 'Fights and weapons.');
    await pumpBoard(tester);
    final tag = find.descendant(of: find.byType(BoardCanvas).first, matching: find.text('#combat'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(tag));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('#combat: Fights and weapons.'), findsOneWidget);

    await tester.tapAt(tester.getCenter(tag));
    await tester.pumpAndSettle();
    final state = tester.state<BoardCanvasState>(find.byType(BoardCanvas).first);
    expect(state.selection, {saved().nodes.firstWhere((n) => n.artifact == a.id).id});
  });

  testWidgets('delete removes the selected node, not the artifact', (tester) async {
    final origin = await pumpBoard(tester);
    await tester.tapAt(origin + const Offset(600, 150));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(saved().nodes.map((n) => n.artifact), [a.id]);
    expect(project.artifact(b.id), isNotNull);
  });

  testWidgets('wheel zooms around the cursor', (tester) async {
    final origin = await pumpBoard(tester);
    final state = tester.state<BoardCanvasState>(find.byType(BoardCanvas).first);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(origin + const Offset(400, 300)));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -300)));
    await tester.pumpAndSettle();
    expect(state.zoom, greaterThan(1.5));
  });

  Future<void> rightClick(WidgetTester tester, Offset at) async {
    final gesture = await tester.startGesture(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('cards show tags, a colour and their open threads', (tester) async {
    // A status shows as a badge and leaves the colour to the topic.
    project.updateArtifact(a.id, tags: ['combat']);
    project.setFields(a.id, type: ProjectSchema.idea, status: ProjectSchema.decided);
    project.comment(artifactId: a.id, author: 'user', body: 'Hmm');
    await pumpBoard(tester);
    expect(find.text('#combat'), findsOneWidget);
    expect(find.text('Decided'), findsOneWidget);
    expect(find.text('#decided'), findsNothing);
    expect(find.byTooltip('1 open comment thread'), findsOneWidget);

    // A colour set on the card overrides the tag's, and can be reset.
    final origin = tester.getTopLeft(find.byType(BoardCanvas).first);
    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Colour from its tags'));
    await tester.pumpAndSettle();
    expect(saved().nodes.firstWhere((n) => n.artifact == a.id).color, isNull);
  });

  testWidgets('right-click a card to set its status, ask about it, or comment on it', (tester) async {
    final origin = await pumpBoard(tester);
    await rightClick(tester, origin + const Offset(200, 150));
    await tester.tap(find.text('Make it an idea'));
    await tester.pumpAndSettle();
    expect(project.require(a.id).status, ProjectSchema.proposal);
    await rightClick(tester, origin + const Offset(200, 150));
    expect(find.text('Mark as proposal'), findsNothing, reason: 'only moves away from where it is');
    await tester.tap(find.text('Mark as parked'));
    await tester.pumpAndSettle();
    expect(project.require(a.id).status, ProjectSchema.parked);

    await rightClick(tester, origin + const Offset(200, 150));
    await tester.tap(find.text('Ask a question about it'));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)).first, 'Why alpha?');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    final q = project.artifacts.singleWhere((x) => x.title == 'Why alpha?');
    final qNode = saved().nodes.singleWhere((n) => n.artifact == q.id);
    expect(qNode.x, 100 + 240 + 80, reason: 'to the right of the card');
    final edge = saved().edges.single;
    expect(project.relation(edge.relation!)!.type, Project.questionsRelation);
    expect(project.relations, hasLength(1), reason: 'the edge is the question\'s own relation');

    // The question card now covers Beta's left part.
    await rightClick(tester, origin + const Offset(720, 150));
    await tester.tap(find.text('Comment on it…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Needs work');
    await tester.tap(find.widgetWithText(FilledButton, 'Comment'));
    await tester.pumpAndSettle();
    expect(project.threadsFor(b.id).single.comments.single.body, 'Needs work');
  });

  testWidgets('comments pin to an empty spot and show as bubbles', (tester) async {
    final origin = await pumpBoard(tester);
    await rightClick(tester, origin + const Offset(300, 600));
    await tester.tap(find.text('Comment here'));
    await tester.pumpAndSettle();
    expect(find.text('On a spot on the board'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Comment here…'), 'Put the boss here');
    await tester.tap(find.widgetWithText(FilledButton, 'Comment'));
    await tester.pumpAndSettle();

    final t = project.threadsFor(board.id).single;
    expect((t.pin!.x, t.pin!.y), (300, 600));
    final bubble = find.byTooltip('Put the boss here');
    expect(bubble, findsOneWidget);
    await tester.tap(bubble);
    await tester.pumpAndSettle();
    expect(ws.focusedThread, t.id);
  });

  testWidgets('dragging a block out of a selected card makes a document there', (tester) async {
    project.updateArtifact(a.id, body: 'First thought.\n\nSecond thought, worth its own page.\n');
    final origin = await pumpBoard(tester);
    expect(find.byIcon(Icons.drag_indicator_rounded), findsNothing, reason: 'handles only on a selected card');
    await tester.tapAt(origin + const Offset(200, 120));
    await tester.pumpAndSettle();
    final handles = find.byIcon(Icons.drag_indicator_rounded);
    expect(handles, findsNWidgets(2));

    final gesture = await tester.startGesture(tester.getCenter(handles.last), kind: PointerDeviceKind.mouse);
    await gesture.moveBy(const Offset(20, 20));
    await tester.pump();
    await gesture.moveTo(origin + const Offset(400, 500));
    await tester.pump();
    await gesture.moveTo(origin + const Offset(450, 550));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    final child = project.artifacts.singleWhere((x) => x.title == 'Second thought, worth its own page.');
    expect(project.require(a.id).body, 'First thought.\n\n[[${child.id}|${child.title}]]\n');
    final node = saved().nodes.singleWhere((n) => n.artifact == child.id);
    expect((node.x, node.y), (450 - 140, 550 - 30));
    expect(saved().nodes.firstWhere((n) => n.artifact == a.id).x, 100, reason: 'the source card did not move');
    expect(project.relation(saved().edges.single.relation!)!.type, 'expands');
    expect(ws.undoLabel, 'Drag a block out');
  });

  testWidgets('a drag does not overwrite nodes another process added meanwhile', (tester) async {
    final origin = await pumpBoard(tester);
    final gesture = await tester.startGesture(origin + const Offset(200, 150), kind: PointerDeviceKind.mouse);
    await gesture.moveTo(origin + const Offset(230, 170));
    await tester.pump();
    // Claude places a sticky through MCP (another process) mid-drag.
    Project.open(project.root).placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.sticky, text: 'from Claude', x: 900, y: 600),
    ]);
    await gesture.moveTo(origin + const Offset(260, 190));
    await gesture.up();
    await tester.pumpAndSettle();

    final nodes = saved().nodes;
    expect(nodes.map((n) => n.text), contains('from Claude'));
    expect(nodes.firstWhere((n) => n.artifact == a.id).x, closeTo(160, 1));
  });

  testWidgets('cards show the fields marked for cards', (tester) async {
    project.defineField(
      const FieldDef(key: 'priority', kind: FieldKind.choice, options: [FieldOption('P1', color: '#d9534f')], onCards: true),
    );
    project.defineField(const FieldDef(key: 'owner', kind: FieldKind.text));
    project.setFields(a.id, type: 'idea', values: {'priority': 'P1', 'owner': 'Sam'});
    await pumpBoard(tester);
    expect(find.text('P1'), findsOneWidget);
    expect(find.text('Proposal'), findsOneWidget);
    expect(find.textContaining('Sam'), findsNothing, reason: 'not marked for cards');
  });

  testWidgets('an answered question\'s card shows its answer first', (tester) async {
    final q = project.ask('Parry arrows?', details: 'Arrows are fast.');
    project.answer(q.id, text: 'Only with a shield.');
    project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: q.id, x: 100, y: 400, w: 300, h: 260),
    ]);
    await pumpBoard(tester);
    final answer = tester.getTopLeft(find.textContaining('Only with a shield.')).dy;
    expect(answer, lessThan(tester.getTopLeft(find.textContaining('Arrows are fast.')).dy));
    expect(tester.getTopLeft(find.text('Answer')).dy, lessThan(answer));
  });

  test('a card takes its colour from its first tag, else its first coloured choice', () {
    project.defineField(
      const FieldDef(key: 'area', kind: FieldKind.choices, options: [FieldOption('combat', color: '#d9534f'), FieldOption('lore')]),
    );
    project.setFields(a.id, values: {'area': ['lore']});
    expect(topicOf(project, project.require(a.id)), isNull, reason: 'no colour');
    project.setFields(a.id, values: {'area': ['lore', 'combat']});
    expect(topicOf(project, project.require(a.id))?.$1, 'area:combat');
    expect(topicOf(project, project.require(a.id))?.$2, const Color(0xFFD9534F));
    project.updateArtifact(a.id, tags: ['boss']);
    expect(topicOf(project, project.require(a.id))?.$1, '#boss');
  });
}
