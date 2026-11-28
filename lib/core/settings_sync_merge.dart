import 'dart:convert';

/// Settings as synced: key → JSON-encoded value (a bool, number, string or
/// list of strings), as kept in the account's display preferences.
typedef SyncedSettings = Map<String, String>;

/// The result of merging this device's settings with the account's.
class SyncMerge {
  const SyncMerge({required this.merged, required this.toApply, required this.toRemove});

  /// What both should hold now (and the next merge's base).
  final SyncedSettings merged;

  /// Keys to write on this device (changed on the account meanwhile).
  final SyncedSettings toApply;

  /// Keys to remove on this device (removed on the account meanwhile).
  final Set<String> toRemove;

  bool changesRemote(SyncedSettings remote) => !_sameMap(merged, remote);
}

/// Three-way merge of this device's settings ([local]) with the account's
/// ([remote]), from what both held at the last sync ([base]).
///
/// - Changed on one side only: that side's value.
/// - Changed on both: this device's (the one just used).
/// - Never synced before ([base] null): the account's, where it has one, so
///   a new device takes on the account's setup rather than overwriting it
///   with its defaults; this device's settings fill in the rest.
SyncMerge mergeSettings({required SyncedSettings local, required SyncedSettings remote, SyncedSettings? base}) {
  final merged = <String, String>{};
  final keys = {...local.keys, ...remote.keys, ...?base?.keys};
  for (final key in keys) {
    final l = local[key];
    final r = remote[key];
    final String? value;
    if (base == null) {
      value = r ?? l;
    } else {
      final b = base[key];
      if (l == b) {
        value = r; // unchanged here: the account's (changed there, or not)
      } else {
        value = l; // changed here: kept (also when changed there too)
      }
    }
    if (value != null) merged[key] = value;
  }
  return SyncMerge(
    merged: merged,
    toApply: {
      for (final e in merged.entries)
        if (local[e.key] != e.value) e.key: e.value,
    },
    toRemove: {
      for (final key in local.keys)
        if (!merged.containsKey(key)) key,
    },
  );
}

bool _sameMap(Map<String, String> a, Map<String, String> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

/// [value] as kept in the account: JSON.
String encodeSetting(Object value) => jsonEncode(value);

/// Back from JSON: a bool, int, double, String or `List<String>`; null when
/// it isn't one of those.
Object? decodeSetting(String raw) {
  final Object? value;
  try {
    value = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  return switch (value) {
    final bool b => b,
    final int i => i,
    final double d => d,
    final String s => s,
    final List<dynamic> l when l.every((e) => e is String) => l.cast<String>(),
    _ => null,
  };
}
