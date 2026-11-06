import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../engine/tool_resolver.dart';

// Pre-compiled regular expressions to avoid per-line / per-block allocations.
final _pdfStreamStartRe = RegExp(r'stream\r?\n');
final _pdfBtEtRe = RegExp(r'BT(.*?)ET', dotAll: true);
final _pdfTjRe = RegExp(r"\(([^)]*)\)\s*(?:Tj|')");
final _pdfTjArrayRe = RegExp(r'\[(.*?)\]\s*TJ');
final _pdfInnerStrRe = RegExp(r'\(([^)]*)\)');

final _mdTableSepRe = RegExp(r'^\|[\s\-:]+(\|[\s\-:]+)+\|$');
final _mdHrRe = RegExp(r'^(\*{3,}|-{3,}|_{3,})$');
final _mdHeadingRe = RegExp(r'^(#{1,6})\s+(.*)');
final _mdUlRe = RegExp(r'^(\s*)[-*+]\s+(.*)');
final _mdOlRe = RegExp(r'^(\s*)(\d+)\.\s+(.*)');
final _mdInlineRe = RegExp(
  r'(`[^`]+`)'
  r'|(\*\*\*[^*]+\*\*\*)'
  r'|(\*\*[^*]+\*\*)'
  r'|(\*[^*]+\*)',
);

final _htmlStyleRe = RegExp(r'<style[^>]*>.*?</style>', dotAll: true);
final _htmlScriptRe = RegExp(r'<script[^>]*>.*?</script>', dotAll: true);
final _htmlBrRe = RegExp(r'<br\s*/?>', caseSensitive: false);
final _htmlPRe = RegExp(r'<p[^>]*>', caseSensitive: false);
final _htmlTagRe = RegExp(r'<[^>]+>');
final _multiNewlineRe = RegExp(r'\n{3,}');
final _bulletRe = RegExp(r'[\uF0B7\u2022\u25CF\u25AA\u25E6]\s*');

String _sanitizeForPdf(String text) {
  return text
      .replaceAll('•', '-')
      .replaceAll('—', '--')
      .replaceAll('–', '-')
      .replaceAll('“', '"')
      .replaceAll('”', '"')
      .replaceAll('‘', "'")
      .replaceAll('’', "'");
}

Future<String> _writeTextLinesToPdf(String content, String outPath) async {
  final pdf = pw.Document();
  final lines = _sanitizeForPdf(content).split('\n');

  for (var i = 0; i < lines.length; i += 40) {
    final end = i + 40 > lines.length ? lines.length : i + 40;
    final chunk = lines.sublist(i, end);
    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(40),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: chunk
            .map((line) =>
                pw.Text(line, style: const pw.TextStyle(fontSize: 11)))
            .toList(),
      ),
    ));
  }

  File(outPath).writeAsBytesSync(await pdf.save(), flush: true);
  return outPath;
}

Future<String> _txtToPdfIsolate(String sourcePath, String outPath) {
  final content = File(sourcePath).readAsStringSync();
  return _writeTextLinesToPdf(content, outPath);
}

Future<String> _htmlToPdfIsolate(String sourcePath, String outPath) {
  final html = File(sourcePath).readAsStringSync();
  final text = html
      .replaceAll(_htmlStyleRe, '')
      .replaceAll(_htmlScriptRe, '')
      .replaceAll(_htmlBrRe, '\n')
      .replaceAll(_htmlPRe, '\n')
      .replaceAll(_htmlTagRe, '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll(_multiNewlineRe, '\n\n')
      .trim();
  return _writeTextLinesToPdf(text, outPath);
}

Future<String> _jsonToPdfIsolate(String sourcePath, String outPath) {
  final raw = File(sourcePath).readAsStringSync();
  String prettyJson;
  try {
    final decoded = jsonDecode(raw);
    prettyJson = const JsonEncoder.withIndent('  ').convert(decoded);
  } catch (_) {
    prettyJson = raw;
  }
  return _writeTextLinesToPdf(prettyJson, outPath);
}

List<pw.InlineSpan> _parseInlineSpans(
    String rawText, pw.TextStyle base, pw.Font courier) {
  final text = _sanitizeForPdf(rawText);
  final spans = <pw.InlineSpan>[];

  int cursor = 0;
  for (final match in _mdInlineRe.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(pw.TextSpan(
          text: text.substring(cursor, match.start), style: base));
    }

    final raw = match.group(0)!;
    if (raw.startsWith('`')) {
      spans.add(pw.TextSpan(
        text: raw.substring(1, raw.length - 1),
        style: base.copyWith(
            font: courier, fontSize: (base.fontSize ?? 11) - 1),
      ));
    } else if (raw.startsWith('***')) {
      spans.add(pw.TextSpan(
        text: raw.substring(3, raw.length - 3),
        style: base.copyWith(
            fontWeight: pw.FontWeight.bold, fontStyle: pw.FontStyle.italic),
      ));
    } else if (raw.startsWith('**')) {
      spans.add(pw.TextSpan(
        text: raw.substring(2, raw.length - 2),
        style: base.copyWith(fontWeight: pw.FontWeight.bold),
      ));
    } else if (raw.startsWith('*')) {
      spans.add(pw.TextSpan(
        text: raw.substring(1, raw.length - 1),
        style: base.copyWith(fontStyle: pw.FontStyle.italic),
      ));
    }
    cursor = match.end;
  }

  if (cursor < text.length) {
    spans.add(pw.TextSpan(text: text.substring(cursor), style: base));
  }

  return spans.isEmpty ? [pw.TextSpan(text: text, style: base)] : spans;
}

Future<String> _mdToPdfIsolate(String sourcePath, String outPath) async {
  final lines = File(sourcePath).readAsStringSync().split('\n');
  final pdf = pw.Document();
  final courier = pw.Font.courier();

  final widgets = <pw.Widget>[];
  bool inCodeBlock = false;
  final codeBuffer = StringBuffer();

  for (int i = 0; i < lines.length; i++) {
    final rawLine = lines[i];
    if (rawLine.trimLeft().startsWith('```')) {
      if (inCodeBlock) {
        widgets.add(
          pw.Container(
            padding: const pw.EdgeInsets.all(8),
            color: PdfColor.fromHex('#F5F5F5'),
            width: double.infinity,
            child: pw.Text(
              codeBuffer.toString().trimRight(),
              style: pw.TextStyle(font: courier, fontSize: 9),
            ),
          ),
        );
        widgets.add(pw.SizedBox(height: 6));
        codeBuffer.clear();
        inCodeBlock = false;
      } else {
        inCodeBlock = true;
      }
      continue;
    }
    if (inCodeBlock) {
      codeBuffer.writeln(rawLine);
      continue;
    }

    final line = rawLine.trimRight();

    if (line.trim().isEmpty) {
      widgets.add(pw.SizedBox(height: 8));
      continue;
    }

    if (line.trim().startsWith('|') && line.trim().endsWith('|')) {
      final tableLines = <String>[line.trim()];
      while (i + 1 < lines.length &&
          lines[i + 1].trim().startsWith('|') &&
          lines[i + 1].trim().endsWith('|')) {
        i++;
        tableLines.add(lines[i].trim());
      }

      final rows = <List<String>>[];
      for (final tl in tableLines) {
        if (_mdTableSepRe.hasMatch(tl)) continue;
        final cells = tl.split('|').map((c) => c.trim()).toList();
        if (cells.isNotEmpty && cells.first.isEmpty) cells.removeAt(0);
        if (cells.isNotEmpty && cells.last.isEmpty) cells.removeLast();
        if (cells.isNotEmpty) rows.add(cells);
      }

      if (rows.isNotEmpty) {
        widgets.add(pw.TableHelper.fromTextArray(
          data: rows,
          headerStyle: pw.TextStyle(
            fontWeight: pw.FontWeight.bold,
            fontSize: 10,
          ),
          cellStyle: const pw.TextStyle(fontSize: 9),
          cellAlignment: pw.Alignment.centerLeft,
          headerDecoration: pw.BoxDecoration(
            color: PdfColor.fromHex('#EEEEEE'),
          ),
          cellPadding:
              const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        ));
        widgets.add(pw.SizedBox(height: 8));
      }
      continue;
    }

    if (_mdHrRe.hasMatch(line.trim())) {
      widgets.add(pw.Divider(thickness: 1));
      widgets.add(pw.SizedBox(height: 4));
      continue;
    }

    final headingMatch = _mdHeadingRe.firstMatch(line);
    if (headingMatch != null) {
      final level = headingMatch.group(1)!.length;
      final text = headingMatch.group(2)!;
      const sizes = {1: 24.0, 2: 20.0, 3: 17.0, 4: 15.0, 5: 13.0, 6: 12.0};
      widgets.add(pw.SizedBox(height: level <= 2 ? 12.0 : 8.0));
      widgets.add(pw.RichText(
        text: pw.TextSpan(
          text: text,
          style: pw.TextStyle(
            fontSize: sizes[level] ?? 12,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      ));
      if (level <= 2) widgets.add(pw.Divider(thickness: 0.5));
      widgets.add(pw.SizedBox(height: 4));
      continue;
    }

    if (line.trimLeft().startsWith('> ')) {
      final quoteText = line.trimLeft().substring(2);
      widgets.add(
        pw.Container(
          padding: const pw.EdgeInsets.only(left: 12, top: 4, bottom: 4),
          decoration: pw.BoxDecoration(
            border: pw.Border(
                left: pw.BorderSide(width: 3, color: PdfColors.grey400)),
          ),
          child: pw.RichText(
            text: pw.TextSpan(
              children: _parseInlineSpans(
                quoteText,
                pw.TextStyle(
                  fontSize: 11,
                  color: PdfColors.grey700,
                  fontStyle: pw.FontStyle.italic,
                ),
                courier,
              ),
            ),
          ),
        ),
      );
      widgets.add(pw.SizedBox(height: 4));
      continue;
    }

    final ulMatch = _mdUlRe.firstMatch(line);
    if (ulMatch != null) {
      final indent = (ulMatch.group(1)!.length / 2).clamp(0, 4).toDouble();
      final text = ulMatch.group(2)!;
      widgets.add(pw.Padding(
        padding: pw.EdgeInsets.only(left: 16 + indent * 12),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text('•  ', style: const pw.TextStyle(fontSize: 11)),
            pw.Expanded(
              child: pw.RichText(
                text: pw.TextSpan(
                  children: _parseInlineSpans(
                      text, const pw.TextStyle(fontSize: 11), courier),
                ),
              ),
            ),
          ],
        ),
      ));
      widgets.add(pw.SizedBox(height: 2));
      continue;
    }

    final olMatch = _mdOlRe.firstMatch(line);
    if (olMatch != null) {
      final indent = (olMatch.group(1)!.length / 2).clamp(0, 4).toDouble();
      final number = olMatch.group(2)!;
      final text = olMatch.group(3)!;
      widgets.add(pw.Padding(
        padding: pw.EdgeInsets.only(left: 16 + indent * 12),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text('$number. ', style: const pw.TextStyle(fontSize: 11)),
            pw.Expanded(
              child: pw.RichText(
                text: pw.TextSpan(
                  children: _parseInlineSpans(
                      text, const pw.TextStyle(fontSize: 11), courier),
                ),
              ),
            ),
          ],
        ),
      ));
      widgets.add(pw.SizedBox(height: 2));
      continue;
    }

    widgets.add(pw.RichText(
      text: pw.TextSpan(
        children:
            _parseInlineSpans(line, const pw.TextStyle(fontSize: 11), courier),
      ),
    ));
    widgets.add(pw.SizedBox(height: 4));
  }

  if (inCodeBlock && codeBuffer.isNotEmpty) {
    widgets.add(
      pw.Container(
        padding: const pw.EdgeInsets.all(8),
        color: PdfColor.fromHex('#F5F5F5'),
        width: double.infinity,
        child: pw.Text(
          codeBuffer.toString().trimRight(),
          style: pw.TextStyle(font: courier, fontSize: 9),
        ),
      ),
    );
  }

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(40),
    build: (_) => widgets,
  ));

  File(outPath).writeAsBytesSync(await pdf.save(), flush: true);
  return outPath;
}

String _extractTextFromContentStream(String stream) {
  final sb = StringBuffer();
  for (final bt in _pdfBtEtRe.allMatches(stream)) {
    final block = bt.group(1) ?? '';
    for (final tj in _pdfTjRe.allMatches(block)) {
      final t = tj.group(1)?.trim();
      if (t != null && t.isNotEmpty) sb.writeln(t);
    }

    for (final arrayMatch in _pdfTjArrayRe.allMatches(block)) {
      final inner = arrayMatch.group(1) ?? '';
      final strParts =
          _pdfInnerStrRe.allMatches(inner).map((m) => m.group(1) ?? '').join();
      if (strParts.trim().isNotEmpty) {
        sb.writeln(strParts.trim());
      }
    }
  }
  return sb.toString();
}

String _extractTextPureDartIsolate(String sourcePath) {
  final bytes = File(sourcePath).readAsBytesSync();
  final latinString = latin1.decode(bytes, allowInvalid: true);
  final buffer = StringBuffer();

  for (final match in _pdfStreamStartRe.allMatches(latinString)) {
    final streamStart = match.end;
    final endIdx = latinString.indexOf('endstream', streamStart);
    if (endIdx == -1) continue;

    final streamBytes = Uint8List.sublistView(bytes, streamStart, endIdx);
    List<int>? decompressed;
    try {
      decompressed = ZLibDecoder().decodeBytes(streamBytes);
    } catch (_) {}

    final content = decompressed != null
        ? latin1.decode(decompressed, allowInvalid: true)
        : latin1.decode(streamBytes, allowInvalid: true);

    final extracted = _extractTextFromContentStream(content);
    if (extracted.isNotEmpty) {
      buffer.writeln(extracted);
    }
  }

  return buffer.toString().trim();
}

/// Handles document conversions for text, markdown, HTML, office formats, e-books, and code files.
class DocumentConverter {
  static Future<String> _getSoffice() async {
    final path = await ToolResolver.findExecutable('soffice');
    if (path == null) {
      throw Exception(
        'LibreOffice (soffice) not found. Please install LibreOffice or check your PATH in Settings.',
      );
    }
    return path;
  }

  static Future<String> _getEbookConvert() async {
    final path = await ToolResolver.findExecutable('ebook-convert');
    if (path == null) {
      throw Exception(
        'Calibre (ebook-convert) not found. Please install Calibre or check your PATH in Settings.',
      );
    }
    return path;
  }

  static Future<String> convertWithLibreOffice({
    required String sourcePath,
    required String outputDir,
    String targetFormat = 'pdf',
  }) async {
    final soffice = await _getSoffice();
    final targetExt = targetFormat.toLowerCase();
    final result = await Process.run(soffice, [
      '--headless',
      '--convert-to',
      targetExt,
      '--outdir',
      outputDir,
      sourcePath,
    ]);

    if (result.exitCode != 0) {
      throw Exception('LibreOffice error: ${result.stderr}');
    }

    final baseName = p.basenameWithoutExtension(sourcePath);
    return p.join(outputDir, '$baseName.$targetExt');
  }

  static Future<String> txtToPdf({
    required String sourcePath,
    required String outputDir,
  }) {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.pdf');
    return Isolate.run(() => _txtToPdfIsolate(sourcePath, outPath));
  }

  static Future<String> docxToPdf({
    required String sourcePath,
    required String outputDir,
  }) =>
      convertWithLibreOffice(sourcePath: sourcePath, outputDir: outputDir);

  static Future<String> pdfToDocx({
    required String sourcePath,
    required String outputDir,
  }) async {
    final text = await _extractTextFromPdf(sourcePath: sourcePath);
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.docx');
    await File(outPath).writeAsString(text);
    return outPath;
  }

  static Future<String> pdfToMd({
    required String sourcePath,
    required String outputDir,
  }) async {
    final text = await _extractTextFromPdf(sourcePath: sourcePath);
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.md');
    await File(outPath).writeAsString(text);
    return outPath;
  }

  static Future<String> _extractTextFromPdf({
    required String sourcePath,
  }) async {
    // 1. Try poppler pdftotext (highest fidelity, preserves layout & tables)
    try {
      final pdftotext = await ToolResolver.findExecutable('pdftotext');
      if (pdftotext != null) {
        final result =
            await Process.run(pdftotext, ['-layout', sourcePath, '-']);
        if (result.exitCode == 0 && result.stdout is String) {
          final out = (result.stdout as String).trim();
          if (out.isNotEmpty) {
            return _cleanExtractedText(out);
          }
        }
      }
    } catch (_) {}

    // 2. Try Ghostscript txtwrite device (gs / gswin64c / gswin32c)
    try {
      final gs = await ToolResolver.findExecutable('gs') ??
          await ToolResolver.findExecutable('gswin64c') ??
          await ToolResolver.findExecutable('gswin32c');
      if (gs != null) {
        final result = await Process.run(gs, [
          '-sDEVICE=txtwrite',
          '-dBATCH',
          '-dNOPAUSE',
          '-dSAFER',
          '-q',
          '-sOutputFile=-',
          sourcePath,
        ]);
        if (result.exitCode == 0 && result.stdout is String) {
          final out = (result.stdout as String).trim();
          if (out.isNotEmpty) {
            return _cleanExtractedText(out);
          }
        }
      }
    } catch (_) {}

    // 3. Pure Dart stream decompression in disposable isolate
    try {
      final pureText =
          await Isolate.run(() => _extractTextPureDartIsolate(sourcePath));
      if (pureText.trim().isNotEmpty) {
        return _cleanExtractedText(pureText);
      }
    } catch (_) {}

    // 4. Try Tesseract OCR if scanned PDF
    try {
      final tesseract = await ToolResolver.findExecutable('tesseract');
      final gs = await ToolResolver.findExecutable('gs') ??
          await ToolResolver.findExecutable('gswin64c') ??
          await ToolResolver.findExecutable('gswin32c');
      if (tesseract != null && gs != null) {
        final ocrText = await _extractViaOcr(
          sourcePath: sourcePath,
          gs: gs,
          tesseract: tesseract,
        );
        if (ocrText.trim().isNotEmpty) {
          return _cleanExtractedText(ocrText);
        }
      }
    } catch (_) {}

    return 'Could not extract text from this PDF.';
  }

  static String _cleanExtractedText(String raw) {
    var text = raw.replaceAll('\x0C', '\n\n---\n\n');
    text = text.replaceAll(_bulletRe, '- ');
    text = text.replaceAll(_multiNewlineRe, '\n\n');
    return text.trim();
  }

  static Future<String> _extractViaOcr({
    required String sourcePath,
    required String gs,
    required String tesseract,
  }) async {
    final tempDir = await Directory.systemTemp.createTemp('vaivart_ocr_');
    try {
      final pagePattern = p.join(tempDir.path, 'page_%03d.png');
      final gsResult = await Process.run(gs, [
        '-dSAFER',
        '-dBATCH',
        '-dNOPAUSE',
        '-sDEVICE=png16m',
        '-r300',
        '-sOutputFile=$pagePattern',
        sourcePath,
      ]);
      if (gsResult.exitCode != 0) return '';

      final pngFiles = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.png'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

      final sb = StringBuffer();
      for (final png in pngFiles) {
        final tessResult = await Process.run(tesseract, [
          png.path,
          'stdout',
        ]);
        if (tessResult.exitCode == 0 && tessResult.stdout is String) {
          sb.writeln(tessResult.stdout as String);
          sb.writeln('\n---\n');
        }
      }
      return sb.toString().trim();
    } catch (_) {
      return '';
    } finally {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  static Future<String> epubToPdf({
    required String sourcePath,
    required String outputDir,
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.pdf');
    final ebookConvert = await _getEbookConvert();

    final result = await Process.run(ebookConvert, [
      sourcePath,
      outPath,
    ]);

    if (result.exitCode != 0) {
      throw Exception('ebook-convert error: ${result.stderr}');
    }

    return outPath;
  }

  static Future<String> pptxToPdf({
    required String sourcePath,
    required String outputDir,
  }) =>
      convertWithLibreOffice(sourcePath: sourcePath, outputDir: outputDir);

  static Future<String> htmlToPdf({
    required String sourcePath,
    required String outputDir,
  }) =>
      convertWithLibreOffice(sourcePath: sourcePath, outputDir: outputDir);

  /// ──────────── Markdown → PDF ────────────
  static Future<String> mdToPdf({
    required String sourcePath,
    required String outputDir,
  }) async {
    // 1. Try LibreOffice on desktop platforms for high-fidelity markdown rendering
    if (!Platform.isAndroid && !Platform.isIOS) {
      try {
        final soffice = await ToolResolver.findExecutable('soffice');
        if (soffice != null) {
          final result = await Process.run(soffice, [
            '--headless',
            '--convert-to',
            'pdf',
            '--outdir',
            outputDir,
            sourcePath,
          ]);
          if (result.exitCode == 0) {
            final baseName = p.basenameWithoutExtension(sourcePath);
            final outPath = p.join(outputDir, '$baseName.pdf');
            if (await File(outPath).exists()) {
              return outPath;
            }
          }
        }
      } catch (_) {}
    }

    // 2. Pure Dart fallback in background isolate
    return mdToPdfDart(sourcePath: sourcePath, outputDir: outputDir);
  }

  static Future<String> mdToPdfDart({
    required String sourcePath,
    required String outputDir,
  }) {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.pdf');
    return Isolate.run(() => _mdToPdfIsolate(sourcePath, outPath));
  }

  /// Pure Dart HTML → PDF fallback (strips tags, renders as plain text PDF)
  static Future<String> htmlToPdfDart({
    required String sourcePath,
    required String outputDir,
  }) {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.pdf');
    return Isolate.run(() => _htmlToPdfIsolate(sourcePath, outPath));
  }

  static Future<String> rtfToPdf({
    required String sourcePath,
    required String outputDir,
  }) =>
      convertWithLibreOffice(sourcePath: sourcePath, outputDir: outputDir);

  static Future<String> odtToPdf({
    required String sourcePath,
    required String outputDir,
  }) =>
      convertWithLibreOffice(sourcePath: sourcePath, outputDir: outputDir);

  static Future<String> odpToPdf({
    required String sourcePath,
    required String outputDir,
  }) =>
      convertWithLibreOffice(sourcePath: sourcePath, outputDir: outputDir);

  static Future<String> jsonToPdf({
    required String sourcePath,
    required String outputDir,
  }) {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.pdf');
    return Isolate.run(() => _jsonToPdfIsolate(sourcePath, outPath));
  }

  static Future<String> xmlToPdf({
    required String sourcePath,
    required String outputDir,
  }) =>
      txtToPdf(sourcePath: sourcePath, outputDir: outputDir);

  static Future<String> yamlToPdf({
    required String sourcePath,
    required String outputDir,
  }) =>
      txtToPdf(sourcePath: sourcePath, outputDir: outputDir);

  static Future<String> logToPdf({
    required String sourcePath,
    required String outputDir,
  }) =>
      txtToPdf(sourcePath: sourcePath, outputDir: outputDir);
}
