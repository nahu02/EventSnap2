import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/ai_provider.dart';
import '../../models/event_model.dart';
import '../../models/extraction.dart';

/// Events that were last handed to a calendar app, as the user left them.
class LastExport {
  const LastExport({
    required this.events,
    required this.exportedAt,
    required this.provider,
    required this.model,
    this.sourceText = '',
  });

  final List<EventModel> events;
  final DateTime exportedAt;

  /// Text the events came from. Images are not kept.
  final String sourceText;
  final AiProvider provider;
  final String model;

  /// For opening the events in the review screen again.
  ///
  /// The events get new ids, and with them new iCalendar UIDs: calendars can
  /// silently skip an event whose UID they have seen before, for example after
  /// a failed import was deleted.
  ExtractionResult toResult() => ExtractionResult(
    events: [
      for (final event in events)
        EventModel.fromJson(event.toJson()..remove('id')),
    ],
    input: ExtractionInput(text: sourceText),
    provider: provider,
    model: model,
  );

  factory LastExport.fromJson(Map<String, dynamic> json) => LastExport(
    events: [
      for (final event in json['events'] as List)
        EventModel.fromJson(event as Map<String, dynamic>),
    ],
    exportedAt: DateTime.parse(json['exportedAt'] as String),
    sourceText: json['sourceText'] as String? ?? '',
    provider: AiProvider.fromId(json['provider'] as String?),
    model: json['model'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'events': [for (final event in events) event.toJson()],
    'exportedAt': exportedAt.toIso8601String(),
    'sourceText': sourceText,
    'provider': provider.id,
    'model': model,
  };
}

/// Remembers the [LastExport] for [maxAge], so that events are not lost when
/// the calendar app fails to import them. EventSnap never learns whether an
/// import worked: it only knows that the file was handed over.
///
/// Kept in a file in the app-private cache directory: it survives Android
/// closing EventSnap behind the calendar app and is not part of backups.
class LastExportStore extends ChangeNotifier {
  LastExportStore({
    Future<Directory> Function()? directoryProvider,
    DateTime Function()? clock,
  }) : _directoryProvider = directoryProvider ?? getTemporaryDirectory,
       _clock = clock ?? DateTime.now;

  static const String fileName = 'last_export.json';
  static const Duration maxAge = Duration(hours: 24);

  final Future<Directory> Function() _directoryProvider;
  final DateTime Function() _clock;
  LastExport? _value;

  /// The last export, or null if there is none or it is older than [maxAge].
  LastExport? get value {
    final value = _value;
    if (value == null || _clock().difference(value.exportedAt) > maxAge) {
      return null;
    }
    return value;
  }

  /// Loads what an earlier session stored. Never throws.
  Future<void> load() async {
    try {
      final json = await read();
      if (json == null || _value != null) return;
      _value = LastExport.fromJson(jsonDecode(json) as Map<String, dynamic>);
      if (value == null) {
        await clear();
      } else {
        notifyListeners();
      }
    } catch (e) {
      debugPrint('LastExportStore: cannot load: $e');
    }
  }

  /// Remembers [events], which came from [source], as the last export. Call
  /// before handing them over. Never throws: a failed write must not stop
  /// the export (the events are then only kept in memory).
  Future<void> save(List<EventModel> events, ExtractionResult source) async {
    final value = _value = LastExport(
      events: List.unmodifiable(events),
      exportedAt: _clock(),
      sourceText: source.input.text,
      provider: source.provider,
      model: source.model,
    );
    notifyListeners();
    try {
      await write(jsonEncode(value.toJson()));
    } catch (e) {
      debugPrint('LastExportStore: cannot save: $e');
    }
  }

  /// Forgets the last export. Never throws.
  Future<void> clear() async {
    _value = null;
    notifyListeners();
    try {
      await write(null);
    } catch (e) {
      debugPrint('LastExportStore: cannot clear: $e');
    }
  }

  Future<File> get _file async =>
      File(p.join((await _directoryProvider()).path, fileName));

  @protected
  Future<String?> read() async {
    final file = await _file;
    return await file.exists() ? file.readAsString() : null;
  }

  /// Stores [json], or deletes the file when null.
  @protected
  Future<void> write(String? json) async {
    final file = await _file;
    if (json != null) {
      await file.writeAsString(json, flush: true);
    } else if (await file.exists()) {
      await file.delete();
    }
  }
}
