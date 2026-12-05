import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/toast.dart';
import '../../app/router.dart';
import '../../app/providers.dart';
import '../../core/jellyfin/items.dart';
import '../../core/jellyfin/jellyfin_api.dart';
import '../library/library_providers.dart';
import '../../core/log/app_log.dart';
import 'download_files.dart';
import 'download_service.dart';

enum DownloadStatus { queued, downloading, paused, done, failed }

/// One downloaded (or downloading) episode or movie.
class DownloadRecord {
  const DownloadRecord({
    required this.itemId,
    required this.item,
    required this.fileName,
    this.path,
    this.status = DownloadStatus.queued,
    this.received = 0,
    this.total,
    this.error,
  });

  factory DownloadRecord.fromJson(Map<String, dynamic> j) => DownloadRecord(
    itemId: j['itemId'] as String,
    item: (j['item'] as Map).cast<String, dynamic>(),
    fileName: j['fileName'] as String,
    path: j['path'] as String?,
    // A download in progress when the app closed resumes as queued.
    status: switch (DownloadStatus.values.byName(j['status'] as String)) {
      DownloadStatus.downloading => DownloadStatus.queued,
      final s => s,
    },
    received: (j['received'] as num?)?.toInt() ?? 0,
    total: (j['total'] as num?)?.toInt(),
    error: j['error'] as String?,
  );

  final String itemId;

  /// The item as the server described it, for playing offline.
  final Map<String, dynamic> item;
  final String fileName;

  /// Where the file is, in a folder chosen in Downloads (a path, or an
  /// Android folder's document); null: the app's own folder, as [fileName].
  final String? path;
  final DownloadStatus status;
  final int received;
  final int? total;
  final String? error;

  BaseItem get baseItem => BaseItem.fromJson(item);
  double? get progress => total == null || total == 0 ? null : (received / total!).clamp(0.0, 1.0);

  DownloadRecord copyWith({
    DownloadStatus? status,
    int? received,
    int? total,
    String? Function()? error,
    String? Function()? path,
  }) =>
      DownloadRecord(
        itemId: itemId,
        item: item,
        fileName: fileName,
        path: path == null ? this.path : path(),
        status: status ?? this.status,
        received: received ?? this.received,
        total: total ?? this.total,
        error: error == null ? this.error : error(),
      );

  Map<String, dynamic> toJson() => {
    'itemId': itemId,
    'item': item,
    'fileName': fileName,
    'path': ?path,
    'status': status.name,
    'received': received,
    'total': total,
    'error': error,
  };
}

/// Progress watched while the server couldn't be told (offline), to send
/// when it's back.
class PendingProgress {
  const PendingProgress({required this.itemId, required this.position, required this.finished, required this.at});

  factory PendingProgress.fromJson(Map<String, dynamic> j) => PendingProgress(
    itemId: j['itemId'] as String,
    position: Duration(milliseconds: (j['positionMs'] as num).toInt()),
    finished: j['finished'] as bool? ?? false,
    at: DateTime.parse(j['at'] as String),
  );

  final String itemId;
  final Duration position;
  final bool finished;
  final DateTime at;

  Map<String, dynamic> toJson() => {
    'itemId': itemId,
    'positionMs': position.inMilliseconds,
    'finished': finished,
    'at': at.toUtc().toIso8601String(),
  };
}

class DownloadsState {
  const DownloadsState({this.records = const {}, this.pending = const []});

  final Map<String, DownloadRecord> records;
  final List<PendingProgress> pending;

  DownloadRecord? operator [](String itemId) => records[itemId];
}

/// Where downloads live (overridable in tests).
final downloadsDirProvider = FutureProvider<Directory>((ref) async {
  final s = ref.watch(currentSessionProvider);
  final base = await getApplicationSupportDirectory();
  // Per account: another user's downloads aren't theirs to play.
  return Directory('${base.path}${Platform.pathSeparator}downloads${Platform.pathSeparator}${s.serverId}-${s.userId}');
});

/// Where new downloads go, chosen in Downloads (this device only): a
/// folder's path, or (Android) the address of a folder picked there, with
/// its name to show. Null: the app's own folder.
typedef DownloadFolder = ({String location, String name});

final downloadFolderProvider = AsyncNotifierProvider<DownloadFolderController, DownloadFolder?>(
  DownloadFolderController.new,
);

class DownloadFolderController extends AsyncNotifier<DownloadFolder?> {
  static const _key = 'downloads.folder';
  static const _nameKey = 'downloads.folderName';

  @override
  Future<DownloadFolder?> build() async {
    final prefs = await SharedPreferences.getInstance();
    final location = prefs.getString(_key);
    return location == null ? null : (location: location, name: prefs.getString(_nameKey) ?? location);
  }

  Future<void> set(DownloadFolder? folder) async {
    final prefs = await SharedPreferences.getInstance();
    if (folder == null) {
      await prefs.remove(_key);
      await prefs.remove(_nameKey);
    } else {
      await prefs.setString(_key, folder.location);
      await prefs.setString(_nameKey, folder.name);
    }
    state = AsyncData(folder);
  }
}

final downloadsProvider = AsyncNotifierProvider<DownloadsController, DownloadsState>(DownloadsController.new);

/// Downloads, one at a time, resuming where an interrupted one stopped.
class DownloadsController extends AsyncNotifier<DownloadsState> {
  late Directory _dir;
  CancelToken? _cancel;
  String? _active;

  /// What each "Download" asked for (a season: its episodes), to say once
  /// when all of it has finished.
  /// Each Download press: its label, the page it's about (the show or
  /// film), and its items, those still to finish in [left].
  final _batches = <({String label, String page, Set<String> left, Set<String> all})>[];

  File get _index => File('${_dir.path}${Platform.pathSeparator}index.json');

  /// Where [r]'s file is (or goes): its folder's, else the app's own.
  String locationOf(DownloadRecord r) => r.path ?? '${_dir.path}${Platform.pathSeparator}${r.fileName}';

  /// In a chosen folder: Kurage / the user, so accounts keep apart.
  String get _subfolder => 'Kurage/${safeFileName(ref.read(currentSessionProvider).userName)}';

  /// A name to recognise in a chosen folder ("Frieren - S01E02 - Title.mkv",
  /// "Dune (2021).mkv"), not taken by another download there.
  String _readableName(DownloadRecord r) {
    final i = r.baseItem;
    final dot = r.fileName.lastIndexOf('.');
    final ext = dot < 0 ? '.mkv' : r.fileName.substring(dot);
    String two(int? n) => n == null ? '' : n.toString().padLeft(2, '0');
    final code = i.indexNumber == null ? null : 'S${two(i.parentIndexNumber ?? 1)}E${two(i.indexNumber)}';
    final base = safeFileName(switch (i.type) {
      ItemType.episode => [?i.seriesName, ?code, i.name].join(' - '),
      _ => i.productionYear == null ? i.name : '${i.name} (${i.productionYear})',
    });
    final stem = base.isEmpty ? r.itemId : base;
    final taken = {
      for (final o in state.value?.records.values ?? const <DownloadRecord>[])
        if (o.itemId != r.itemId && o.path != null) Uri.decodeComponent(o.path!).split(RegExp(r'[/\\]')).last,
    };
    var name = '$stem$ext';
    for (var n = 2; taken.contains(name); n++) {
      name = '$stem ($n)$ext';
    }
    return name;
  }

  @override
  Future<DownloadsState> build() async {
    _dir = await ref.watch(downloadsDirProvider.future);
    ref.onDispose(() => _cancel?.cancel());
    var s = const DownloadsState();
    // A save still being written (e.g. just before a reload): read after it.
    await _writes[_index.path];
    try {
      if (await _index.exists()) {
        final j = (jsonDecode(await _index.readAsString()) as Map).cast<String, dynamic>();
        s = DownloadsState(
          records: {
            for (final r in (j['records'] as List?) ?? const [])
              (r as Map)['itemId'] as String: DownloadRecord.fromJson(r.cast<String, dynamic>()),
          },
          pending: [
            for (final p in (j['pending'] as List?) ?? const [])
              PendingProgress.fromJson((p as Map).cast<String, dynamic>()),
          ],
        );
      }
    } on Object catch (e) {
      debugPrint('Downloads index: $e');
    }
    // Carry on with what was queued, and send progress made offline.
    Future.microtask(() {
      _next();
      syncPending();
    });
    return s;
  }

  /// The index's save under way, by path: saves take turns, and loading
  /// waits for the last one.
  static final _writes = <String, Future<void>>{};

  /// Writes the index as it is now: one save at a time, in order, into a
  /// new file that then takes the old one's place, so the index is never
  /// seen half written (e.g. the app closed mid-save, which would forget
  /// every download).
  Future<void> _save() {
    final s = state.value;
    if (s == null) return Future<void>.value();
    final path = _index.path;
    final dir = _dir;
    final write = (_writes[path] ?? Future<void>.value()).then((_) async {
      await dir.create(recursive: true);
      final temp = File('$path.new');
      await temp.writeAsString(
        jsonEncode({
          'records': [for (final r in s.records.values) r.toJson()],
          'pending': [for (final p in s.pending) p.toJson()],
        }),
        flush: true,
      );
      await temp.rename(path);
    }).catchError((Object e) => debugPrint('Downloads index not saved: $e'));
    _writes[path] = write;
    return write;
  }

  void _put(DownloadRecord r, {bool save = true}) {
    final s = state.value ?? const DownloadsState();
    state = AsyncData(DownloadsState(records: {...s.records, r.itemId: r}, pending: s.pending));
    if (save) unawaited(_save());
  }

  /// Downloads [item] (an episode or movie; a season or show: each of
  /// its episodes).
  Future<void> add(BaseItem item) async {
    final s = await future;
    final api = ref.read(libraryApiProvider);
    final List<BaseItem> items = switch (item.type) {
      ItemType.season => await api.getEpisodes(item.seriesId ?? '', seasonId: item.id),
      ItemType.series => [
        for (final season in await api.getSeasons(item.id)) ...await api.getEpisodes(item.id, seasonId: season.id),
      ],
      _ => [item],
    };
    final added = <String>{};
    for (final i in items) {
      if (s.records.containsKey(i.id)) continue;
      added.add(i.id);
      // The full item (media sources, chapters) to play it offline.
      final full = await api.getItem(i.id);
      final container = switch (full.raw['MediaSources']) {
        final List l when l.isNotEmpty => ((l.first as Map)['Container'] as String?)?.split(',').first,
        _ => null,
      };
      _put(DownloadRecord(itemId: i.id, item: full.raw, fileName: '${i.id}.${container ?? 'mkv'}'));
    }
    if (added.isNotEmpty) {
      final label = switch (item.type) {
        ItemType.season || ItemType.series =>
          item.type == ItemType.season
              ? '${item.seriesName ?? ''} · ${item.name}'.replaceFirst(RegExp(r'^ · '), '')
              : item.name,
        ItemType.episode => [item.seriesName, item.episodeLabel].nonNulls.join(' · '),
        _ => item.name,
      };
      final page = switch (item.type) {
        ItemType.episode || ItemType.season => item.seriesId ?? item.id,
        _ => item.id,
      };
      _batches.add((label: label, page: page, left: {...added}, all: added));
    }
    _next();
  }

  /// Says (once per Download) when it's all done, or that one failed.
  void _finished(DownloadRecord r, {String? error}) {
    if (error != null) {
      final i = r.baseItem;
      final name = i.type == ItemType.episode ? [i.seriesName, i.episodeLabel].nonNulls.join(' · ') : i.name;
      showToast(
        "Couldn't download $name: $error",
        actionLabel: 'Retry',
        onAction: () => resume(r.itemId),
        duration: const Duration(seconds: 8),
        keep: true,
        open: () => ref.read(routerProvider).push('/downloads'),
      );
    }
    for (final b in [..._batches]) {
      if (!b.left.remove(r.itemId) || b.left.isNotEmpty) continue;
      _batches.remove(b);
      if (error != null && b.all.length == 1) continue;
      final failed = b.all.where((id) => state.value?[id]?.status == DownloadStatus.failed).length;
      final done = b.all.length - failed;
      if (done == 0) continue;
      showToast(
        b.all.length == 1
            ? 'Downloaded ${b.label}'
            : 'Downloaded $done episode${done == 1 ? '' : 's'} of ${b.label}${failed > 0 ? ' ($failed failed)' : ''}',
        actionLabel: b.all.length == 1 ? 'Play' : 'Open',
        // The router when tapped, not now: nothing here may stop the toast.
        onAction: () => ref.read(routerProvider).push(b.all.length == 1 ? '/play/${b.all.single}' : '/downloads'),
        duration: const Duration(seconds: 6),
        // Each batch kept on its own in the bell; tapping it opens the
        // show's (or film's) page.
        id: 'downloaded-${b.page}',
        keep: true,
        open: () => ref.read(routerProvider).push('/item/${b.page}'),
      );
    }
  }

  void pause(String itemId) {
    if (_active == itemId) _cancel?.cancel('paused');
    final r = state.value?[itemId];
    if (r != null && r.status != DownloadStatus.done) _put(r.copyWith(status: DownloadStatus.paused));
  }

  void resume(String itemId) {
    final r = state.value?[itemId];
    if (r != null && r.status != DownloadStatus.done) {
      _put(r.copyWith(status: DownloadStatus.queued, error: () => null));
    }
    _next();
  }

  /// Deletes the download (and its file).
  Future<void> remove(String itemId) async {
    if (_active == itemId) _cancel?.cancel('removed');
    final s = state.value;
    final r = s?[itemId];
    if (s == null || r == null) return;
    state = AsyncData(DownloadsState(records: {...s.records}..remove(itemId), pending: s.pending));
    await _save();
    try {
      await DownloadFiles.delete(locationOf(r));
    } on Object catch (e) {
      debugPrint('Delete download: $e');
    }
  }

  /// The downloaded file for [itemId], once complete.
  ({String path, Map<String, dynamic> item})? localCopy(String itemId) {
    final r = state.value?[itemId];
    if (r == null || r.status != DownloadStatus.done) return null;
    final location = locationOf(r);
    return DownloadFiles.existsSync(location) ? (path: location, item: r.item) : null;
  }

  /// Bytes used by downloads.
  int get bytesUsed =>
      [for (final r in state.value?.records.values ?? const <DownloadRecord>[]) r.received].fold(0, (a, b) => a + b);

  void _next() {
    if (_active != null || _moving) return;
    final s = state.value;
    final next = s?.records.values.where((r) => r.status == DownloadStatus.queued).firstOrNull;
    if (next != null) {
      unawaited(_download(next));
    } else {
      DownloadService.stop();
    }
  }

  /// Android: what's downloading, in the notification that keeps the app
  /// running meanwhile.
  void _showProgress(DownloadRecord r, int received, int? total) {
    final i = r.baseItem;
    final more = state.value?.records.values.where((o) => o.status == DownloadStatus.queued && o.itemId != r.itemId).length ?? 0;
    DownloadService.show(
      i.type == ItemType.episode ? [i.seriesName, i.episodeLabel].nonNulls.join(' · ') : i.name,
      received: received,
      total: total,
      more: more,
    );
  }

  Future<void> _download(DownloadRecord record) async {
    var r = record;
    _active = r.itemId;
    final cancel = _cancel = CancelToken();
    final api = ref.read(signedInApiProvider);
    int have;
    String location;
    try {
      await _dir.create(recursive: true);
      // Not started yet: into the folder chosen now (else the app's own).
      final folder = await ref.read(downloadFolderProvider.future);
      if (r.path == null && r.received == 0 && folder != null) {
        final placed = await DownloadFiles.place(folder.location, _subfolder, _readableName(r));
        r = r.copyWith(path: () => placed);
      }
      location = locationOf(r);
      // Resume from what's already on disk.
      have = await DownloadFiles.length(location);
    } on Object catch (e) {
      _put(r.copyWith(status: DownloadStatus.failed, error: () => "Couldn't use the download folder"));
      AppLog.error(LogArea.downloads, 'Download folder for ${r.baseItem.name}', error: e);
      _active = null;
      _cancel = null;
      _finished(r, error: "couldn't use the download folder");
      _next();
      return;
    }
    _put(r.copyWith(status: DownloadStatus.downloading, received: have, error: () => null));
    _showProgress(r, have, r.total);
    AppLog.info(LogArea.downloads, 'Downloading ${r.baseItem.name} (${r.itemId})${have > 0 ? ', resuming at ${have ~/ (1024 * 1024)} MB' : ''}');
    var lastSaved = DateTime.now();
    try {
      final response = await ref
          .read(dioFactoryProvider)()
          .get<ResponseBody>(
            // The token in the header, not the address (it ends up in proxy
            // logs otherwise).
            api.resolve('/Items/${r.itemId}/Download').toString(),
            cancelToken: cancel,
            options: Options(responseType: ResponseType.stream, headers: {
              'Authorization': api.authorizationHeader,
              if (have > 0) 'Range': 'bytes=$have-',
            }),
          );
      // 206 = the rest of a partial file; 200 = the server sent it all.
      final append = have > 0 && response.statusCode == 206;
      final length = int.tryParse(response.headers.value(Headers.contentLengthHeader) ?? '');
      final total = length == null ? null : (append ? have + length : length);
      var received = append ? have : 0;
      final sink = await DownloadFiles.open(location, append: append);
      try {
        await for (final chunk in response.data!.stream) {
          await sink.add(chunk);
          received += chunk.length;
          final current = state.value?[r.itemId];
          if (current == null) break; // removed
          // Progress on screen often; on disk now and then.
          final save = DateTime.now().difference(lastSaved) > const Duration(seconds: 5);
          if (save) lastSaved = DateTime.now();
          _put(
            current.copyWith(received: received, total: total),
            save: save,
          );
          _showProgress(current, received, total);
        }
      } finally {
        await sink.close();
      }
      final current = state.value?[r.itemId];
      if (current != null) {
        _put(current.copyWith(status: DownloadStatus.done, received: received, total: received));
        AppLog.info(LogArea.downloads, 'Downloaded ${r.baseItem.name}: ${received ~/ (1024 * 1024)} MB');
        _finished(current);
      }
    } on DioException catch (e) {
      final current = state.value?[r.itemId];
      if (current != null && !CancelToken.isCancel(e)) {
        final error = switch (e.response?.statusCode) {
          401 || 403 => "This account isn't allowed to download",
          null => "Couldn't reach the server",
          final c => 'The server refused the download ($c)',
        };
        _put(current.copyWith(status: DownloadStatus.failed, error: () => error));
        AppLog.warning(LogArea.downloads, 'Download of ${r.baseItem.name} failed: $error', error: e.message);
        _finished(current, error: error);
      }
    } on FileSystemException catch (e) {
      _savingFailed(r, e.message, e);
    } on PlatformException catch (e) {
      // A folder picked on Android: gone, full, or no longer allowed.
      _savingFailed(r, e.message ?? 'the folder refused it', e);
    } finally {
      _active = null;
      _cancel = null;
      _next();
    }
  }

  void _savingFailed(DownloadRecord r, String message, Object e) {
    final current = state.value?[r.itemId];
    if (current == null) return;
    _put(current.copyWith(status: DownloadStatus.failed, error: () => 'Saving failed: $message'));
    AppLog.error(LogArea.downloads, 'Saving ${r.baseItem.name} failed', error: e);
    _finished(current, error: 'saving failed ($message)');
  }

  /// Downloads with a file (or part of one) that isn't in [folder] (null:
  /// the app's own).
  List<DownloadRecord> elsewhere(DownloadFolder? folder) => [
        for (final r in state.value?.records.values ?? const <DownloadRecord>[])
          if (r.received > 0 &&
              (folder == null ? r.path != null : (r.path == null || !DownloadFiles.isIn(r.path!, folder.location))))
            r,
      ];

  /// Files moving: nothing downloads meanwhile.
  bool _moving = false;

  /// Moves [records]' files into [folder] (null: the app's own), one by
  /// one, telling [onProgress] the bytes moved so far. Downloading pauses
  /// meanwhile. Returns how many couldn't be moved (they stay where they
  /// were, and still play from there).
  Future<int> moveTo(DownloadFolder? folder, List<DownloadRecord> records, {void Function(int moved)? onProgress}) async {
    _moving = true;
    final active = _active;
    if (active != null) {
      _cancel?.cancel('moving');
      // Let the stopped download let go of its file; it carries on after.
      while (_active != null) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    var moved = 0, failed = 0;
    try {
      for (final r in records) {
        final current = state.value?[r.itemId];
        if (current == null) continue;
        final before = moved;
        try {
          final to = folder == null
              ? '${_dir.path}${Platform.pathSeparator}${current.fileName}'
              : await DownloadFiles.place(folder.location, _subfolder, _readableName(current));
          await DownloadFiles.move(locationOf(current), to, onBytes: (n) => onProgress?.call(moved += n));
          _put(state.value![r.itemId]!.copyWith(path: () => folder == null ? null : to), save: false);
        } on Object catch (e) {
          failed++;
          AppLog.warning(LogArea.downloads, 'Moving ${current.baseItem.name} failed', error: e);
        }
        moved = before + current.received;
        onProgress?.call(moved);
      }
    } finally {
      _moving = false;
      // The download stopped for the move carries on (from its new place).
      final stopped = active == null ? null : state.value?[active];
      if (stopped != null && stopped.status == DownloadStatus.downloading) {
        _put(stopped.copyWith(status: DownloadStatus.queued), save: false);
      }
      await _save();
    }
    _next();
    return failed;
  }

  // --- progress watched offline ---

  Future<void> addPending(String itemId, Duration position, bool finished) async {
    final s = await future;
    state = AsyncData(
      DownloadsState(
        records: s.records,
        pending: [
          for (final p in s.pending)
            if (p.itemId != itemId) p,
          PendingProgress(itemId: itemId, position: position, finished: finished, at: DateTime.now()),
        ],
      ),
    );
    await _save();
  }

  /// Drops [itemId]'s kept progress: the server has a newer position.
  Future<void> removePending(String itemId) async {
    final s = await future;
    if (s.pending.every((p) => p.itemId != itemId)) return;
    state = AsyncData(
      DownloadsState(records: s.records, pending: [for (final p in s.pending) if (p.itemId != itemId) p]),
    );
    await _save();
  }

  /// Sends progress made offline (each kept until the server takes it).
  Future<void> syncPending() async {
    final s = state.value;
    if (s == null || s.pending.isEmpty) return;
    final api = ref.read(signedInApiProvider);
    final userId = ref.read(currentSessionProvider).userId;
    final left = <PendingProgress>[];
    for (final p in s.pending) {
      try {
        await api.postJson(
          '/UserItems/${p.itemId}/UserData',
          query: {'userId': userId},
          body: {
            'PlaybackPositionTicks': p.finished ? 0 : p.position.inMicroseconds * 10,
            'Played': p.finished,
            'LastPlayedDate': p.at.toUtc().toIso8601String(),
          },
        );
      } on JellyfinException {
        left.add(p);
      }
    }
    final now = state.value ?? s;
    state = AsyncData(DownloadsState(records: now.records, pending: left));
    await _save();
    if (left.length < s.pending.length) refreshWatchState(ref.invalidate);
  }
}
