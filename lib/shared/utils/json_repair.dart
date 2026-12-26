import 'dart:convert';

import 'package:json_repair_flutter/json_repair_flutter.dart';

/// Tries to extract a JSON value from [text] by testing multiple
/// candidate substrings in order of specificity:
///
/// 1. The raw trimmed text as-is.
/// 2. Content inside ```(json) ... ``` fence blocks (all matches).
/// 3. The outermost `{…}` or `[…]` bracket pair via regex.
///
/// The first candidate that [repairJson] can parse is returned.
/// Returns `null` if no candidate parses — the caller decides how
/// to handle absence.
Object? tryExtractJson(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  for (final candidate in _jsonCandidates(trimmed)) {
    try {
      return repairJson(candidate);
    } catch (_) {
      try {
        return jsonDecode(candidate);
      } catch (_) {
        // Try the next candidate.
      }
    }
  }
  return null;
}

/// Yields candidate JSON substrings from [text] in priority order:
/// raw text → fenced blocks → outermost bracket pair.
Iterable<String> _jsonCandidates(String text) sync* {
  yield text;
  final fencedJson = RegExp(
    r'```(?:json)?\s*([\s\S]*?)```',
    caseSensitive: false,
  );
  for (final match in fencedJson.allMatches(text)) {
    final candidate = match.group(1)?.trim();
    if (candidate != null && candidate.isNotEmpty) {
      yield candidate;
    }
  }
  final rawJson = RegExp(r'(\{[\s\S]*\}|\[[\s\S]*\])');
  final rawMatch = rawJson.firstMatch(text);
  final candidate = rawMatch?.group(1)?.trim();
  if (candidate != null && candidate.isNotEmpty) {
    yield candidate;
  }
}
