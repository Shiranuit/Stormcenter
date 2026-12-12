import 'dart:io';
import 'dart:ui' as ui;

import 'package:stormcenter/app/app_state.dart';
import 'package:stormcenter/app/settings.dart';
import 'package:stormcenter/app/theme.dart';
import 'package:stormcenter/state/workspace.dart';
import 'package:stormcenter/ui/board/board_canvas.dart';
import 'package:stormcenter/ui/board/board_inspector.dart';
import 'package:stormcenter/ui/comments_panel.dart';
import 'package:stormcenter/ui/document/document_view.dart';
import 'package:stormcenter/ui/kanban/kanban_screen.dart';
import 'package:stormcenter/ui/media_import.dart';
import 'package:stormcenter/ui/style.dart';
import 'package:stormcenter/ui/web_page.dart';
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

  /// Pumps the app on the board, its view the identity. The properties
  /// panel starts closed (it would cover the cards) unless [inspector].
  Future<Offset> pumpBoard(WidgetTester tester, {bool inspector = false}) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Undo reports what it undid through onError: that is no failure.
    ws = Workspace(project, onError: (m) => m.startsWith('Undid') ? null : fail(m));
    addTearDown(ws.dispose);
    ws.inspectorOpen = inspector;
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

  testWidgets('the polygon tool draws the sides chosen; the properties change them', (tester) async {
    final origin = await pumpBoard(tester, inspector: true);
    await tester.tap(find.byTooltip('Polygon: pick its number of sides (3, a triangle; 4, a diamond)'));
    await tester.pump();
    for (var i = BoardNode.defaultSides; i > 3; i--) {
      await tester.tap(find.byTooltip('Fewer sides'));
      await tester.pump();
    }
    final gesture = await tester.startGesture(origin + const Offset(500, 500));
    await gesture.moveBy(const Offset(40, 20));
    await tester.pump();
    await gesture.moveTo(origin + const Offset(700, 650));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    BoardNode shape() => saved().nodes.singleWhere((n) => n.type == BoardNodeType.shape);
    expect((shape().shape, shape().sides), ('polygon', 3));

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(shape().sides, 4);
    expect(ws.polygonSides, 4, reason: 'the next one drawn has as many');
    await tester.tap(find.descendant(of: find.byType(BoardInspector), matching: find.byTooltip('Rectangle')));
    await tester.pumpAndSettle();
    expect((shape().shape, shape().sides), ('rect', null));
  });

  testWidgets('a selected card resizes from any corner, the opposite one staying', (tester) async {
    final origin = await pumpBoard(tester);
    final alpha = saved().nodes.firstWhere((n) => n.artifact == a.id);
    await tester.tapAt(origin + const Offset(200, 160));
    await tester.pumpAndSettle();
    // Alpha is 100,100 240×160: drag its top-right corner up and right.
    final gesture = await tester.startGesture(origin + const Offset(340, 100));
    await gesture.moveBy(const Offset(10, -10));
    await tester.pump();
    await gesture.moveTo(origin + const Offset(380, 40));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    final n = saved().node(alpha.id)!;
    expect((n.x, n.y, n.w, n.h), (100.0, 40.0, 280.0, 220.0));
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

  testWidgets('a left drag on the background selects; the middle button pans', (tester) async {
    final origin = await pumpBoard(tester);
    // Around both cards (100..340 and 500..740, y 100..260).
    final box = await tester.startGesture(origin + const Offset(60, 300), kind: PointerDeviceKind.mouse);
    await box.moveTo(origin + const Offset(400, 200));
    await box.moveTo(origin + const Offset(780, 80));
    await box.up();
    await tester.pumpAndSettle();
    expect(ws.boardViews[board.id], const BoardViewport(), reason: 'the view did not move');
    // Both are selected: Delete takes both off the board.
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(saved().nodes, isEmpty);
    ws.undo();
    await tester.pumpAndSettle();

    final pan = await tester.startGesture(
      origin + const Offset(400, 500),
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await pan.moveBy(const Offset(30, 0));
    await pan.moveBy(const Offset(30, 40));
    await pan.up();
    await tester.pumpAndSettle();
    final view = ws.boardViews[board.id]!;
    expect((view.x, view.y), (60.0, 40.0));
    expect(saved().nodes, hasLength(2), reason: 'panning moves no card');
  });

  testWidgets('a selection area takes drawn lines too: they move and go with it', (tester) async {
    final cardA = saved().nodes.firstWhere((n) => n.artifact == a.id);
    final drawn = saved()
      ..edges.addAll([
        // A free arrow, and a line from card Alpha to a free point.
        BoardEdge(id: 'arrow', from: '', to: '', kind: BoardEdge.line, fromAt: (150, 400), toAt: (350, 450)),
        BoardEdge(id: 'line', from: cardA.id, to: '', kind: BoardEdge.line, heads: 'none', toAt: (300, 600)),
      ]);
    project.writeBoard(board.id, drawn);
    final origin = await pumpBoard(tester);

    // An area below the cards, across both lines.
    final box = await tester.startGesture(origin + const Offset(80, 380), kind: PointerDeviceKind.mouse);
    await box.moveTo(origin + const Offset(200, 500));
    await box.moveTo(origin + const Offset(420, 650));
    await box.up();
    await tester.pumpAndSettle();

    // Dragging one of them moves both: free ends move, an end on a card stays.
    final move = await tester.startGesture(origin + const Offset(250, 425), kind: PointerDeviceKind.mouse);
    await move.moveBy(const Offset(50, 0));
    await tester.pump();
    await move.moveBy(const Offset(50, 0));
    await tester.pump();
    await move.up();
    await tester.pumpAndSettle();
    final arrow = saved().edges.singleWhere((e) => e.id == 'arrow');
    final line = saved().edges.singleWhere((e) => e.id == 'line');
    expect((arrow.fromAt, arrow.toAt), ((250.0, 400.0), (450.0, 450.0)));
    expect((line.from, line.toAt), (cardA.id, (400.0, 600.0)));
    expect(saved().nodes.map((n) => (n.x, n.y)), [(100.0, 100.0), (500.0, 100.0)], reason: 'no card was selected');

    // Still selected: Delete removes both lines, and only them.
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(saved().edges, isEmpty);
    expect(saved().nodes, hasLength(2));
  });

  testWidgets('the Arrow tool draws a drawing between cards, or to a free point', (tester) async {
    final origin = await pumpBoard(tester);
    final before = project.relations.length;
    Future<void> drag(Offset from, Offset to) async {
      final g = await tester.startGesture(origin + from, kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(20, 0));
      await tester.pump();
      await g.moveTo(origin + to);
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byTooltip('Arrow: drag from a shape or card to another, or anywhere'));
    await tester.pump();
    await drag(const Offset(200, 180), const Offset(600, 180));
    final arrow = saved().edges.single;
    expect((arrow.isLine, arrow.relation, arrow.arrowheads), (true, null, (false, true)));
    expect(project.relations, hasLength(before), reason: 'a drawing, not a relation');

    await tester.tap(find.byTooltip('Line: drag from a shape or card to another, or anywhere'));
    await tester.pump();
    await drag(const Offset(600, 500), const Offset(800, 600));
    final line = saved().edges.last;
    expect((line.from, line.to, line.fromAt, line.toAt, line.arrowheads), ('', '', (600.0, 500.0), (800.0, 600.0), (false, false)));

    // The selected line's end drags onto a card.
    await drag(const Offset(800, 600), const Offset(620, 200));
    final moved = saved().edges.last;
    expect((moved.to, moved.toAt), (saved().nodes.firstWhere((n) => n.artifact == b.id).id, null));
  });

  testWidgets('the properties panel styles a shape and makes a line a relation', (tester) async {
    final origin = await pumpBoard(tester, inspector: true);
    await tester.tap(find.byTooltip('Rectangle'));
    await tester.pump();
    final g = await tester.startGesture(origin + const Offset(500, 450), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(20, 10));
    await tester.pump();
    await g.moveTo(origin + const Offset(700, 560));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('None: an outline only'));
    await tester.pumpAndSettle();
    // Fill comes first, then the outline.
    await tester.tap(find.byTooltip('Blue').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Bold'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Dashed'));
    await tester.pumpAndSettle();
    expect(saved().nodes.singleWhere((n) => n.type == BoardNodeType.shape).dash, 'dashed');
    await tester.tap(find.byTooltip('Large: 24'));
    await tester.pumpAndSettle();
    final shape = saved().nodes.singleWhere((n) => n.type == BoardNodeType.shape);
    expect((shape.color, shape.stroke, shape.strokeWidth, shape.fontSize), ('none', 'blue', 3.5, 24.0));
    // The size field shows it, and takes any other.
    final sizeField = find.widgetWithText(TextField, '24');
    expect(sizeField, findsOneWidget);
    await tester.enterText(sizeField, '20');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(saved().nodes.singleWhere((n) => n.type == BoardNodeType.shape).fontSize, 20.0);
    ws.undo();
    ws.undo();
    await tester.pumpAndSettle();
    expect(saved().nodes.singleWhere((n) => n.type == BoardNodeType.shape).fontSize, isNull, reason: 'one step each');

    final ids = [for (final n in saved().nodes) if (n.artifact != null) n.id];
    final line = ws.mutate(label: 'Draw line', (p) => p.drawLine(board.id, from: ids[0], to: ids[1]))!;
    await tester.pumpAndSettle();
    await tester.tapAt(origin + const Offset(420, 180));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Make it a relation…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('depends-on'));
    await tester.pumpAndSettle();
    final tied = saved().edges.singleWhere((e) => e.id == line.id);
    expect((tied.isLine, project.relation(tied.relation!)!.type), (false, 'depends-on'));
    await tester.tap(find.text('Turn into a drawing'));
    await tester.pumpAndSettle();
    expect(saved().edges.singleWhere((e) => e.id == line.id).isLine, isTrue);
  });

  testWidgets('Ctrl+C and Ctrl+V copy a card where the mouse is; Ctrl+D duplicates', (tester) async {
    // A clipboard for the test.
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String?;
      if (call.method == 'Clipboard.getData') return {'text': clipboard};
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final origin = await pumpBoard(tester);
    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pumpAndSettle();
    Future<void> ctrl(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      // Reading the clipboard takes a real moment.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
    }

    await ctrl(LogicalKeyboardKey.keyC);
    expect(ws.boardClip, isNotNull, reason: 'copied');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: origin + const Offset(800, 600));
    await mouse.moveTo(origin + const Offset(800, 601));
    await tester.pump();
    await ctrl(LogicalKeyboardKey.keyV);
    final cards = saved().nodes.where((n) => n.artifact == a.id).toList();
    expect(cards, hasLength(2));
    expect((cards.last.x + cards.last.w / 2, cards.last.y + cards.last.h / 2), (800.0, 601.0));
    expect(ws.undoLabel, 'Paste');

    // The pasted card is selected: Ctrl+D puts a copy beside it.
    await ctrl(LogicalKeyboardKey.keyD);
    final three = saved().nodes.where((n) => n.artifact == a.id).toList();
    expect(three, hasLength(3));
    expect((three.last.x - cards.last.x, three.last.y - cards.last.y), (40.0, 40.0));
  });

  testWidgets('a Mermaid flowchart pasted on a board is drawn there, its source kept in the notes', (tester) async {
    const chart = 'flowchart LR\n  A[Ask] -->|then| B{Choose}';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': chart};
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await pumpBoard(tester);
    final canvas = tester.state<BoardCanvasState>(find.byType(BoardCanvas).first);
    await tester.runAsync(() => canvas.paste(world: const Offset(1000, 800)));
    await tester.pumpAndSettle();

    final shapes = saved().nodes.where((n) => n.type == BoardNodeType.shape).toList();
    expect(shapes.map((n) => (n.text, n.shape, n.sides)), [('Ask', 'rect', null), ('Choose', 'polygon', 4)]);
    final left = shapes.first.x, right = shapes.last.x + shapes.last.w;
    expect((left + right) / 2, closeTo(1000, 1), reason: 'centred where it was pasted');
    final line = saved().edges.singleWhere((e) => e.isLine);
    expect((line.label, line.heads), ('then', 'end'));
    expect(mermaidIn(project.require(board.id).body), chart);
    expect(ws.undoLabel, 'Paste flowchart');
  });

  testWidgets('a link pasted on a board is a web page beside it, shown as a card that opens it', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': 'https://example.com/rules'};
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await pumpBoard(tester);
    final canvas = tester.state<BoardCanvasState>(find.byType(BoardCanvas).first);
    await tester.runAsync(() => canvas.paste(world: const Offset(900, 700)));
    await tester.pumpAndSettle();

    final page = project.artifacts.singleWhere((x) => x.kind == ArtifactKind.web);
    expect((page.title, page.url, page.parent), ('example.com', 'https://example.com/rules', board.parent));
    final card = saved().nodes.singleWhere((n) => n.artifact == page.id);
    expect((card.x + card.w / 2, card.y + card.h / 2), (900.0, 700.0));
    expect(ws.undoLabel, 'Add web page');
    // No live browser under test: the card offers the browser.
    expect(find.text('Open in browser'), findsOneWidget);

    // Double-clicked, the page is used in place, as a nested board is.
    bool live() => tester.widget<WebPageView>(find.byType(WebPageView)).interactive;
    expect(live(), isFalse);
    final origin = tester.getTopLeft(find.byType(BoardCanvas).first);
    final at = origin + Offset(card.x + card.w / 2, card.y + card.h * 0.7);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(live(), isTrue);
    expect(find.byTooltip('Open as the page'), findsNothing, reason: 'not opened over the board');
    // It says how to leave, for a few seconds.
    final hint = find.text('Using the web page here. Press Esc or click outside it to leave.');
    expect(hint, findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
    await tester.tapAt(origin + const Offset(300, 600));
    await tester.pumpAndSettle();
    expect(live(), isFalse, reason: 'a click outside leaves it');

    // Esc leaves it too.
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(live(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(live(), isFalse);
  });

  testWidgets('a Kanban card is worked in place when double-clicked, until Esc', (tester) async {
    final k = project.createArtifact(title: 'Priorities', kind: ArtifactKind.kanban);
    project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: k.id, x: 100, y: 400, w: 700, h: 360),
    ]);
    final origin = await pumpBoard(tester);
    expect(find.byType(KanbanScreen), findsNothing);
    final at = origin + const Offset(450, 650);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(BoardCanvas), matching: find.byType(KanbanScreen)), findsOneWidget);
    expect(find.text('Working in the Kanban here. Press Esc or click outside it to leave.'), findsOneWidget);
    expect(find.byTooltip('Open as the page'), findsNothing, reason: 'not opened over the board');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(KanbanScreen), findsNothing);
    expect(find.byType(KanbanPreview), findsOneWidget);
  });

  testWidgets('a picture dropped on the board is a document in its folder, its card its shape', (tester) async {
    final folder = project.createArtifact(title: 'Shots', kind: ArtifactKind.folder);
    project.moveArtifact(board.id, parent: folder.id);
    final origin = await pumpBoard(tester);
    // A 300 x 150 picture.
    final png = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 300, 150), Paint()..color = const Color(0xFF3366CC));
      final image = await recorder.endRecording().toImage(300, 150);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    });
    final file = File(p.join(dir.path, 'map sketch.png'))..writeAsBytesSync(png!);
    final canvas = tester.state<BoardCanvasState>(find.byType(BoardCanvas).first);
    await tester.runAsync(() => canvas.addMedia([IncomingMedia.file(file.path)], world: const Offset(800, 600)));
    await tester.pumpAndSettle();

    final image = project.artifacts.singleWhere((x) => x.kind == ArtifactKind.image);
    expect((image.title, image.parent), ('map sketch', folder.id));
    final card = saved().nodes.singleWhere((n) => n.artifact == image.id);
    expect((card.w, card.h - 44), (300.0, 150.0), reason: 'the picture under the title');
    expect((card.x + card.w / 2, card.y + card.h / 2), (800.0, 600.0));
    expect(ws.undoLabel, 'Add picture');
    ws.undo();
    expect(project.artifact(image.id), isNull);
    expect(saved().nodes.where((n) => n.artifact == image.id), isEmpty);
    expect(origin, isNotNull);
  });

  testWidgets('a picture on the board is decoded as big as it shows, in steps', (tester) async {
    final file = File(p.join(dir.path, 'big.png'))..writeAsBytesSync([137, 80, 78, 71]);
    final pic = project.importFile(file.path, parent: board.parent);
    project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: pic.id, x: 100, y: 400, w: 600, h: 400),
    ]);
    await pumpBoard(tester);
    int? decoded() {
      final image = tester.widget<Image>(
        find.descendant(of: find.byType(BoardCanvas), matching: find.byType(Image)).first,
      );
      return (image.image as ResizeImage).width;
    }

    // 600 units at 100%, a pixel each: decoded 1024 across (the step up).
    expect(decoded(), 1024);
    final canvas = tester.state<BoardCanvasState>(find.byType(BoardCanvas).first);
    canvas.zoomBy(0.25);
    await tester.pump();
    expect(decoded(), 256, reason: 'a quarter as wide on screen');
    // A sharper screen takes more pixels.
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = const Size(3200, 2000);
    await tester.pump();
    expect(decoded(), 512);
  });

  test('pictures are told apart by their first bytes', () {
    expect(pictureExtension(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])), '.jpg');
    expect(pictureExtension(Uint8List.fromList([0x47, 0x49, 0x46, 0x38])), '.gif');
    expect(pictureExtension(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47])), '.png');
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
    // The new connector is selected; the properties name its relation's type.
    ws.inspectorOpen = true;
    await tester.pumpAndSettle();
    expect(find.text('related'), findsOneWidget, reason: 'relation type in the properties');
  });

  testWidgets('the selection is put in a frame; dragging the frame by its title moves what it holds', (tester) async {
    final origin = await pumpBoard(tester);
    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tapAt(origin + const Offset(600, 150));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Put in a frame'));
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

    // Inside the frame, away from its title, a drag selects instead of moving it.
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

  testWidgets('Ctrl+G groups: picked, moved and scaled as one, a second click goes in, Ctrl+Shift+G ungroups', (tester) async {
    final origin = await pumpBoard(tester);
    final state = tester.state<BoardCanvasState>(find.byType(BoardCanvas).first);
    final ids = [for (final n in saved().nodes) n.id];
    Future<void> ctrlG({bool shift = false}) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tapAt(origin + const Offset(600, 150));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    await ctrlG();
    final group = saved().nodes.first.group;
    expect(group, isNotNull);
    expect([for (final n in saved().nodes) n.group], [group, group]);
    expect(saved().nodes.where((n) => n.type == BoardNodeType.frame), isEmpty, reason: 'no frame');
    expect(ws.undoLabel, 'Group');

    // A click on one picks both, and dragging it moves both.
    await tester.tapAt(origin + const Offset(450, 600));
    await tester.pumpAndSettle();
    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pumpAndSettle();
    expect(state.selection, ids.toSet());
    // (Away from the click, which would make a double-click.)
    await tester.dragFrom(origin + const Offset(250, 180), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect([for (final n in saved().nodes) n.y], [200.0, 200.0]);

    // Its corner scales the whole of it: places, sizes and words.
    final corner = origin + const Offset(740 + 6, 360 + 6);
    final gesture = await tester.startGesture(corner, kind: PointerDeviceKind.mouse);
    await gesture.moveTo(corner + const Offset(100, 20));
    await gesture.moveTo(corner + const Offset(640, 160));
    await gesture.up();
    await tester.pumpAndSettle();
    final scaled = saved().nodes;
    expect(
      [for (final n in scaled) (n.x, n.y, n.w, n.h)],
      [(100.0, 200.0, 480.0, 320.0), (900.0, 200.0, 480.0, 320.0)],
    );
    expect(ws.undoLabel, 'Scale group');
    ws.undo();
    await tester.pumpAndSettle();

    // A second click picks the one clicked alone.
    await tester.tapAt(origin + const Offset(600, 250));
    await tester.pumpAndSettle();
    expect(state.selection, {ids[1]});

    // Ctrl+Shift+G ungroups.
    await tester.tapAt(origin + const Offset(200, 250));
    await tester.pumpAndSettle();
    expect(state.selection, ids.toSet());
    await ctrlG(shift: true);
    expect([for (final n in saved().nodes) n.group], [null, null]);
    await tester.tapAt(origin + const Offset(450, 600));
    await tester.pumpAndSettle();
    await tester.tapAt(origin + const Offset(200, 250));
    await tester.pumpAndSettle();
    expect(state.selection, {ids[0]});
  });

  testWidgets('the frame tool frames what it is dragged around, or drops an empty frame', (tester) async {
    final groupTool = find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith('Frame:'));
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
    final origin = await pumpBoard(tester, inspector: true);
    // Curved by default, it still runs straight between side-by-side cards.
    await tester.tapAt(origin + const Offset(420, 180));
    await tester.pump();
    await tester.tap(find.byTooltip('Straight'));
    await tester.pumpAndSettle();
    expect(saved().edges.single.style, BoardEdge.straight);
    await tester.tap(find.byTooltip("Usual: Its relation type's"));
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
    final tag = find.descendant(of: find.byType(BoardCanvas).first, matching: find.text('combat'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(tag));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('combat: Fights and weapons.'), findsOneWidget);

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
    expect(find.text('combat'), findsOneWidget);
    expect(find.text('Decided'), findsOneWidget);
    expect(find.text('decided'), findsNothing, reason: 'the status is a badge, not a tag');
    expect(find.byTooltip('1 open comment thread'), findsOneWidget);

    // A colour set on the card overrides the tag's, and can be reset.
    final origin = tester.getTopLeft(find.byType(BoardCanvas).first);
    await tester.tapAt(origin + const Offset(200, 150));
    await tester.pumpAndSettle();
    ws.inspectorOpen = true;
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Blue'));
    await tester.pumpAndSettle();
    expect(saved().nodes.firstWhere((n) => n.artifact == a.id).color, 'blue');
    await tester.tap(find.byTooltip('Usual: From its tags'));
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
    final card = find.byType(BoardCommentCard);
    await tester.enterText(find.descendant(of: card, matching: find.byType(TextField)), 'Put the boss here');
    // Backspace is the field's, not the board's (which deletes the selection).
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.tap(find.descendant(of: card, matching: find.widgetWithText(FilledButton, 'Comment')));
    await tester.pumpAndSettle();

    final t = project.threadsFor(board.id).single;
    expect((t.pin!.x, t.pin!.y), (300, 600));
    expect(t.comments.single.body, 'Put the boss her');
    // Posted, the card shows the thread, with a reply field.
    expect(find.descendant(of: card, matching: find.text('Reply…')), findsOneWidget);
    await tester.tap(find.byTooltip('Close (Esc)'));
    await tester.pumpAndSettle();
    expect(card, findsNothing);

    final bubble = find.byTooltip('Put the boss her');
    expect(bubble, findsOneWidget);
    await tester.tap(bubble);
    await tester.pumpAndSettle();
    expect(find.descendant(of: card, matching: find.text('Put the boss her', findRichText: true)), findsOneWidget);
    expect(saved().nodes, hasLength(2), reason: 'nothing deleted');

    // The bubble clicked is picked: Delete deletes the thread, not the cards.
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(project.threadsFor(board.id), isEmpty);
    expect(bubble, findsNothing);
    expect(card, findsNothing);
    expect(saved().nodes, hasLength(2));
    expect(ws.undoLabel, 'Delete comment thread');
    ws.undo();
    await tester.pumpAndSettle();
    expect(bubble, findsOneWidget);

    // A thread's card deletes one comment of several, or the whole thread.
    project.comment(threadId: t.id, author: 'user', body: 'Or there');
    await tester.tap(bubble);
    await tester.pumpAndSettle();
    final deleteOne = find.descendant(of: card, matching: find.byTooltip('Delete this comment'));
    expect(deleteOne, findsNWidgets(2));
    await tester.tap(deleteOne.last);
    await tester.pumpAndSettle();
    expect(project.thread(t.id)!.comments.map((c) => c.body), ['Put the boss her']);
    await tester.tap(find.descendant(of: card, matching: find.byTooltip('Delete the thread')));
    await tester.pumpAndSettle();
    expect(project.thread(t.id), isNull);
    expect(card, findsNothing);
  });

  testWidgets('the comment tool pins to what is clicked, or to the empty spot', (tester) async {
    final origin = await pumpBoard(tester);
    final tool = find.byTooltip('Comment: click something to comment on it, or the empty board to pin one there');
    await tester.tap(tool);
    await tester.pump();
    await tester.tapAt(origin + const Offset(600, 200));
    await tester.pumpAndSettle();
    final beta = saved().nodes.singleWhere((n) => n.artifact == b.id);
    final card = find.byType(BoardCommentCard);
    expect(find.descendant(of: card, matching: find.text('On the card “Beta”')), findsOneWidget);
    await tester.enterText(find.descendant(of: card, matching: find.byType(TextField)), 'On Beta');
    await tester.tap(find.descendant(of: card, matching: find.widgetWithText(FilledButton, 'Comment')));
    await tester.pumpAndSettle();
    expect(project.threadsFor(board.id).single.pin!.node, beta.id);
    await tester.tap(find.byTooltip('Close (Esc)'));
    await tester.pumpAndSettle();

    await tester.tap(tool);
    await tester.pump();
    await tester.tapAt(origin + const Offset(400, 650));
    await tester.pumpAndSettle();
    expect(find.descendant(of: card, matching: find.text('On a spot on the board')), findsOneWidget);
    await tester.enterText(find.descendant(of: card, matching: find.byType(TextField)), 'Out here');
    await tester.tap(find.descendant(of: card, matching: find.widgetWithText(FilledButton, 'Comment')));
    await tester.pumpAndSettle();
    final out = project.threadsFor(board.id).singleWhere((t) => t.pin?.node == null);
    expect((out.pin!.x, out.pin!.y), (400, 650));
    expect(project.threadsFor(board.id).map((t) => t.comments.single.body), containsAll(['On Beta', 'Out here']));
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
    project.setFields(a.id, type: 'idea', values: {'area': ['lore']});
    expect(topicOf(project, project.require(a.id)), isNull, reason: 'no colour');
    project.setFields(a.id, values: {'area': ['lore', 'combat']});
    expect(topicOf(project, project.require(a.id))?.$1, 'area:combat');
    expect(topicOf(project, project.require(a.id))?.$2, const Color(0xFFD9534F));
    project.updateArtifact(a.id, tags: ['boss']);
    expect(topicOf(project, project.require(a.id))?.$1, '#boss');
  });
}
