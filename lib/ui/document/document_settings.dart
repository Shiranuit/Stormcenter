import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../menu_panel.dart';

/// A document's view settings in the side panel: where its properties
/// show and how wide its page is. They hold for every document and are
/// kept between sessions.
class DocumentViewPanel extends StatelessWidget {
  const DocumentViewPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final layout = AppScope.pageLayout(context);
    final app = AppScope.read(context);
    return ListView(
      padding: const EdgeInsets.only(top: 4, bottom: 16),
      children: [
        const PanelSection('Properties'),
        const PanelNote('Where a document\'s type, status and fields show.'),
        PanelRow(
          icon: Icons.vertical_align_top_rounded,
          label: 'In the page',
          description: 'Under the title, above the text',
          selected: !layout.panel,
          onTap: () => app.setPageLayout(propertiesInPanel: false),
        ),
        PanelRow(
          icon: Icons.view_sidebar_outlined,
          label: 'In the side panel',
          description: 'At the top of the Links tab, leaving the page to the text',
          selected: layout.panel,
          onTap: () => app.setPageLayout(propertiesInPanel: true),
        ),
        const PanelDivider(),
        const PanelSection('Width'),
        PanelRow(
          icon: Icons.article_outlined,
          label: 'Reading column',
          description: 'Lines short enough to read easily, centred',
          selected: !layout.full,
          onTap: () => app.setPageLayout(fullWidth: false),
        ),
        PanelRow(
          icon: Icons.width_full_outlined,
          label: 'Full width',
          description: 'The text uses the whole page: for wide tables and pictures',
          selected: layout.full,
          onTap: () => app.setPageLayout(fullWidth: true),
        ),
        const PanelNote('These hold for every document and are kept between sessions.'),
      ],
    );
  }
}
