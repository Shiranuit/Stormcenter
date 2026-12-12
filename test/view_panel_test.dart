import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:stormcenter/app/app_state.dart';
import 'package:stormcenter/app/settings.dart';
import 'package:stormcenter/app/theme.dart';
import 'package:stormcenter/state/workspace.dart';
import 'package:stormcenter/ui/board/board_settings.dart';
import 'package:stormcenter/ui/document/document_settings.dart';
import 'package:stormcenter/ui/workspace_screen.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

/// The View tab of the side panel on a whiteboard and on a document.
void main() {
  late Directory dir;
  late Project project;
  late Workspace ws;
  late AppState app;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stormcenter_view_panel');
    project = Project.create(p.join(dir.path, 'proj'), name: 'View panel test');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pumpApp(WidgetTester tester, String open) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ws = Workspace(project, onError: (m) => fail(m));
    addTearDown(ws.dispose);
    ws.open(open);
    // Settings of its own: the user's are never written.
    app = AppState(Settings.load(configDir: p.join(dir.path, 'config')));
    await tester.pumpWidget(
      AppScope(
        app: app,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: WorkspaceScope(workspace: ws, child: const WorkspaceScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a whiteboard opens on its settings, which fold questions and straighten connectors', (tester) async {
    final board = project.createArtifact(title: 'Map', kind: ArtifactKind.board);
    await pumpApp(tester, board.id);
    final panel = find.byType(BoardViewPanel);
    expect(panel, findsOneWidget);
    expect(find.descendant(of: panel, matching: find.text('Every card shows.')), findsOneWidget);

    await tester.tap(find.descendant(of: panel, matching: find.text('Fold answered questions')));
    await tester.pumpAndSettle();
    expect(project.readBoard(board.id).foldAnswered, isTrue);

    await tester.tap(find.descendant(of: panel, matching: find.text('Straight')));
    await tester.pumpAndSettle();
    expect(project.readBoard(board.id).edgeStyle, BoardEdge.straight);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a document opens on its links; Layout shows its view settings', (tester) async {
    final doc = project.createArtifact(title: 'Parry', body: 'Block with a shield.');
    await pumpApp(tester, doc.id);
    expect(find.byType(DocumentViewPanel), findsNothing);

    await tester.tap(find.text('Layout'));
    await tester.pumpAndSettle();
    final panel = find.byType(DocumentViewPanel);
    expect(panel, findsOneWidget);
    await tester.tap(find.descendant(of: panel, matching: find.text('Full width')));
    await tester.pumpAndSettle();
    expect(app.settings.fullWidth, isTrue);
    await tester.tap(find.descendant(of: panel, matching: find.text('In the side panel')));
    await tester.pumpAndSettle();
    expect(app.settings.propertiesInPanel, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
