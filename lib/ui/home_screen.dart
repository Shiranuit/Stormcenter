import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import 'clipped_text.dart';

/// Shown when no project is open.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _path = TextEditingController();

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  void _openPath(String path) {
    final error = AppScope.read(context).openProject(path.trim());
    if (error != null) showMessage(error);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final recent = app.settings.recentProjects;

    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(32),
            children: [
              Row(
                children: [
                  Image.asset('assets/icon.png', width: 40, height: 40, filterQuality: FilterQuality.medium),
                  const SizedBox(width: 12),
                  Text('Stormcenter', style: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.6)),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Branch ideas, park questions, link everything, and think it through with your AI agent.',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 28),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: () => openProjectFlow(context),
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: const Text('Open project…'),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: () => newProjectFlow(context),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('New project…'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _path,
                decoration: InputDecoration(
                  hintText: 'Or paste a project folder path and press Enter',
                  prefixIcon: const Icon(Icons.terminal_rounded, size: 18),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onSubmitted: _openPath,
              ),
              if (recent.isNotEmpty) ...[
                const SizedBox(height: 28),
                Text(
                  'RECENT',
                  style: TextStyle(fontSize: 11, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 6),
                for (final path in recent)
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                    leading: const Icon(Icons.folder_outlined, size: 18),
                    title: Text(path.split(Platform.pathSeparator).last),
                    subtitle: ClippedText(path, maxLines: 1),
                    onTap: () => _openPath(path),
                    trailing: IconButton(
                      tooltip: 'Remove from list',
                      iconSize: 16,
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => setState(() => app.settings.removeRecent(path)),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
