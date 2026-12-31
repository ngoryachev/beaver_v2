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

    // Whatever the edit kept of the old text stays; only the inserted part is
    // cut to what still fits. So typing into a full field does nothing, and a
    // paste — over a selection too — goes in as far as there is room.
    final before = oldValue.text.runes.toList();
    final after = newValue.text.runes.toList();
    var prefix = 0;
    while (prefix < before.length &&
        prefix < after.length &&
        before[prefix] == after[prefix]) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < before.length - prefix &&
        suffix < after.length - prefix &&
        before[before.length - 1 - suffix] ==
            after[after.length - 1 - suffix]) {
      suffix++;
    }
    final head = String.fromCharCodes(after.sublist(0, prefix));
    final tail = String.fromCharCodes(after.sublist(after.length - suffix));
    final inserted = String.fromCharCodes(
      after.sublist(prefix, after.length - suffix),
    );

    final room = maxLength - prefix - suffix;
    final kept = StringBuffer();
    var used = 0;
    for (final grapheme in inserted.characters) {
      final size = grapheme.runes.length;
      if (used + size > room) break;
      kept.write(grapheme);
      used += size;
    }
    final middle = kept.toString();
    return TextEditingValue(
      text: '$head$middle$tail',
      selection: TextSelection.collapsed(offset: head.length + middle.length),
    );
  }
}
