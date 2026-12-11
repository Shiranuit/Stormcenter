import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../state/workspace.dart';
import '../ui/dialogs.dart';
import 'settings.dart';
import '../ui/toast.dart';

final messengerKey = GlobalKey<ScaffoldMessengerState>();
final navigatorKey = GlobalKey<NavigatorState>();

void showMessage(String message) {
  if (navigatorKey.currentState?.overlay case final overlay?) showToastOn(overlay, message);
}

/// Which project is open, plus app-wide preferences.
class AppState extends ChangeNotifier {
  AppState(this.settings);

  final Settings settings;
  Workspace? _workspace;
  Workspace? get workspace => _workspace;

  /// Opens the project at [path]. Returns an error message on failure.
  String? openProject(String path) {
    try {
      final project = Project.open(path);
      _replace(Workspace(project, onError: showMessage));
      settings.addRecent(project.root);
      return null;
    } on ProjectException catch (e) {
      return e.message;
    }
  }

  String? createProject(String path, String name) {
    try {
      final project = Project.create(path, name: name);
      _replace(Workspace(project, onError: showMessage));
      settings.addRecent(project.root);
      return null;
    } on ProjectException catch (e) {
      return e.message;
    }
  }

  void close() => _replace(null);

  /// Where documents show their properties, and how wide they are (see
  /// [Settings.propertiesInPanel], [Settings.fullWidth]).
  void setPageLayout({bool? propertiesInPanel, bool? fullWidth}) {
    settings.setLayout(propertiesInPanel: propertiesInPanel, fullWidth: fullWidth);
    notifyListeners();
  }

  void _replace(Workspace? next) {
    final old = _workspace;
    _workspace = next;
    notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState app, required super.child})
    : super(notifier: app);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Where documents show their properties and how wide they are (the
  /// defaults outside an app, as in tests); rebuilds [context] when they
  /// change.
  static ({bool panel, bool full}) pageLayout(BuildContext context) {
    final app = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
    return (panel: app?.settings.propertiesInPanel ?? false, full: app?.settings.fullWidth ?? false);
  }
}

Future<void> openProjectFlow(BuildContext context) async {
  final app = AppScope.read(context);
  final dir = await getDirectoryPath(confirmButtonText: 'Open');
  if (dir == null || !context.mounted) return;
  if (!Project.isProject(dir)) {
    final ok = await confirm(
      context,
      title: 'Not a Stormcenter project',
      message: '$dir has no project.yaml. Create a new project in this folder?',
      action: 'Create project',
    );
    if (!ok) return;
    final error = app.createProject(dir, p.basename(dir));
    if (error != null) showMessage(error);
    return;
  }
  final error = app.openProject(dir);
  if (error != null) showMessage(error);
}

Future<void> newProjectFlow(BuildContext context) async {
  final app = AppScope.read(context);
  final name = await promptText(
    context,
    title: 'New project',
    hint: 'Name, e.g. "Voxel game"',
    action: 'Choose location…',
  );
  if (name == null || name.trim().isEmpty) return;
  final parent = await getDirectoryPath(confirmButtonText: 'Create here');
  if (parent == null) return;
  final error = app.createProject(p.join(parent, slugify(name)), name.trim());
  if (error != null) showMessage(error);
}
