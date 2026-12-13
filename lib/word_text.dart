import 'package:flutter/widgets.dart';

final _hangulBoundary = RegExp(
  r'[\uac00-\ud7a3](?=[\uac00-\ud7a3A-Za-z0-9])|[A-Za-z0-9](?=[\uac00-\ud7a3])',
);

String keepHangulWordsTogether(String text) => text.replaceAllMapped(
  _hangulBoundary,
  (match) => '${match[0]!}\u2060',
);

/// Apply break hints only to rendered text. Keep the original spoken label.
class WordText extends StatelessWidget {
  const WordText(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.overflow,
    this.maxLines,
  });

  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final TextOverflow? overflow;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final display = SelectionContainer.maybeOf(context) == null
        ? keepHangulWordsTogether(data)
        : data;
    return Text(
      display,
      semanticsLabel: display == data ? null : data,
      style: style,
      textAlign: textAlign,
      overflow: overflow,
      maxLines: maxLines,
    );
  }
}
