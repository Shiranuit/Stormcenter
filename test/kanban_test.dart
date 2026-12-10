import 'dart:io';

import 'package:stormcenter/app/app_state.dart';
import 'package:stormcenter/app/settings.dart';
import 'package:stormcenter/app/theme.dart';
import 'package:stormcenter/state/workspace.dart';
import 'package:stormcenter/ui/workspace_screen.dart';
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late Project project;
  late Workspace ws;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stormcenter_kanban');
    project = Project.create(p.join(dir.path, 'proj'), name: 'Kanban test');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pumpApp(WidgetTester tester, String open) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ws = Workspace(project, onError: (m) => fail(m));
    addTearDown(ws.dispose);
    ws.open(open);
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

  testWidgets('dragging a card to another column moves it there', (tester) async {
    final k = project.createArtifact(title: 'Priorities', kind: ArtifactKind.kanban);
    final a = project.createArtifact(title: 'Alpha idea');
    final b = project.createArtifact(title: 'Beta idea');
    project.placeOnKanban(k.id, a.id);
    project.placeOnKanban(k.id, b.id, column: 'Next');
    await pumpApp(tester, k.id);

    final from = tester.getCenter(find.text('Alpha idea').last);
    final to = tester.getCenter(find.text('Beta idea').last);
    final gesture = await tester.startGesture(from);
    await gesture.moveBy(const Offset(10, 0));
    await tester.pump();
    await gesture.moveTo(to - const Offset(0, 12));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    final kanban = project.readKanban(k.id);
    expect(kanban.column('Now')!.cards, isEmpty);
    expect(kanban.column('Next')!.cards, [a.id, b.id], reason: 'dropped above Beta');
    expect(ws.undoLabel, 'Move card');
  });

  testWidgets('cards show built-in tags and open on tap', (tester) async {
    final k = project.createArtifact(title: 'Priorities', kind: ArtifactKind.kanban);
    final q = project.createArtifact(title: 'Open question', tags: [BuiltInTag.question], body: 'Why though?\n');
    project.placeOnKanban(k.id, q.id);
    await pumpApp(tester, k.id);

    expect(find.text('Why though?'), findsOneWidget);
    expect(find.byIcon(Icons.help_outline_rounded), findsWidgets);
    await tester.tap(find.text('Open question').last);
    await tester.pumpAndSettle();
    expect(ws.selected, q.id);
  });
}
