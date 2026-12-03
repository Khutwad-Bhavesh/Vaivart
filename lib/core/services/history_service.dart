import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../engine/engine_config.dart';

/// Represents a completed conversion log entry.
class HistoryEntry {
  final String fileName;
  final String fromFormat;
  final String toFormat;
  final String outputPath;
  final String? contentUri;
  final String? displayPath;
  final DateTime convertedAt;
  final bool success;

  HistoryEntry({
    required this.fileName,
    required this.fromFormat,
    required this.toFormat,
    required this.outputPath,
    this.contentUri,
    this.displayPath,
    required this.convertedAt,
    required this.success,
  });

  String get openTarget => contentUri?.isNotEmpty == true ? contentUri! : outputPath;

  String get readableLocation =>
      displayPath?.isNotEmpty == true ? displayPath! : outputPath;

  Map<String, dynamic> toJson() => {
        'fileName': fileName,
        'fromFormat': fromFormat,
        'toFormat': toFormat,
        'outputPath': outputPath,
        if (contentUri != null) 'contentUri': contentUri,
        if (displayPath != null) 'displayPath': displayPath,
        'convertedAt': convertedAt.toIso8601String(),
        'success': success,
      };

  factory HistoryEntry.fromJson(Map<String, dynamic> json) => HistoryEntry(
        fileName: json['fileName'] as String? ?? '',
        fromFormat: json['fromFormat'] as String? ?? '',
        toFormat: json['toFormat'] as String? ?? '',
        outputPath: json['outputPath'] as String? ?? '',
        contentUri: json['contentUri'] as String?,
        displayPath: json['displayPath'] as String?,
        convertedAt: DateTime.tryParse(json['convertedAt'] as String? ?? '') ??
            DateTime.now(),
        success: json['success'] as bool? ?? false,
      );
}

class HistoryService {
  static const int _maxEntries = 100;
  static String? historyDirOverride;
  static final StreamController<void> _changes =
      StreamController<void>.broadcast();

  static Stream<void> get onChanged => _changes.stream;

  static Future<List<HistoryEntry>> getHistory() async {
    final file = _getHistoryFile();
    if (!await file.exists()) return [];
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return [];
      final entries = <HistoryEntry>[];
      for (final item in decoded) {
        final map = _decodeEntryItem(item);
        if (map != null) {
          entries.add(HistoryEntry.fromJson(map));
        }
      }
      return entries.reversed.toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> addEntry(HistoryEntry entry) async {
    try {
      final file = _getHistoryFile();
      final items = <Map<String, dynamic>>[];
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is List) {
          for (final item in decoded) {
            final map = _decodeEntryItem(item);
            if (map != null) items.add(map);
          }
        }
      }
      items.add(entry.toJson());
      if (items.length > _maxEntries) {
        items.removeRange(0, items.length - _maxEntries);
      }
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(items));
      if (!_changes.isClosed) _changes.add(null);
    } catch (_) {}
  }

  static Future<void> clearHistory() async {
    try {
      final file = _getHistoryFile();
      if (await file.exists()) await file.delete();
      if (!_changes.isClosed) _changes.add(null);
    } catch (_) {}
  }

  static Map<String, dynamic>? _decodeEntryItem(dynamic item) {
    try {
      if (item is Map<String, dynamic>) return item;
      if (item is Map) return Map<String, dynamic>.from(item);
      if (item is String) {
        final inner = jsonDecode(item);
        if (inner is Map) return Map<String, dynamic>.from(inner);
      }
    } catch (_) {}
    return null;
  }

  static File _getHistoryFile() {
    return File(p.join(
        historyDirOverride ?? EngineConfig.getConfigDirPath(),
        'history.json'));
  }
}
