import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/jellyfin/items.dart';
import '../../core/seerr/seerr_api.dart';
import 'missing_seasons.dart';
import 'seerr_providers.dart';
import 'widgets/seerr_widgets.dart';

/// TMDB's Animation genre.
const _animation = 16;

/// Whether [d] is anime: TMDB's anime keyword (as Seerr decides it), or
/// Japanese animation.
bool isAnimeTitle(SeerrDetails d) =>
    d.isAnime || (d.originalLanguage == 'ja' && d.genres.any((g) => g.id == _animation));

/// Whether a recommendation is anime, by what the result says: Animation
/// and Japanese (a result without a language passes on the genre alone).
bool isAnimeResult(SeerrMedia m) =>
    (m.genreIds?.contains(_animation) ?? false) && (m.originalLanguage == null || m.originalLanguage == 'ja');

/// Titles like this one that aren't on the server, from Seerr (TMDB's
/// recommendations). For an anime, only anime: TMDB's picks follow what
/// people watch together and bring in sitcoms and dramas. Empty when not
/// signed in to Seerr.
final seerrNotInLibraryProvider = FutureProvider.autoDispose.family<List<SeerrMedia>, SeerrKey>((ref, key) async {
  final api = ref.watch(seerrApiProvider);
  if (api == null || ref.watch(seerrAccountProvider).value == null) return const [];
  final details = await ref.watch(seerrDetailsProvider(key).future).then<SeerrDetails?>((d) => d, onError: (Object _) => null);
  final anime = details != null && isAnimeTitle(details);
  var recs = await api.recommendations(key.type, key.tmdbId);
  if (anime) {
    // Filtering leaves fewer: a second page makes up the row.
    final more = await api.recommendations(key.type, key.tmdbId, page: 2).catchError((Object _) => const <SeerrMedia>[]);
    final seen = <int>{};
    recs = [
      for (final m in [...recs, ...more])
        if (isAnimeResult(m) && seen.add(m.tmdbId)) m,
    ];
  }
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
