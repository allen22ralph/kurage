import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/jellyfin/items.dart';
import '../../core/seerr/seerr_api.dart';
import 'missing_seasons.dart';
import 'seerr_providers.dart';
import 'widgets/seerr_widgets.dart';

/// Titles like this one that aren't on the server, from Seerr (TMDB's
/// recommendations). Empty when not signed in to Seerr.
final seerrNotInLibraryProvider = FutureProvider.autoDispose.family<List<SeerrMedia>, SeerrKey>((ref, key) async {
  final api = ref.watch(seerrApiProvider);
  if (api == null || ref.watch(seerrAccountProvider).value == null) return const [];
  final recs = await api.recommendations(key.type, key.tmdbId);
  // Seerr's sync can miss titles that are there; the library index catches them.
  final index = await ref.watch(libraryTmdbIndexProvider.future).catchError((Object _) => const <String, String>{});
  return [
    for (final m in recs)
      if (serverItemFor(m, index) == null &&
          m.status != SeerrMediaStatus.available &&
          m.status != SeerrMediaStatus.partiallyAvailable)
        m,
  ];
}, retry: (_, _) => null);

/// A show's or film's page: "Not in your library", titles like it to
/// request. Nothing without Seerr, without a TMDB id, or when every
/// recommendation is already on the server.
class SeerrRecommendationsRow extends ConsumerWidget {
  const SeerrRecommendationsRow({super.key, required this.item});

  final BaseItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final type = switch (item.type) {
      ItemType.series => SeerrMediaType.tv,
      ItemType.movie => SeerrMediaType.movie,
      _ => null,
    };
    final tmdbId = tmdbIdOf(item);
    if (type == null || tmdbId == null || ref.watch(seerrAccountProvider).value == null) {
      return const SizedBox.shrink();
    }
    final items = ref.watch(seerrNotInLibraryProvider((type: type, tmdbId: tmdbId)));
    // A failed lookup stays quiet here: this row is extra, not the page.
    if (items.hasError && !items.hasValue) return const SizedBox.shrink();
    return SeerrMediaRow(
      title: 'Not in your library',
      subtitle: 'Like ${item.name}, to request',
      items: items,
    );
  }
}
