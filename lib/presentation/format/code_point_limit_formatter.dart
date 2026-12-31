import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Caps a text field at [maxLength] Unicode code points.
///
/// `TextField.maxLength` counts graphemes, but Postgres `char_length` — and so
/// every length CHECK in the schema — counts code points. A family emoji is one
/// grapheme and five code points, so a field limited by graphemes alone lets
/// through text the database then rejects. This formatter closes that gap.
///
/// Text is only ever cut between graphemes, so an emoji is never left half-typed.
class CodePointLengthLimitingFormatter extends TextInputFormatter {
  final int maxLength;

  const CodePointLengthLimitingFormatter(this.maxLength);

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.runes.length <= maxLength) return newValue;
    // Already full: refuse the edit rather than dropping text from the end,
    // which would be surprising when typing in the middle.
    if (oldValue.text.runes.length >= maxLength) return oldValue;

    final kept = StringBuffer();
    var used = 0;
    for (final grapheme in newValue.text.characters) {
      final size = grapheme.runes.length;
      if (used + size > maxLength) break;
      kept.write(grapheme);
      used += size;
    }
    final text = kept.toString();
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: newValue.selection.baseOffset.clamp(0, text.length),
      ),
    );
  }
}
