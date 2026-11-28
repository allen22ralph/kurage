import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/toast.dart';
import '../../core/log/app_log.dart';
import 'download_files.dart';
import 'downloads.dart';
import 'downloads_screen.dart' show formatBytes;

/// Downloads: where new downloads go (Kurage's own folder, or one chosen),
/// with Change and, after a change, moving the downloads already made.
class DownloadFolderTile extends ConsumerWidget {
  const DownloadFolderTile({super.key});

  static const _device = MethodChannel('jellyfin_client/device');

  /// The person picks a folder: a path (PC) or an Android folder's address.
  static Future<DownloadFolder?> _pick() async {
    if (Platform.isAndroid) {
      final picked = await _device.invokeMapMethod<String, String>('pickFolder');
      final uri = picked?['uri'];
      return uri == null ? null : (location: uri, name: picked?['name'] ?? uri);
    }
    final path = await getDirectoryPath(confirmButtonText: 'Download here');
    return path == null ? null : (location: path, name: path);
  }

  Future<void> _change(BuildContext context, WidgetRef ref, DownloadFolder? to) async {
    final old = ref.read(downloadFolderProvider).value;
    if (to?.location == old?.location) return;
    final controller = ref.read(downloadsProvider.notifier);
    final elsewhere = controller.elsewhere(to);
    var move = false;
    if (elsewhere.isNotEmpty) {
      final size = elsewhere.fold(0, (a, r) => a + r.received);
      final n = elsewhere.length;
      final answer = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Move your downloads?'),
          content: Text(
            '$n download${n == 1 ? '' : 's'} (${formatBytes(size)}) ${n == 1 ? 'is' : 'are'} somewhere else. '
            'Move ${n == 1 ? 'it' : 'them'} to ${to?.name ?? "Kurage's own folder"}?\n\n'
            'Left where ${n == 1 ? 'it is' : 'they are'}, ${n == 1 ? 'it' : 'they'} still play from there. '
            'New downloads go to the new folder either way.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Leave them')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Move')),
          ],
        ),
      );
      if (answer == null) return;
      move = answer;
    }
    await ref.read(downloadFolderProvider.notifier).set(to);
    AppLog.info(LogArea.downloads, 'Download folder: ${to?.name ?? "the app's own"}${move ? ', moving ${elsewhere.length}' : ''}');
    if (move && context.mounted) {
      final failed = await showDialog<int>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _MovingDialog(to: to, records: elsewhere),
      );
      if (failed != null && failed > 0) {
        showToast("$failed download${failed == 1 ? '' : 's'} couldn't be moved; ${failed == 1 ? 'it plays' : 'they play'} from where ${failed == 1 ? 'it was' : 'they were'}");
      }
    }
    // An Android folder nothing uses any more: let go of its permission.
    if (old != null && DownloadFiles.isDocument(old.location)) {
      final stillUsed = ref.read(downloadsProvider).value?.records.values.any(
                (r) => r.path != null && DownloadFiles.isIn(r.path!, old.location),
              ) ??
          false;
      if (!stillUsed) await _device.invokeMethod<void>('releaseFolder', old.location).catchError((Object _) {});
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folder = ref.watch(downloadFolderProvider).value;
    return ListTile(
      dense: true,
      leading: const Icon(Icons.folder_outlined),
      title: Text(folder == null ? "Downloading to Kurage's own folder" : 'Downloading to ${folder.name}'),
      subtitle: Text(folder == null
          ? 'Only Kurage can see it, and it goes if Kurage is removed'
          : 'In Kurage / your name there, with names like Show - S01E02 - Title'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (folder != null)
            IconButton(
              tooltip: "Back to Kurage's own folder",
              icon: const Icon(Icons.undo),
              onPressed: () => _change(context, ref, null),
            ),
          TextButton(
            onPressed: () async {
              try {
                final picked = await _pick();
                if (picked != null && context.mounted) await _change(context, ref, picked);
              } on Object catch (e) {
                AppLog.warning(LogArea.downloads, 'Choosing a download folder failed', error: e);
                showToast("Couldn't use that folder");
              }
            },
            child: const Text('Change'),
          ),
        ],
      ),
    );
  }
}

/// Moving the files over, with how far it has got; closes with how many
/// couldn't be moved.
class _MovingDialog extends ConsumerStatefulWidget {
  const _MovingDialog({required this.to, required this.records});

  final DownloadFolder? to;
  final List<DownloadRecord> records;

  @override
  ConsumerState<_MovingDialog> createState() => _MovingDialogState();
}

class _MovingDialogState extends ConsumerState<_MovingDialog> {
  int _moved = 0;
  late final int _total = widget.records.fold(0, (a, r) => a + r.received);

  @override
  void initState() {
    super.initState();
    ref
        .read(downloadsProvider.notifier)
        .moveTo(widget.to, widget.records, onProgress: (moved) {
          if (mounted) setState(() => _moved = moved);
        })
        .then((failed) {
          if (mounted) Navigator.pop(context, failed);
        });
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Moving downloads'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: _total == 0 ? null : (_moved / _total).clamp(0.0, 1.0)),
              const SizedBox(height: 12),
              Text('${formatBytes(_moved)} of ${formatBytes(_total)}. Downloading carries on afterwards.'),
            ],
          ),
        ),
      );
}
