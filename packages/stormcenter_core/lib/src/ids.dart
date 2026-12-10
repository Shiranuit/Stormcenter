import 'dart:math';

final _random = Random.secure();

// Crockford base32 without the letters that are easy to misread (i, l, o, u).
const _alphabet = '0123456789abcdefghjkmnpqrstvwxyz';

/// Random lowercase id. 8 chars (40 bits) is ample for one person's project;
/// callers that need uniqueness re-roll on collision.
String newId([int length = 8]) => String.fromCharCodes(
  List.generate(
    length,
    (_) => _alphabet.codeUnitAt(_random.nextInt(_alphabet.length)),
  ),
);

String newAnchor() => newId(6);

String slugify(String text, {int maxLength = 48}) {
  final slug = text
      .toLowerCase()
      .replaceAll(RegExp(r"['’]"), '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.isEmpty) return 'untitled';
  if (slug.length <= maxLength) return slug;
  final cut = slug.substring(0, maxLength);
  final lastDash = cut.lastIndexOf('-');
  return lastDash > maxLength ~/ 2 ? cut.substring(0, lastDash) : cut;
}

String nowIso() => DateTime.now().toUtc().toIso8601String();
