import 'package:flutter/material.dart';
import '../core/constants/app_colors.dart';

/// Zero-dependency, RTL/LTR-aware Markdown renderer tailored for AgriSmart RAG
/// chat responses. Supports:
/// - Headings (#, ##, ###)
/// - Numbered lists (1. ...)
/// - Bullet points (-, *, •)
/// - Blockquotes (> ...)
/// - Horizontal dividers (---)
/// - Inline bold (**...**), italic (*...*), and inline citation badges ([DOC-ID, p. N])
/// Never leaves raw Markdown markers like ** or ### visible in rendered text.
class RagMarkdownText extends StatelessWidget {
  final String data;
  final Color textColor;
  final double fontSize;
  final String fontFamily;

  const RagMarkdownText({
    super.key,
    required this.data,
    this.textColor = AppColors.textPrimary,
    this.fontSize = 14,
    this.fontFamily = 'Saudi',
  });

  static TextDirection detectDirection(String text) {
    final arCount = RegExp(r'[\u0600-\u06FF]').allMatches(text).length;
    final enCount = RegExp(r'[A-Za-z]').allMatches(text).length;
    return arCount >= enCount ? TextDirection.rtl : TextDirection.ltr;
  }

  /// Parses inline **bold**, *italic*, and [DOC-ID, p. N] citation tokens.
  static List<InlineSpan> parseInlineSpans(
    String line, {
    required TextStyle baseStyle,
  }) {
    final tokenRegex = RegExp(
      r'(\*\*[^*\n]+\*\*)|(\[([A-Z]+-[A-Z]+-\d+(?:\s*[,،]\s*(?:p\.?|ص\.?)\s*\d+)?)\])|(\*[^*\n]+\*)',
    );
    final spans = <InlineSpan>[];
    int cursor = 0;

    for (final m in tokenRegex.allMatches(line)) {
      if (m.start > cursor) {
        final plain = _stripStrayMarkers(line.substring(cursor, m.start));
        if (plain.isNotEmpty) {
          spans.add(TextSpan(text: plain, style: baseStyle));
        }
      }

      if (m.group(1) != null) {
        // Bold **...**
        final inner = m.group(1)!.substring(2, m.group(1)!.length - 2);
        spans.add(TextSpan(
          text: inner,
          style: baseStyle.copyWith(fontWeight: FontWeight.bold),
        ));
      } else if (m.group(2) != null) {
        // Inline citation [DOC-ID, p. N]
        final citeText = m.group(3)!;
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 2),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: AppColors.primaryLight.withValues(alpha: 0.45),
                width: 0.8,
              ),
            ),
            child: Text(
              citeText,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                fontSize: (baseStyle.fontSize ?? 14) - 3.5,
                fontWeight: FontWeight.bold,
                color: AppColors.primaryDark,
              ),
            ),
          ),
        ));
      } else if (m.group(4) != null) {
        // Italic *...*
        final inner = m.group(4)!.substring(1, m.group(4)!.length - 1);
        spans.add(TextSpan(
          text: inner,
          style: baseStyle.copyWith(fontStyle: FontStyle.italic),
        ));
      }
      cursor = m.end;
    }

    if (cursor < line.length) {
      final tail = _stripStrayMarkers(line.substring(cursor));
      if (tail.isNotEmpty) {
        spans.add(TextSpan(text: tail, style: baseStyle));
      }
    }

    if (spans.isEmpty) {
      spans.add(TextSpan(text: _stripStrayMarkers(line), style: baseStyle));
    }
    return spans;
  }

  static String _stripStrayMarkers(String s) {
    return s.replaceAll('**', '').replaceAll('__', '');
  }

  @override
  Widget build(BuildContext context) {
    final baseStyle = TextStyle(
      fontFamily: fontFamily,
      fontSize: fontSize,
      height: 1.55,
      color: textColor,
    );

    final lines = data.replaceAll('\r\n', '\n').split('\n');
    final widgets = <Widget>[];

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        if (widgets.isNotEmpty) {
          widgets.add(const SizedBox(height: 6));
        }
        continue;
      }

      // Horizontal rule ---
      if (RegExp(r'^-{3,}$').hasMatch(line)) {
        widgets.add(const Padding(
          padding: EdgeInsets.symmetric(vertical: 6),
          child: Divider(height: 1),
        ));
        continue;
      }

      // Heading (#, ##, ###)
      final headingMatch = RegExp(r'^(#{1,4})\s+(.+)$').firstMatch(line);
      if (headingMatch != null) {
        final level = headingMatch.group(1)!.length;
        final headingText = headingMatch.group(2)!.trim();
        final dir = detectDirection(headingText);
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 4),
          child: Directionality(
            textDirection: dir,
            child: Text.rich(
              TextSpan(
                children: parseInlineSpans(
                  headingText,
                  baseStyle: baseStyle.copyWith(
                    fontSize: level <= 2 ? fontSize + 1.5 : fontSize + 0.5,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryDark,
                  ),
                ),
              ),
            ),
          ),
        ));
        continue;
      }

      // Blockquote (> ...)
      if (line.startsWith('>')) {
        final quoteText = line.replaceFirst(RegExp(r'^>\s*'), '').trim();
        final dir = detectDirection(quoteText);
        widgets.add(Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF8E1),
            borderRadius: BorderRadius.circular(8),
            border: const Border(
              right: BorderSide(color: Color(0xFFF57F17), width: 3),
            ),
          ),
          child: Directionality(
            textDirection: dir,
            child: Text.rich(
              TextSpan(
                children: parseInlineSpans(
                  quoteText,
                  baseStyle: baseStyle.copyWith(
                    fontSize: fontSize - 0.5,
                    color: const Color(0xFF4E342E),
                  ),
                ),
              ),
            ),
          ),
        ));
        continue;
      }

      // Numbered list (1. ... / 1) ...)
      final numMatch = RegExp(r'^(\d+[\.\)])\s+(.+)$').firstMatch(line);
      if (numMatch != null) {
        final marker = numMatch.group(1)!;
        final itemText = numMatch.group(2)!.trim();
        final dir = detectDirection(itemText);
        widgets.add(Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: Directionality(
            textDirection: dir,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$marker ',
                  style: baseStyle.copyWith(
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryDark,
                  ),
                ),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: parseInlineSpans(itemText, baseStyle: baseStyle),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ));
        continue;
      }

      // Bullet point (- ... / * ... / • ...)
      final bulletMatch = RegExp(r'^[-*•]\s+(.+)$').firstMatch(line);
      if (bulletMatch != null) {
        final itemText = bulletMatch.group(1)!.trim();
        final dir = detectDirection(itemText);
        widgets.add(Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: Directionality(
            textDirection: dir,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 7, left: 6, right: 6),
                  child: Container(
                    width: 5.5,
                    height: 5.5,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.primary,
                    ),
                  ),
                ),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: parseInlineSpans(itemText, baseStyle: baseStyle),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ));
        continue;
      }

      // Standard paragraph
      final dir = detectDirection(line);
      widgets.add(Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Directionality(
          textDirection: dir,
          child: Text.rich(
            TextSpan(
              children: parseInlineSpans(line, baseStyle: baseStyle),
            ),
          ),
        ),
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: widgets,
    );
  }
}
