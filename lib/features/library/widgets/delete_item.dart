import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../app/toast.dart';
import '../../../core/jellyfin/items.dart';
import '../../../core/jellyfin/jellyfin_api.dart';
import '../library_providers.dart';

/// Bumped after something is deleted from the server, so lists already
/// loaded (a library's grid) load again.
final itemsDeleted = ValueNotifier<int>(0);

/// Whether the signed-in user may delete media from the server.
final canDeleteContentProvider = FutureProvider<bool>(
  (ref) async => (await ref.watch(currentUserProvider.future))?.canDeleteContent ?? false,
);

/// What can be deleted from the server this way: films, shows, seasons and
/// episodes.
bool canDeleteFromServer(BaseItem item) => switch (item.type) {
      ItemType.movie || ItemType.series || ItemType.season || ItemType.episode => true,
      _ => false,
    };

/// The confirmation's title and what it says goes.
@visibleForTesting
({String title, String body}) deleteWording(BaseItem item) {
  const end = "The files are deleted from the server's disk. This can't be undone.";
  final show = item.seriesName;
  return switch (item.type) {
    ItemType.series => (
        title: 'Delete "${item.name}" from the server?',
        body: 'Every season and episode of ${item.name} goes, for everyone on the server. $end',
      ),
    ItemType.season => (
        title: 'Delete ${item.name}${show == null ? '' : ' of $show'} from the server?',
        body: 'Every episode in it goes, for everyone on the server. $end',
      ),
    ItemType.episode => (
        title: 'Delete this episode from the server?',
        body: '${[?show, ?item.episodeLabel].join(' · ')}${show == null && item.episodeLabel == null ? '' : ': '}'
            '"${item.name}" goes, for everyone on the server. $end',
      ),
    _ => (
        title: 'Delete "${item.name}" from the server?',
        body: 'It goes, for everyone on the server. $end',
      ),
  };
}

/// Asks first, then deletes [item] from the server. True when it's gone.
Future<bool> confirmDeleteItem(BuildContext context, BaseItem item) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final words = deleteWording(item);
  final sure = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      icon: Icon(Icons.delete_forever_outlined, color: Theme.of(dialog).colorScheme.error),
      title: Text(words.title),
      content: Text(words.body),
      actions: [
        // Cancel has the focus: Enter or a remote's OK doesn't delete.
        TextButton(autofocus: true, onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialog).colorScheme.error,
            foregroundColor: Theme.of(dialog).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (sure != true) return false;
  try {
    await container.read(libraryApiProvider).deleteItem(item.id);
  } on JellyfinException catch (e) {
    showToast(e.statusCode == 403 || e.statusCode == 401 ? "Your account isn't allowed to delete this" : e.message);
    return false;
  } on Object catch (e) {
    showToast("Couldn't delete it: $e");
    return false;
  }
  refreshWatchState(container.invalidate);
  itemsDeleted.value++;
  showToast('Deleted ${item.type == ItemType.episode ? '"${item.name}"' : item.name} from the server');
  return true;
}
