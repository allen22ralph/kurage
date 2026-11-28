import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_client/features/downloads/download_pie.dart';
import 'package:jellyfin_client/features/downloads/downloads.dart';

class _Downloads extends DownloadsController {
  _Downloads(this.records);

  final Map<String, DownloadRecord> records;

  @override
  Future<DownloadsState> build() async => DownloadsState(records: records);
}

DownloadRecord _record(String id, DownloadStatus status, {int received = 0, int? total}) =>
    DownloadRecord(itemId: id, item: const {}, fileName: '$id.mkv', status: status, received: received, total: total);

void main() {
  Future<void> pump(WidgetTester tester, Map<String, DownloadRecord> records, String id) async {
    await tester.pumpWidget(ProviderScope(
      // A new scope for each set of downloads.
      key: UniqueKey(),
      overrides: [downloadsProvider.overrideWith(() => _Downloads(records))],
      child: MaterialApp(
        home: Center(child: SizedBox(width: 240, height: 135, child: DownloadPie(itemId: id))),
      ),
    ));
    await tester.pump();
  }

  testWidgets('downloading: the pie and how far it is', (tester) async {
    await pump(tester, {'e1': _record('e1', DownloadStatus.downloading, received: 40, total: 100)}, 'e1');
    expect(find.bySemanticsLabel('Download: 40%'), findsOneWidget);
    expect(find.descendant(of: find.byType(DownloadPie), matching: find.byType(CustomPaint)), findsOneWidget);
  });

  testWidgets('paused and waiting say so', (tester) async {
    await pump(tester, {'e1': _record('e1', DownloadStatus.paused, received: 25, total: 100)}, 'e1');
    expect(find.bySemanticsLabel('Download: paused at 25%'), findsOneWidget);

    await pump(tester, {'e2': _record('e2', DownloadStatus.queued)}, 'e2');
    expect(find.bySemanticsLabel('Download: waiting'), findsOneWidget);
  });

  testWidgets('nothing once done, or when not downloading', (tester) async {
    await pump(tester, {'e1': _record('e1', DownloadStatus.done, received: 100, total: 100)}, 'e1');
    expect(find.descendant(of: find.byType(DownloadPie), matching: find.byType(CustomPaint)), findsNothing);
    await pump(tester, const {}, 'other');
    expect(find.descendant(of: find.byType(DownloadPie), matching: find.byType(CustomPaint)), findsNothing);
  });
}
