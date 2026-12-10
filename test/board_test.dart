import 'dart:io';

import 'package:stormcenter/app/app_state.dart';
import 'package:stormcenter/app/settings.dart';
import 'package:stormcenter/app/theme.dart';
import 'package:stormcenter/state/workspace.dart';
import 'package:stormcenter/ui/board/board_canvas.dart';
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
    ws = Workspace(project, onError: (m) => fail(m));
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
}
