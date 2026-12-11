import 'package:material_ui/material_ui.dart';

/// Text cut to [maxLines] with an ellipsis that, when it is cut, shows
/// the whole of it as a tooltip on hover. For titles: a column's, a card's,
/// a row in the tree.
class ClippedText extends StatelessWidget {
  const ClippedText(this.text, {super.key, this.maxLines = 1, this.style, this.textAlign});

  final String text;
  final int maxLines;
  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final shown = Text(text, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style, textAlign: textAlign);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth) return shown;
        final painter = TextPainter(
          text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
          maxLines: maxLines,
          textAlign: textAlign ?? TextAlign.start,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final cut = painter.didExceedMaxLines;
        painter.dispose();
        if (!cut) return shown;
        // Manual: hover alone shows it; no gesture that would compete with
        // dragging a card.
        return Tooltip(
          message: text,
          triggerMode: TooltipTriggerMode.manual,
          waitDuration: const Duration(milliseconds: 400),
          child: shown,
        );
      },
    );
  }
}
