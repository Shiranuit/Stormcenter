import 'dart:io';

import 'package:fvp/fvp.dart' as fvp;
import 'package:material_ui/material_ui.dart';

import 'app/app_state.dart';
import 'app/settings.dart';
import 'app/theme.dart';
import 'dev/driver.dart';
import 'state/workspace.dart';
import 'ui/home_screen.dart';
import 'ui/workspace_screen.dart';

/// Usage: `stormcenter [project-folder]` (or STORMCENTER_PROJECT=...).
void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  // video_player has no Linux backend of its own; fvp (libmdk) provides it.
  fvp.registerWith(options: {'video.decoders': ['FFmpeg']});
  final app = AppState(Settings.load());
  final initial = args.where((a) => !a.startsWith('-')).firstOrNull ??
      Platform.environment['STORMCENTER_PROJECT'];
  String? startupError;
  if (initial != null) startupError = app.openProject(initial);

  runApp(StormcenterApp(app: app));

  if (startupError != null) {
    WidgetsBinding.instance.addPostFrameCallback((_) => showMessage(startupError!));
  }
  final script = Platform.environment['STORMCENTER_DRIVE'];
  if (script != null) runDriver(script, app);
}

class StormcenterApp extends StatelessWidget {
  const StormcenterApp({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      app: app,
      child: MaterialApp(
        title: 'Stormcenter',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: _themeMode(),
        scaffoldMessengerKey: messengerKey,
        navigatorKey: navigatorKey,
        builder: (context, child) => RepaintBoundary(key: screenshotKey, child: child),
        home: const _Root(),
      ),
    );
  }

  static ThemeMode _themeMode() => switch (Platform.environment['STORMCENTER_THEME']) {
    'dark' => ThemeMode.dark,
    'light' => ThemeMode.light,
    _ => ThemeMode.system,
  };
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final workspace = AppScope.of(context).workspace;
    if (workspace == null) return const HomeScreen();
    return WorkspaceScope(
      key: ObjectKey(workspace),
      workspace: workspace,
      child: const WorkspaceScreen(),
    );
  }
}
