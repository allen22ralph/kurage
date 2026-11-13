import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_client/core/jellyfin/jellyfin_api.dart';
import 'package:jellyfin_client/core/jellyfin/network_test.dart';
import 'package:jellyfin_client/features/player/widgets/connection_info.dart';
import 'package:jellyfin_client/features/settings/playback_settings.dart';

import '../../support/fake_server.dart';

/// A stopwatch that reads what the fake "network" says each step took.
class _Clock implements Stopwatch {
  _Clock(this.now);

  final Duration Function() now;
  Duration _start = Duration.zero;

  @override
  void start() => _start = now();

  @override
  Duration get elapsed => now() - _start;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('measuring', () {
    test('a fast connection: grows the download until it takes long enough, then the speed of that one', () async {
      var now = Duration.zero;
      final sizes = <int>[];
      final result = await measureConnection(
        ping: () async => now += const Duration(milliseconds: 20),
        // 40 Mbps: 5 MB/s.
        download: (bytes) async {
          sizes.add(bytes);
          now += Duration(microseconds: bytes * 1000000 ~/ 5000000);
        },
        clock: () => _Clock(() => now),
      );
      expect(sizes, [500000, 2000000, 8000000]);
      expect(result.mbps, closeTo(40, 0.1));
      expect(result.responseTime, const Duration(milliseconds: 20));
    });

    test('a slow connection stops early, within the time allowed', () async {
      var now = Duration.zero;
      final sizes = <int>[];
      final result = await measureConnection(
        ping: () async => now += const Duration(milliseconds: 150),
        // 2 Mbps: 250 kB/s, so half a megabyte takes two seconds.
        download: (bytes) async {
          sizes.add(bytes);
          now += Duration(microseconds: bytes * 1000000 ~/ 250000);
        },
        clock: () => _Clock(() => now),
      );
      expect(sizes, [500000]);
      expect(result.mbps, closeTo(2, 0.01));
    });

    test("asks Jellyfin's bitrate test for that many bytes", () async {
      final server = FakeServer({'/Playback/BitrateTest': (200, 'x')});
      final api = JellyfinApi(
        baseUrl: Uri.parse('https://jellyfin.home.arpa'),
        clientInfo: testClientInfo,
        accessToken: 'tok',
        dio: Dio()..httpClientAdapter = server,
      );
      await api.downloadTestData(500000);
      expect(server.requestsTo('/Playback/BitrateTest').single.queryParameters['size'], 500000);
    });
  });

  group('advice', () {
    test('enough: says so', () {
      final a = adviseQuality(bitsPerSecond: 50000000, fileBitrate: 20000000, current: StreamQuality.auto);
      expect(a.pick, isNull);
      expect(a.message, startsWith('Enough for this file'));
    });

    test('not enough: the best limit under four fifths of the speed', () {
      final a = adviseQuality(bitsPerSecond: 6500000, fileBitrate: 20000000, current: StreamQuality.auto);
      expect(a.pick, StreamQuality.mbps4);
    });

    test('a limit already low enough: nothing to change', () {
      final a = adviseQuality(bitsPerSecond: 6500000, fileBitrate: 20000000, current: StreamQuality.mbps2);
      expect(a.pick, isNull);
    });

    test('a limit lower than the connection needs: Original offered back', () {
      final a = adviseQuality(bitsPerSecond: 80000000, fileBitrate: 20000000, current: StreamQuality.mbps4);
      expect(a.pick, StreamQuality.original);
    });

    test('too slow for anything, or no bitrate known: no pick', () {
      expect(adviseQuality(bitsPerSecond: 900000, fileBitrate: 20000000, current: StreamQuality.auto).pick, isNull);
      expect(adviseQuality(bitsPerSecond: 9000000, fileBitrate: null, current: StreamQuality.auto).pick, isNull);
    });
  });
}
