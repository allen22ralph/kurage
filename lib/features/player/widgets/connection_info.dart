import 'package:flutter/material.dart';

import '../../../core/jellyfin/network_test.dart';
import '../../../core/jellyfin/server_addresses.dart';
import '../../settings/playback_settings.dart';
import '../playback_controller.dart';

/// The player's info: the connection to the server (which address, home or
/// away) and a speed test, with a quality to suit when the file needs more
/// than the connection gives.
class ConnectionInfo extends StatefulWidget {
  const ConnectionInfo({super.key, required this.controller, this.measure});

  final PlaybackController controller;

  /// Replaced in tests.
  final Future<NetworkTestResult> Function()? measure;

  @override
  State<ConnectionInfo> createState() => _ConnectionInfoState();
}

class _ConnectionInfoState extends State<ConnectionInfo> {
  bool _testing = false;
  NetworkTestResult? _result;
  String? _error;

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _error = null;
    });
    final api = widget.controller.playback.api;
    try {
      final result = await (widget.measure ??
          () => measureConnection(ping: () => api.getPublicSystemInfo(), download: api.downloadTestData))();
      if (mounted) setState(() => _result = result);
    } on Object catch (e) {
      if (mounted) setState(() => _error = "Couldn't finish the test: the server didn't answer ($e).");
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final address = controller.playback.api.baseUrl;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: Colors.white70);
    final result = _result;
    final local = controller.plan?.url.scheme == 'file';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Text('Connection', style: theme.textTheme.titleSmall),
        ),
        infoRow('Server', '${address.authority}\n${isHomeAddress(address) ? 'Home network' : 'Away'}'
            '${address.scheme == 'https' ? ' · encrypted (https)' : ''}'),
        if (local)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text('Playing the downloaded file: no connection needed.', style: muted),
          )
        else if (result != null) ...[
          infoRow('Speed', '${result.mbps.toStringAsFixed(result.mbps < 10 ? 1 : 0)} Mbps'),
          infoRow('Response', '${result.responseTime.inMilliseconds} ms'),
          _Advice(controller: controller, result: result),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ),
        if (!local)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                OutlinedButton.icon(
                  icon: _testing
                      ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.speed),
                  label: Text(_testing ? 'Testing…' : (result == null ? 'Test speed' : 'Test again')),
                  onPressed: _testing ? null : _test,
                ),
                const SizedBox(width: 12),
                if (_testing) Expanded(child: Text('A few seconds; playback carries on.', style: muted)),
              ],
            ),
          ),
      ],
    );
  }
}

/// Whether the connection keeps up with what's playing, and a quality to
/// pick when it doesn't (or Original, when a limit is set lower than the
/// connection needs).
class _Advice extends StatelessWidget {
  const _Advice({required this.controller, required this.result});

  final PlaybackController controller;
  final NetworkTestResult result;

  @override
  Widget build(BuildContext context) {
    final advice = adviseQuality(
      bitsPerSecond: result.bitsPerSecond,
      fileBitrate: controller.plan?.source.bitrate,
      current: controller.quality,
    );
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(advice.message, style: style),
          if (advice.pick case final pick?)
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                controller.setQuality(pick);
              },
              child: Text('Use ${pick.label}'),
            ),
        ],
      ),
    );
  }
}

/// What to say about a measured speed, and the quality to offer (if any).
///
/// The connection keeps up when it gives at least a quarter more than the
/// file's bitrate (room for its busier scenes). Else the best limit under
/// four fifths of the speed is offered. With a limit set lower than needed,
/// Original is offered back.
({String message, StreamQuality? pick}) adviseQuality({
  required int bitsPerSecond,
  required int? fileBitrate,
  required StreamQuality current,
}) {
  final mbps = (bitsPerSecond / 1000000).toStringAsFixed(1);
  if (fileBitrate == null || fileBitrate <= 0) {
    return (message: "The file doesn't say its bitrate, so there's nothing to compare.", pick: null);
  }
  final file = (fileBitrate / 1000000).toStringAsFixed(1);
  final keepsUp = bitsPerSecond >= fileBitrate * 5 ~/ 4;
  if (keepsUp) {
    final limited = current.bitrate != null && current.bitrate! < fileBitrate;
    return limited
        ? (
            message: 'Enough to play this file as it is ($file Mbps), above the ${current.label} limit.',
            pick: StreamQuality.original,
          )
        : (message: 'Enough for this file ($file Mbps).', pick: null);
  }
  final pick = StreamQuality.below(bitsPerSecond * 4 ~/ 5);
  if (pick == null) {
    return (message: '$mbps Mbps is too slow even for 1 Mbps: expect pauses to load.', pick: null);
  }
  if (current.bitrate != null && current.bitrate! <= pick.bitrate!) {
    return (message: 'Less than the file ($file Mbps), but enough for ${current.label}, the limit in use.', pick: null);
  }
  return (message: 'Less than this file needs ($file Mbps): ${pick.label} should play without pauses.', pick: pick);
}

/// A label and a value, in the player's info.
Widget infoRow(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 96, child: Text(label, style: const TextStyle(color: Colors.white70))),
          Expanded(child: Text(value)),
        ],
      ),
    );
