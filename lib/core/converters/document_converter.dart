import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../engine/tool_resolver.dart';
import 'pdf_font_loader.dart';
import 'pdf_tools_helper.dart' as syncfusion;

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
final _wsRe = RegExp(r'\s+');
final _lineBreakRe = RegExp(r'\r?\n');
final _combiningMarkStartRe = RegExp(
  r'^[\u0300-\u036F\u0900-\u0903\u093A-\u094F\u0951-\u0957\u0962-\u0963\u200C\u200D]',
);

final _multiNewlineRe = RegExp(r'\n{3,}');
final _bulletRe = RegExp(r'[\uF0B7\u2022\u25CF\u25AA\u25E6]\s*');

String _sanitizeForFallbackPdf(String text) {
  return text
      .replaceAll('•', '-')
      .replaceAll('—', '--')
      .replaceAll('–', '-')
      .replaceAll('“', '"')
      .replaceAll('”', '"')
      .replaceAll('‘', "'")
      .replaceAll('’', "'");
}

class _IsolateFonts {
  final pw.ThemeData? theme;
  final pw.Font mono;
  final List<pw.Font> fallback;
  final bool hasUnicodeFont;

  const _IsolateFonts({
    required this.theme,
    required this.mono,
    required this.fallback,
    required this.hasUnicodeFont,
  });
}

_IsolateFonts _buildIsolateFonts(PdfFontBundle bundle) {
  pw.Font? toFont(Uint8List? bytes) {
    if (bytes == null || bytes.isEmpty) return null;
    return pw.Font.ttf(ByteData.sublistView(bytes));
  }

  final regular = toFont(bundle.regular);
  final bold = toFont(bundle.bold);
  final italic = toFont(bundle.italic);
  final mono = toFont(bundle.mono) ?? pw.Font.courier();
  final devanagari = toFont(bundle.devanagari);
  final fallback = <pw.Font>[
    if (devanagari != null) devanagari,
  ];

  if (regular != null) {
    final theme = pw.ThemeData.withFont(
      base: regular,
      bold: bold ?? regular,
      italic: italic ?? regular,
      boldItalic: bold ?? regular,
      fontFallback: fallback,
    );
    return _IsolateFonts(
      theme: theme,
      mono: mono,
      fallback: fallback,
      hasUnicodeFont: true,
    );
  }

  return _IsolateFonts(
    theme: null,
    mono: mono,
    fallback: fallback,
    hasUnicodeFont: false,
  );
}

Future<String> _writeTextLinesToPdf(
  String content,
  String outPath,
  PdfFontBundle fontBundle,
) async {
  final fonts = _buildIsolateFonts(fontBundle);
  final pdf = pw.Document(theme: fonts.theme);
  final normalized =
      fonts.hasUnicodeFont ? content : _sanitizeForFallbackPdf(content);
  final lines = normalized.split('\n');

  for (var i = 0; i < lines.length; i += 40) {
    final end = i + 40 > lines.length ? lines.length : i + 40;
    final chunk = lines.sublist(i, end);
    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(40),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: chunk
            .map((line) => pw.Text(
                  line,
                  style: pw.TextStyle(
                    fontSize: 11,
                    fontFallback: fonts.fallback,
                  ),
                ))
            .toList(),
      ),
    ));
  }

  File(outPath).writeAsBytesSync(await pdf.save(), flush: true);
  return outPath;
}

Future<String> _txtToPdfIsolate(
  String sourcePath,
  String outPath,
  PdfFontBundle fontBundle,
) {
  final content = File(sourcePath).readAsStringSync();
  return _writeTextLinesToPdf(content, outPath, fontBundle);
}

Future<String> _htmlToPdfIsolate(
  String sourcePath,
  String outPath,
  PdfFontBundle fontBundle,
) {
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
  return _writeTextLinesToPdf(text, outPath, fontBundle);
}

Future<String> _jsonToPdfIsolate(
  String sourcePath,
  String outPath,
  PdfFontBundle fontBundle,
) {
  final raw = File(sourcePath).readAsStringSync();
  String prettyJson;
  try {
    final decoded = jsonDecode(raw);
    prettyJson = const JsonEncoder.withIndent('  ').convert(decoded);
  } catch (_) {
    prettyJson = raw;
  }
  return _writeTextLinesToPdf(prettyJson, outPath, fontBundle);
}

List<pw.InlineSpan> _parseInlineSpans(
  String rawText,
  pw.TextStyle base,
  pw.Font mono,
  bool hasUnicodeFont,
) {
  final text =
      hasUnicodeFont ? rawText : _sanitizeForFallbackPdf(rawText);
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
        style: base.copyWith(font: mono, fontSize: (base.fontSize ?? 11) - 1),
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

Future<String> _mdToPdfIsolate(
  String sourcePath,
  String outPath,
  PdfFontBundle fontBundle,
) async {
  final lines = File(sourcePath).readAsStringSync().split('\n');
  final fonts = _buildIsolateFonts(fontBundle);
  final pdf = pw.Document(theme: fonts.theme);
  final baseStyle = pw.TextStyle(fontSize: 11, fontFallback: fonts.fallback);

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
              style: pw.TextStyle(
                font: fonts.mono,
                fontSize: 9,
                fontFallback: fonts.fallback,
              ),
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
            fontFallback: fonts.fallback,
          ),
          cellStyle: pw.TextStyle(fontSize: 9, fontFallback: fonts.fallback),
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
          text: fonts.hasUnicodeFont ? text : _sanitizeForFallbackPdf(text),
          style: pw.TextStyle(
            fontSize: sizes[level] ?? 12,
            fontWeight: pw.FontWeight.bold,
            fontFallback: fonts.fallback,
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
                  fontFallback: fonts.fallback,
                ),
                fonts.mono,
                fonts.hasUnicodeFont,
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
            pw.Text(
              fonts.hasUnicodeFont ? '•  ' : '-  ',
              style: baseStyle,
            ),
            pw.Expanded(
              child: pw.RichText(
                text: pw.TextSpan(
                  children: _parseInlineSpans(
                      text, baseStyle, fonts.mono, fonts.hasUnicodeFont),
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
            pw.Text('$number. ', style: baseStyle),
            pw.Expanded(
              child: pw.RichText(
                text: pw.TextSpan(
                  children: _parseInlineSpans(
                      text, baseStyle, fonts.mono, fonts.hasUnicodeFont),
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
        children: _parseInlineSpans(
            line, baseStyle, fonts.mono, fonts.hasUnicodeFont),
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
          style: pw.TextStyle(
            font: fonts.mono,
            fontSize: 9,
            fontFallback: fonts.fallback,
          ),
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

String _joinRawTokens(List<String> tokens) {
  final sb = StringBuffer();
  for (final token in tokens) {
    if (sb.isNotEmpty && !_combiningMarkStartRe.hasMatch(token)) {
      sb.write(' ');
    }
    sb.write(token);
  }
  return sb.toString();
}

String _extractTextSyncfusionIsolate(String sourcePath) {
  final bytes = File(sourcePath).readAsBytesSync();
  final doc = syncfusion.PdfDocument(inputBytes: bytes);
  try {
    final extractor = syncfusion.PdfTextExtractor(doc);
    final raw = extractor.extractText().trim();
    if (raw.isEmpty) return '';

    final layout = extractor.extractText(layoutText: true).trim();
    if (layout.isEmpty) return raw;

    // package:pdf positions each word via Td without emitting literal space
    // characters, causing layoutText:true to concatenate words while raw
    // extractText() separates positioned tokens with newlines. Reconstruct
    // missing spaces by aligning layout lines with raw tokens.
    final rawTokens = raw
        .split(_lineBreakRe)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (rawTokens.isEmpty) return layout;

    final layoutLines = layout.split(_lineBreakRe);
    final out = StringBuffer();
    int ti = 0;

    for (final layoutLine in layoutLines) {
      final compactLine = layoutLine.replaceAll(_wsRe, '');
      if (compactLine.isEmpty) {
        out.writeln();
        continue;
      }

      final lineTokens = <String>[];
      int pos = 0;
      bool matched = true;
      while (pos < compactLine.length && ti < rawTokens.length) {
        final token = rawTokens[ti];
        final compactToken = token.replaceAll(_wsRe, '');
        if (compactToken.isEmpty) {
          ti++;
          continue;
        }
        if (!compactLine.startsWith(compactToken, pos)) {
          matched = false;
          break;
        }
        lineTokens.add(token);
        pos += compactToken.length;
        ti++;
      }

      if (!matched || pos != compactLine.length) {
        return layout.contains(' ') ? layout : _joinRawTokens(rawTokens);
      }

      final trimmedLayout = layoutLine.trim();
      if (trimmedLayout.contains(' ') &&
          trimmedLayout.split(_wsRe).length >= lineTokens.length) {
        out.writeln(trimmedLayout);
      } else {
        out.writeln(_joinRawTokens(lineTokens));
      }
    }

    if (ti < rawTokens.length) {
      out.writeln(_joinRawTokens(rawTokens.sublist(ti)));
    }

    return out.toString().trim();
  } finally {
    doc.dispose();
  }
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
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.pdf');
    final fontBundle = await loadPdfFontBundle();
    return Isolate.run(() => _txtToPdfIsolate(sourcePath, outPath, fontBundle));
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

  static Future<String> pdfToTxt({
    required String sourcePath,
    required String outputDir,
  }) async {
    final text = await _extractTextFromPdf(sourcePath: sourcePath);
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.txt');
    await File(outPath).writeAsString(text);
    return outPath;
  }

  static Future<String> _extractTextFromPdf({
    required String sourcePath,
  }) async {
    // 1. Try poppler pdftotext on desktop
    if (!Platform.isAndroid) {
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

      // 2. Try Ghostscript txtwrite device on desktop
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
    }

    // 3. Try Syncfusion PdfTextExtractor in background isolate (works on Android & Desktop)
    try {
      final sfText =
          await Isolate.run(() => _extractTextSyncfusionIsolate(sourcePath));
      if (sfText.trim().isNotEmpty) {
        return _cleanExtractedText(sfText);
      }
    } catch (_) {}

    // 4. Pure Dart stream decompression fallback (CLI/TUI or basic PDFs)
    try {
      final pureText =
          await Isolate.run(() => _extractTextPureDartIsolate(sourcePath));
      if (pureText.trim().isNotEmpty) {
        return _cleanExtractedText(pureText);
      }
    } catch (_) {}

    // 5. Try Tesseract OCR on desktop if scanned PDF
    if (!Platform.isAndroid) {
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
    }

    throw Exception(
        'Could not extract selectable text from this PDF (it may be scanned or image-only).');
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

    return mdToPdfDart(sourcePath: sourcePath, outputDir: outputDir);
  }

  static Future<String> mdToPdfDart({
    required String sourcePath,
    required String outputDir,
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.pdf');
    final fontBundle = await loadPdfFontBundle();
    return Isolate.run(() => _mdToPdfIsolate(sourcePath, outPath, fontBundle));
  }

  /// Pure Dart HTML → PDF fallback (strips tags, renders as plain text PDF)
  static Future<String> htmlToPdfDart({
    required String sourcePath,
    required String outputDir,
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.pdf');
    final fontBundle = await loadPdfFontBundle();
    return Isolate.run(
        () => _htmlToPdfIsolate(sourcePath, outPath, fontBundle));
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
  }) async {
    final baseName = p.basenameWithoutExtension(sourcePath);
    final outPath = p.join(outputDir, '$baseName.pdf');
    final fontBundle = await loadPdfFontBundle();
    return Isolate.run(
        () => _jsonToPdfIsolate(sourcePath, outPath, fontBundle));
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
