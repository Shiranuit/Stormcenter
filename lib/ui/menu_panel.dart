import 'package:material_ui/material_ui.dart';

/// The pieces of a settings panel in a popover: a header (with a way
/// back to the page before), a search box, sections with a title and an
/// action, rows with an icon, a value and a way further in, switches and
/// short notes on what a setting does.

/// A page's title, with a back arrow when the page was opened from
/// another, and a close button.
class PanelHeader extends StatelessWidget {
  const PanelHeader({super.key, required this.title, this.onBack, this.onClose});
  final String title;
  final VoidCallback? onBack;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget button(IconData icon, String tip, VoidCallback onTap) => IconButton(
      tooltip: tip,
      onPressed: onTap,
      visualDensity: VisualDensity.compact,
      iconSize: 18,
      color: scheme.onSurfaceVariant,
      icon: Icon(icon),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(onBack == null ? 14 : 4, 6, 4, 2),
      child: Row(
        children: [
          if (onBack != null) button(Icons.arrow_back_rounded, 'Back', onBack!),
          Expanded(
            child: Text(
              title,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ),
          if (onClose != null) button(Icons.close_rounded, 'Close', onClose!),
        ],
      ),
    );
  }
}

/// A search box at the top of a list.
class PanelSearch extends StatelessWidget {
  const PanelSearch({super.key, required this.hint, required this.onChanged, this.onSubmitted});
  final String hint;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      child: TextField(
        autofocus: true,
        style: const TextStyle(fontSize: 13),
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          prefixIcon: Icon(Icons.search_rounded, size: 17, color: scheme.onSurfaceVariant),
          prefixIconConstraints: const BoxConstraints(minWidth: 34),
          filled: true,
          fillColor: scheme.surfaceContainerHighest,
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: scheme.primary),
          ),
        ),
      ),
    );
  }
}

/// A section's title, small and muted, with an optional action on its
/// right ("Hide all").
class PanelSection extends StatelessWidget {
  const PanelSection(this.title, {super.key, this.action, this.onAction});
  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
            ),
          ),
          if (action != null)
            PanelInk(
              radius: 4,
              onTap: onAction,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(action!, style: TextStyle(fontSize: 12, color: scheme.primary)),
              ),
            ),
        ],
      ),
    );
  }
}

/// A short note on what the page's settings do.
class PanelNote extends StatelessWidget {
  const PanelNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
    child: Text(
      text,
      style: TextStyle(fontSize: 12, height: 1.35, color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// One row: an icon, a label (and a line under it), a value on the right,
/// then [trailing], a check when [selected], or a chevron when it leads to
/// a page of its own ([more]).
class PanelRow extends StatelessWidget {
  const PanelRow({
    super.key,
    required this.label,
    this.icon,
    this.leading,
    this.iconColor,
    this.description,
    this.value,
    this.trailing,
    this.selected = false,
    this.more = false,
    this.danger = false,
    this.dimmed = false,
    this.tooltip,
    this.onTap,
  });

  final String label;
  final IconData? icon;

  /// In place of [icon]: a dot, a drag handle (sized by itself; an
  /// icon takes 20 wide).
  final Widget? leading;
  final Color? iconColor;
  final String? description;
  final String? value;
  final Widget? trailing;
  final bool selected;
  final bool more;
  final bool danger;

  /// Muted, for something hidden or off.
  final bool dimmed;
  final String? tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = danger ? scheme.error : (dimmed ? scheme.onSurfaceVariant : scheme.onSurface);
    Widget row = PanelInk(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 34),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Row(
            children: [
              if (leading != null || icon != null) ...[
                leading ??
                    SizedBox(
                      width: 20,
                      child: Center(
                        child: Icon(
                          icon,
                          size: 17,
                          color: danger ? scheme.error : iconColor ?? scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: color),
                    ),
                    if (description != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                          description!,
                          style: TextStyle(fontSize: 11.5, height: 1.3, color: scheme.onSurfaceVariant),
                        ),
                      ),
                  ],
                ),
              ),
              if (value != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 140),
                    child: Text(
                      value!,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ),
              ?trailing,
              if (selected)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Icon(Icons.check_rounded, size: 17, color: scheme.primary),
                ),
              if (more) Icon(Icons.chevron_right_rounded, size: 18, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
    if (tooltip != null) row = Tooltip(message: tooltip!, waitDuration: const Duration(milliseconds: 500), child: row);
    return Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: row);
  }
}

/// Something to click in a panel, lit up under the mouse. It carries its
/// own (transparent) Material, so the highlight shows over a coloured
/// panel too, not drawn on a Material behind it and hidden.
class PanelInk extends StatelessWidget {
  const PanelInk({super.key, required this.child, this.onTap, this.radius = 6});
  final Widget child;
  final VoidCallback? onTap;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        hoverColor: scheme.onSurface.withValues(alpha: 0.08),
        highlightColor: scheme.onSurface.withValues(alpha: 0.10),
        splashColor: scheme.onSurface.withValues(alpha: 0.06),
        onTap: onTap,
        child: child,
      ),
    );
  }
}

/// A row with a switch.
class PanelSwitch extends StatelessWidget {
  const PanelSwitch({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.icon,
    this.description,
  });
  final String label;
  final IconData? icon;
  final String? description;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => PanelRow(
    label: label,
    icon: icon,
    description: description,
    onTap: () => onChanged(!value),
    trailing: SizedBox(
      height: 22,
      child: FittedBox(
        child: Switch(value: value, onChanged: onChanged),
      ),
    ),
  );
}

/// An eye to show or hide something in a list.
class PanelEye extends StatelessWidget {
  const PanelEye({super.key, required this.shown, required this.onTap});
  final bool shown;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: shown ? 'Hide' : 'Show',
      visualDensity: VisualDensity.compact,
      iconSize: 17,
      onPressed: onTap,
      icon: Icon(
        shown ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        color: shown ? scheme.onSurface : scheme.onSurfaceVariant,
      ),
    );
  }
}

/// A divider between parts of a panel.
class PanelDivider extends StatelessWidget {
  const PanelDivider({super.key});

  @override
  Widget build(BuildContext context) =>
      const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Divider(height: 1));
}
