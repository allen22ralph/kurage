import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/jellyfin/items.dart';
import '../../../app/providers.dart';
import '../../../core/jellyfin/library_api.dart';
import '../../downloads/downloads_screen.dart' show downloadMenuEntry;
import '../../library/widgets/action_menu.dart';
import '../../library/widgets/add_to_playlist.dart';
import '../../library/widgets/card_actions.dart' show CardActions;
import '../../library/widgets/delete_item.dart';
import '../../library/depth/detail_parts.dart' show watchedFraction;
import '../../library/item_detail_screen.dart' show formatRuntime;
import '../../library/widgets/item_image.dart';
import '../../../theme/app_tokens.dart';

/// The player's episode list: the show's seasons (and specials), or the
/// playlist it was played from, to pick another episode without leaving
/// the player (the video carries on behind it). A panel down the right
/// side, rounded like the theme's panels; returns the episode picked
/// (null: closed, or the one playing picked).
Future<BaseItem?> showEpisodePanel(
  BuildContext context, {
  required LibraryApi library,
  required BaseItem current,
  String? playlistId,
}) {
  final width = MediaQuery.sizeOf(context).width;
  return showGeneralDialog<BaseItem>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close episodes',
    transitionDuration: const Duration(milliseconds: 220),
    // Light: the video goes on playing behind the panel.
    barrierColor: Colors.black26,
    pageBuilder: (context, _, _) {
      final tokens = context.tokens;
      final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radius.panel),
        side: BorderSide(color: tokens.glass.border),
      );
      return SafeArea(
        child: Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox(
              width: math.min(440, width * 0.92),
              height: double.infinity,
              child: Material(
                color: const Color(0xF2101114),
                shape: shape,
                clipBehavior: Clip.antiAlias,
                child: EpisodePanel(library: library, current: current, playlistId: playlistId),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, _, child) => SlideTransition(
      position: Tween(begin: const Offset(1, 0), end: Offset.zero)
          .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
      child: child,
    ),
  );
}

/// What [showEpisodePanel] shows (public for tests).
class EpisodePanel extends StatefulWidget {
  const EpisodePanel({super.key, required this.library, required this.current, this.playlistId});

  final LibraryApi library;
  final BaseItem current;
  final String? playlistId;

  @override
  State<EpisodePanel> createState() => _EpisodePanelState();
}

/// A tab: a season (or the specials), or the playlist.
typedef _Part = ({String title, Future<List<BaseItem>> Function() load});

class _EpisodePanelState extends State<EpisodePanel> {
  late final Future<(List<_Part>, int)> _parts = _loadParts();
  final _loaded = <int, Future<List<BaseItem>>>{};

  Future<(List<_Part>, int)> _loadParts() async {
    final c = widget.current;
    if (widget.playlistId case final playlist?) {
      return (<_Part>[(title: 'Playlist', load: () => widget.library.getPlaylistItems(playlist))], 0);
    }
    final series = c.seriesId;
    if (series == null) return (const <_Part>[], 0);
    final seasons = await widget.library.getSeasons(series);
    // The seasons in order, then the specials (season 0) after them.
    final ordered = [
      ...seasons.where((s) => (s.indexNumber ?? 1) > 0),
      ...seasons.where((s) => s.indexNumber == 0),
    ];
    final parts = <_Part>[
      for (final s in ordered)
        (
          title: s.indexNumber == 0 ? 'Specials' : s.name,
          load: () => widget.library.getEpisodes(series, seasonId: s.id),
        ),
    ];
    final at = ordered.indexWhere(
      (s) => s.id == c.seasonId || (c.seasonId == null && s.indexNumber == c.parentIndexNumber),
    );
    return (parts, math.max(0, at));
  }

  Future<List<BaseItem>> _episodes(int i, _Part part) => _loaded[i] ??= part.load();

  /// After an episode's menu changed it (watched, deleted): the tab loads
  /// again, keeping its rows on screen meanwhile.
  void _reload(int i, _Part part) {
    if (!mounted) return;
    setState(() {
      _loaded[i] = part.load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<(List<_Part>, int)>(
      future: _parts,
      builder: (context, snap) {
        final header = Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.current.seriesName ?? 'Episodes',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(color: Colors.white),
                ),
              ),
              IconButton(
                tooltip: 'Close',
                color: Colors.white,
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        );
        if (snap.hasError) {
          return Column(children: [header, const Expanded(child: Center(child: Text("Couldn't load the episodes")))]);
        }
        final data = snap.data;
        if (data == null) {
          return Column(children: [header, const Expanded(child: Center(child: CircularProgressIndicator()))]);
        }
        final (parts, at) = data;
        if (parts.isEmpty) {
          return Column(children: [header, const Expanded(child: Center(child: Text('No other episodes')))]);
        }
        return DefaultTabController(
          length: parts.length,
          initialIndex: at,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              if (parts.length > 1)
                TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  labelColor: Colors.white,
                  unselectedLabelColor: Colors.white60,
                  tabs: [for (final p in parts) Tab(text: p.title)],
                ),
              Expanded(
                child: TabBarView(
                  children: [
                    for (final (i, p) in parts.indexed)
                      _EpisodeList(
                        episodes: _episodes(i, p),
                        current: widget.current,
                        onChanged: () => _reload(i, p),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _EpisodeList extends StatefulWidget {
  const _EpisodeList({required this.episodes, required this.current, required this.onChanged});

  final Future<List<BaseItem>> episodes;
  final BaseItem current;

  /// An episode's menu changed one: load the list again.
  final VoidCallback onChanged;

  @override
  State<_EpisodeList> createState() => _EpisodeListState();
}

class _EpisodeListState extends State<_EpisodeList> {
  /// Made with the first rows, so a reload keeps the scroll position.
  ScrollController? _controller;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<BaseItem>>(
        future: widget.episodes,
        builder: (context, snap) {
          // A reload keeps the previous rows until the new ones arrive.
          final list = snap.data;
          if (list == null) {
            if (snap.hasError) return const Center(child: Text("Couldn't load the episodes"));
            return const Center(child: CircularProgressIndicator());
          }
          if (list.isEmpty) return const Center(child: Text('No episodes'));
          final controller = _controller ??= ScrollController(
            // The one playing in view from the start (rows are a fixed height).
            initialScrollOffset: math.max(0, list.indexWhere((e) => e.id == widget.current.id) - 1) * _EpisodeTile.height,
          );
          return ListView.builder(
            controller: controller,
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemExtent: _EpisodeTile.height,
            itemCount: list.length,
            itemBuilder: (context, i) => _EpisodeTile(
              episode: list[i],
              playing: list[i].id == widget.current.id,
              onChanged: widget.onChanged,
            ),
          );
        },
      );
}

/// An episode's menu in the player's list (right-click, or hold on a
/// phone): what the rest of the app offers for it, less what leaves the
/// player. Picking Play switches to it, as a tap does; the one playing
/// can't be deleted from here.
Future<void> showEpisodeMenu(
  BuildContext context,
  BaseItem episode, {
  required bool playing,
  required VoidCallback onChanged,
  Offset? at,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final actions = CardActions(context);
  final played = episode.userData.played;
  final favorite = episode.userData.isFavorite;
  final canDelete =
      !playing && (container.read(currentUserProvider).value?.canDeleteContent ?? false) && canDeleteFromServer(episode);
  return showActionMenu(
    context,
    at: at,
    title: '${episode.seriesName ?? ''} · ${episode.episodeLabel ?? ''}',
    subtitle: episode.name,
    entries: [
      if (!playing)
        MenuEntry(
          icon: Icons.play_arrow,
          label: episode.userData.hasProgress ? 'Resume' : 'Play',
          onSelected: () => Navigator.pop(context, episode),
        ),
      MenuEntry(
        icon: played ? Icons.remove_done : Icons.check,
        label: played ? 'Mark unwatched' : 'Mark watched',
        onSelected: () async {
          await actions.setWatched(episode, !played);
          onChanged();
        },
      ),
      MenuEntry(
        icon: favorite ? Icons.favorite : Icons.favorite_border,
        label: favorite ? 'Remove from favourites' : 'Add to favourites',
        onSelected: () async {
          await actions.setFavorite(episode, !favorite);
          onChanged();
        },
      ),
      ?downloadMenuEntry(context, episode),
      if (canAddToPlaylist(episode))
        MenuEntry(icon: Icons.playlist_add, label: 'Add to playlist', onSelected: () => showAddToPlaylist(context, [episode])),
      if (canDelete)
        MenuEntry(
          icon: Icons.delete_forever_outlined,
          label: 'Delete from server…',
          subtitle: 'Removes the files for everyone',
          onSelected: () async {
            if (await confirmDeleteItem(context, episode)) onChanged();
          },
        ),
    ],
  );
}

class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile({required this.episode, required this.playing, required this.onChanged});

  static const height = 92.0;

  final BaseItem episode;
  final bool playing;
  final VoidCallback onChanged;

  void _menu(BuildContext context, {Offset? at}) =>
      showEpisodeMenu(context, episode, playing: playing, onChanged: onChanged, at: at);

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final e = episode;
    final seen = e.userData.played;
    final through = seen ? 0.0 : watchedFraction(e);
    final number = e.indexNumber == null ? null : 'E${e.indexNumber}';
    final details = [
      if (playing) 'Playing',
      if (e.runtime case final r?) formatRuntime(r),
      if (seen) 'Watched',
    ].join(' · ');
    return InkWell(
      // Remote and keyboard: the list opens on the one playing.
      autofocus: playing,
      onTap: () => Navigator.pop(context, playing ? null : e),
      onLongPress: holdOpensMenu ? () => _menu(context) : null,
      onSecondaryTapUp: (d) => _menu(context, at: d.globalPosition),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        color: playing ? accent.withValues(alpha: 0.14) : null,
        child: Row(
          children: [
            SizedBox(
              width: 128,
              height: 72,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(math.min(context.tokens.radius.card, 12)),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: Color(0xFF1C1D22)),
                    ItemImage(image: e.landscapeImage ?? e.posterImage, maxWidth: 128),
                    if (through > 0)
                      Align(
                        alignment: Alignment.bottomLeft,
                        child: FractionallySizedBox(
                          widthFactor: through,
                          child: Container(height: 3, color: accent),
                        ),
                      ),
                    if (seen)
                      const Positioned(
                        right: 4,
                        top: 4,
                        child: Icon(Icons.check_circle, size: 18, color: Colors.white, shadows: [Shadow(blurRadius: 6)]),
                      ),
                    if (playing)
                      const Center(child: Icon(Icons.equalizer, color: Colors.white, shadows: [Shadow(blurRadius: 8)])),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [?number, e.name].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: playing ? accent : Colors.white,
                      fontWeight: playing ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                  if (details.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(details, style: const TextStyle(color: Colors.white60, fontSize: 12)),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
