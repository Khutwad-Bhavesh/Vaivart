import 'dart:io';
import 'dart:isolate';
import 'package:path/path.dart' as p;
import '../services/android_bridge.dart';
import '../services/memory_optimizer.dart';
import 'pdf_tools_helper.dart';

void _appendTemplatePage(PdfDocument target, dynamic sourcePage) {
  final template = sourcePage.createTemplate();
  final page = target.pages.add();
  final clientSize = page.getClientSize();
  page.graphics.drawPdfTemplate(
    template,
    Offset.zero,
    Size(clientSize.width, clientSize.height),
  );
}

int _getPageCountIsolate(String sourcePath) {
  final bytes = File(sourcePath).readAsBytesSync();
  final doc = PdfDocument(inputBytes: bytes);
  try {
    return doc.pages.count as int;
  } finally {
    doc.dispose();
  }
}

Future<String> _mergeIsolate(List<String> sourcePaths, String outPath) async {
  final mergedDoc = PdfDocument();
  try {
    for (final path in sourcePaths) {
      final bytes = File(path).readAsBytesSync();
      final srcDoc = PdfDocument(inputBytes: bytes);
      try {
        final count = srcDoc.pages.count;
        for (int i = 0; i < count; i++) {
          _appendTemplatePage(mergedDoc, srcDoc.pages[i]);
        }
      } finally {
        srcDoc.dispose();
      }
    }
    File(outPath).writeAsBytesSync(await mergedDoc.save(), flush: true);
    return outPath;
  } finally {
    mergedDoc.dispose();
  }
}

Future<List<String>> _splitByRangeIsolate(
  String sourcePath,
  String outputDir,
  String rangeStr,
) async {
  final bytes = File(sourcePath).readAsBytesSync();
  final srcDoc = PdfDocument(inputBytes: bytes);
  try {
    final total = srcDoc.pages.count;
    final pages = PdfToolsConverter.parseRanges(rangeStr, total);
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outputs = <String>[];

    for (final pageNum in pages) {
      if (pageNum < 1 || pageNum > total) continue;
      final pdf = PdfDocument();
      try {
        _appendTemplatePage(pdf, srcDoc.pages[pageNum - 1]);
        final outPath = p.join(outputDir, '${baseName}_page$pageNum.pdf');
        File(outPath).writeAsBytesSync(await pdf.save(), flush: true);
        outputs.add(outPath);
      } finally {
        pdf.dispose();
      }
    }
    return outputs;
  } finally {
    srcDoc.dispose();
  }
}

Future<List<String>> _splitEveryNIsolate(
  String sourcePath,
  String outputDir,
  int n,
) async {
  final step = n < 1 ? 1 : n;
  final bytes = File(sourcePath).readAsBytesSync();
  final srcDoc = PdfDocument(inputBytes: bytes);
  try {
    final total = srcDoc.pages.count;
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outputs = <String>[];
    int chunk = 1;

    for (int start = 0; start < total; start += step) {
      final pdf = PdfDocument();
      try {
        final end = (start + step).clamp(0, total);
        for (int i = start; i < end; i++) {
          _appendTemplatePage(pdf, srcDoc.pages[i]);
        }
        final outPath = p.join(outputDir, '${baseName}_part$chunk.pdf');
        File(outPath).writeAsBytesSync(await pdf.save(), flush: true);
        outputs.add(outPath);
        chunk++;
      } finally {
        pdf.dispose();
      }
    }
    return outputs;
  } finally {
    srcDoc.dispose();
  }
}

Future<List<String>> _splitOddEvenIsolate(
  String sourcePath,
  String outputDir,
) async {
  final bytes = File(sourcePath).readAsBytesSync();
  final srcDoc = PdfDocument(inputBytes: bytes);
  try {
    final total = srcDoc.pages.count;
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outputs = <String>[];

    for (final isOdd in const [true, false]) {
      final pdf = PdfDocument();
      try {
        for (int i = 0; i < total; i++) {
          final pageNum = i + 1;
          if (isOdd ? pageNum.isOdd : pageNum.isEven) {
            _appendTemplatePage(pdf, srcDoc.pages[i]);
          }
        }
        final label = isOdd ? 'odd' : 'even';
        final outPath = p.join(outputDir, '${baseName}_$label.pdf');
        File(outPath).writeAsBytesSync(await pdf.save(), flush: true);
        outputs.add(outPath);
      } finally {
        pdf.dispose();
      }
    }
    return outputs;
  } finally {
    srcDoc.dispose();
  }
}

/// Handles PDF manipulations such as document merging, page splitting, and page counting.
class PdfToolsConverter {
  static Future<int> getPageCount(String sourcePath) async {
    if (Platform.isAndroid) {
      return AndroidBridge.getPdfPageCount(sourcePath);
    }
    return Isolate.run(() => _getPageCountIsolate(sourcePath));
  }

  static Future<String> merge({
    required List<String> sourcePaths,
    required String outputDir,
  }) async {
    final outPath = p.join(
        outputDir, 'merged_${DateTime.now().millisecondsSinceEpoch}.pdf');
    final pathsCopy = List<String>.of(sourcePaths);
    try {
      final result = await Isolate.run(() => _mergeIsolate(pathsCopy, outPath));
      if (Platform.isAndroid) {
        await AndroidBridge.exportToDownloads(result);
      }
      return result;
    } finally {
      MemoryOptimizer.trim(force: true);
    }
  }

  static Future<List<String>> splitByRange({
    required String sourcePath,
    required String outputDir,
    required String rangeStr,
  }) async {
    try {
      final results = await Isolate.run(
          () => _splitByRangeIsolate(sourcePath, outputDir, rangeStr));
      if (Platform.isAndroid) {
        for (final path in results) {
          await AndroidBridge.exportToDownloads(path);
        }
      }
      return results;
    } finally {
      MemoryOptimizer.trim(force: true);
    }
  }

  static Future<List<String>> splitEveryN({
    required String sourcePath,
    required String outputDir,
    required int n,
  }) async {
    try {
      final results = await Isolate.run(
          () => _splitEveryNIsolate(sourcePath, outputDir, n));
      if (Platform.isAndroid) {
        for (final path in results) {
          await AndroidBridge.exportToDownloads(path);
        }
      }
      return results;
    } finally {
      MemoryOptimizer.trim(force: true);
    }
  }

  static Future<List<String>> splitOddEven({
    required String sourcePath,
    required String outputDir,
  }) async {
    try {
      final results = await Isolate.run(
          () => _splitOddEvenIsolate(sourcePath, outputDir));
      if (Platform.isAndroid) {
        for (final path in results) {
          await AndroidBridge.exportToDownloads(path);
        }
      }
      return results;
    } finally {
      MemoryOptimizer.trim(force: true);
    }
  }

  static List<int> parseRanges(String rangeStr, int maxPage) {
    if (maxPage <= 0) return const [];
    final pages = <int>{};
    for (final part in rangeStr.split(',')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.contains('-')) {
        final bounds = trimmed.split('-');
        if (bounds.length != 2) continue;
        final rawStart = int.tryParse(bounds[0].trim()) ?? 1;
        final rawEnd = int.tryParse(bounds[1].trim()) ?? rawStart;
        if (rawStart > maxPage || rawEnd < 1 || rawStart > rawEnd) continue;
        final start = rawStart < 1 ? 1 : rawStart;
        final end = rawEnd > maxPage ? maxPage : rawEnd;
        for (int i = start; i <= end; i++) {
          pages.add(i);
        }
      } else {
        final page = int.tryParse(trimmed);
        if (page != null && page >= 1 && page <= maxPage) {
          pages.add(page);
        }
      }
    }
    return pages.toList()..sort();
  }
}
