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

  testWidgets('dragging into a tied column swaps the tags', (tester) async {
    final k = project.createArtifact(
      title: 'Questions',
      kind: ArtifactKind.kanban,
      kanbanTemplate: KanbanTemplate.questions,
    );
    final q = project.ask('Parry arrows?');
    final other = project.ask('Two-handed parry?');
    project.answer(other.id);
    await pumpApp(tester, k.id);
    expect(find.text('Tied columns show documents'), findsOneWidget);

    final from = tester.getCenter(find.text('Parry arrows?').last);
    final to = tester.getCenter(find.text('Two-handed parry?').last);
    final gesture = await tester.startGesture(from);
    await gesture.moveBy(const Offset(10, 0));
    await tester.pump();
    await gesture.moveTo(to - const Offset(0, 12));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(project.require(q.id).tags, [BuiltInTag.answered]);
    expect(project.readKanban(k.id).column('Answered')!.cards, [q.id, other.id]);
    expect(project.readKanban(k.id).column('Open')!.cards, isEmpty);

    // Tie a new column from its menu.
    await tester.tap(find.byTooltip('Column').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Untie from #question'));
    await tester.pumpAndSettle();
    expect(project.readKanban(k.id).column('Open')!.tag, isNull);
  });

  testWidgets('a new Kanban can start from the questions template', (tester) async {
    final folder = project.createArtifact(title: 'Combat', kind: ArtifactKind.folder);
    await pumpApp(tester, folder.id);
    await tester.tap(find.text('New'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kanban').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)).first, 'Combat questions');
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Questions')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    final k = project.artifacts.singleWhere((a) => a.title == 'Combat questions');
    final kb = project.readKanban(k.id);
    expect(kb.scope.folder, folder.id);
    expect(kb.columnTags, [BuiltInTag.question, BuiltInTag.answered, BuiltInTag.decided]);
    expect(find.text('in Combat'), findsOneWidget);
  });
}
