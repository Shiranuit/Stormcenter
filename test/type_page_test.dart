import 'dart:io';

import 'package:stormcenter/app/app_state.dart';
import 'package:stormcenter/app/settings.dart';
import 'package:stormcenter/app/theme.dart';
import 'package:stormcenter/state/workspace.dart';
import 'package:stormcenter/ui/style.dart';
import 'package:stormcenter/ui/type_page.dart';
import 'package:stormcenter/ui/workspace_screen.dart';
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  test('every icon a type can choose is drawn by the app', () {
    expect([for (final n in typeIconNames) if (iconNamed(n) == null) n], isEmpty);
  });

  late Directory dir;
  late Project project;
  late Workspace ws;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stormcenter_types');
    project = Project.create(p.join(dir.path, 'proj'), name: 'Types test');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pumpField(WidgetTester tester, String template, String field) async {
    tester.view.physicalSize = const Size(1700, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ws = Workspace(project, onError: (m) => m.startsWith('Undid') ? null : fail(m));
    addTearDown(ws.dispose);
    ws.openField(template, field);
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

  TypeDef idea() => project.schema.types['idea']!;

  /// The middle of status [value] (null: Any) on screen.
  Offset at(WidgetTester tester, String? value) {
    final box = find.byType(StatusMachine);
    final rect = StatusMachine.statusRect(idea(), tester.getSize(box).width, value)!;
    return tester.getTopLeft(box) + rect.center;
  }

  testWidgets('the moves are a rule on the status: drawn, added by dragging, and edited', (tester) async {
    await pumpField(tester, 'idea', 'status');
    expect(find.byType(FieldPanel), findsOneWidget);
    expect(idea().transitions, isNull, reason: 'ideas start with any move');

    // A moves rule, made from the status page: any move, drawn, is a move
    // from Any to each.
    await tester.ensureVisible(find.text('Add a rule'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a rule'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Moves between values'));
    await tester.pumpAndSettle();
    expect(find.byType(RulePage), findsOneWidget);
    expect(ws.openedRule?.kind, RuleKind.moves);
    expect([for (final m in idea().transitions!) '${m.from.join(',')}>${m.to}'], [
      for (final s in idea().statuses) '>${s.value}',
    ]);

    // A drag from one status to another adds a move, then selected.
    final gesture = await tester.startGesture(at(tester, 'proposal'));
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    await gesture.moveTo(at(tester, 'decided'));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    final added = idea().transitions!.last;
    expect((added.from.join(','), added.to, added.label), ('proposal', 'decided', 'Mark as decided'));
    expect(find.text('Move: Mark as decided'), findsOneWidget);

    await tester.tap(find.byType(Checkbox).last);
    await tester.pumpAndSettle();
    expect(idea().transitions!.last.requires, 'answer');

    // A status clicked is edited; removed, its moves go.
    await tester.tapAt(at(tester, 'decided'));
    await tester.pumpAndSettle();
    expect(find.text('Status: Decided'), findsOneWidget);
    await tester.tap(find.text('Remove status'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(idea().status('decided'), isNull);
    expect(idea().transitions!.where((m) => m.to == 'decided'), isEmpty);
    expect(ws.undoLabel, 'Remove status');
  });

  test('a status removed leaves the moves from it, and fresh values are free', () {
    const t = TypeDef(
      key: 'x',
      statuses: [FieldOption('a'), FieldOption('b'), FieldOption('c')],
      initial: 'b',
      transitions: [
        Transition(from: ['a'], to: 'b', label: 'ab'),
        Transition(from: ['a', 'c'], to: 'b', label: 'acb'),
        Transition(to: 'c', label: 'any c'),
      ],
    );
    final without = withoutStatus(t, 'a');
    expect([for (final m in without.transitions!) '${m.label}:${m.from.join(',')}'], ['acb:c', 'any c:']);
    expect(withoutStatus(t, 'b').initial, isNull, reason: 'the start goes with its status');
    expect(freshValue(['draft'], 'Draft'), 'draft-2');
    expect(freshValue([], 'Play-tested!'), 'play-tested');
    expect(freshValue([], '42'), 's-42');
  });
}
