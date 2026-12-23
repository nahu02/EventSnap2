import 'dart:io';

import 'package:event_snap_2/models/models.dart';
import 'package:event_snap_2/services/calendar/last_export_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fakes.dart';

void main() {
  late Directory dir;
  var now = DateTime(2026, 12, 23, 12);

  LastExportStore store() =>
      LastExportStore(directoryProvider: () async => dir, clock: () => now);

  final event = sampleEvent(
    location: 'Room 1',
    evidence: const {
      EventField.title: FieldEvidence(
        quote: 'meeting',
        reasoning: 'Named in the text.',
        confidence: EvidenceConfidence.high,
      ),
    },
  );
  final source = ExtractionResult(
    events: [event],
    input: const ExtractionInput(text: 'the meeting'),
    provider: AiProvider.opper,
    model: 'openai/gpt-5-mini',
  );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('last_export');
    now = DateTime(2026, 12, 23, 12);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('survives a restart of the app', () async {
    await store().save([event], source);

    final restarted = store();
    expect(restarted.value, isNull);
    await restarted.load();
    final result = restarted.value!.toResult();
    expect(result.events, [event]);
    expect(result.events.single.evidence, event.evidence);
    expect(result.input.text, 'the meeting');
    expect(result.provider, AiProvider.opper);
  });

  test('reopened events get new ids (new iCalendar UIDs)', () async {
    final s = store();
    await s.save([event], source);
    expect(s.value!.toResult().events.single.id, isNot(event.id));
  });

  test('expires after 24 hours and is deleted on the next start', () async {
    final s = store();
    await s.save([event], source);
    now = now.add(const Duration(hours: 25));
    expect(s.value, isNull);

    final restarted = store();
    await restarted.load();
    expect(restarted.value, isNull);
    expect(dir.listSync(), isEmpty);
  });

  test('clear forgets it for good', () async {
    final s = store();
    await s.save([event], source);
    await s.clear();
    expect(s.value, isNull);
    expect(dir.listSync(), isEmpty);
  });

  test('a corrupt file is ignored', () async {
    File('${dir.path}/${LastExportStore.fileName}').writeAsStringSync('{oops');
    final s = store();
    await s.load();
    expect(s.value, isNull);
  });
}
