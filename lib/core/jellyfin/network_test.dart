/// How the connection to the server is doing: its response time, and the
/// download speed measured with Jellyfin's bitrate test.
class NetworkTestResult {
  const NetworkTestResult({required this.responseTime, required this.bitsPerSecond, required this.bytes});

  /// The quickest of a few small requests.
  final Duration responseTime;

  /// Measured over the largest download that finished.
  final int bitsPerSecond;
  final int bytes;

  double get mbps => bitsPerSecond / 1000000;
}

/// Measures the connection, in a few seconds at most, and lightly enough
/// that something playing carries on: three small requests for the response
/// time, then downloads of growing size (0.5, 2, then 8 MB) until one takes
/// long enough to measure well or [budget] is used up.
///
/// [ping] makes one small request; [download] fetches that many bytes;
/// [clock] times them (a Stopwatch; replaced in tests).
Future<NetworkTestResult> measureConnection({
  required Future<void> Function() ping,
  required Future<void> Function(int bytes) download,
  Stopwatch Function() clock = Stopwatch.new,
  Duration budget = const Duration(seconds: 6),
}) async {
  var best = const Duration(days: 1);
  for (var i = 0; i < 3; i++) {
    final watch = clock()..start();
    await ping();
    final took = watch.elapsed;
    if (took < best) best = took;
  }

  final total = clock()..start();
  var bitsPerSecond = 0;
  var measured = 0;
  for (final bytes in const [500000, 2000000, 8000000]) {
    final watch = clock()..start();
    await download(bytes);
    final took = watch.elapsed;
    final micros = took.inMicroseconds < 1 ? 1 : took.inMicroseconds;
    bitsPerSecond = bytes * 8 * 1000000 ~/ micros;
    measured = bytes;
    // Long enough to trust, or no time for the next (about four times as
    // long at this speed).
    if (took >= const Duration(milliseconds: 1500) || total.elapsed + took * 4 > budget) break;
  }
  return NetworkTestResult(responseTime: best, bitsPerSecond: bitsPerSecond, bytes: measured);
}
