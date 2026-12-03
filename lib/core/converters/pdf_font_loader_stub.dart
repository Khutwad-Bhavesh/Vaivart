import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;

class PdfFontBundle {
  final Uint8List? regular;
  final Uint8List? bold;
  final Uint8List? italic;
  final Uint8List? mono;
  final Uint8List? devanagari;

  const PdfFontBundle({
    this.regular,
    this.bold,
    this.italic,
    this.mono,
    this.devanagari,
  });

  bool get hasPrimaryFonts => regular != null;
}

PdfFontBundle? _cached;

Future<PdfFontBundle> loadPdfFontBundle() async {
  if (_cached != null) return _cached!;

  Uint8List? tryLoad(String name) {
    final candidates = [
      p.join(Directory.current.path, 'assets', 'fonts', name),
      p.join(p.dirname(Platform.resolvedExecutable), 'assets', 'fonts', name),
      p.join(p.dirname(Platform.script.toFilePath()), '..', 'assets', 'fonts', name),
    ];
    for (final path in candidates) {
      try {
        final f = File(path);
        if (f.existsSync()) return f.readAsBytesSync();
      } catch (_) {}
    }
    return null;
  }

  _cached = PdfFontBundle(
    regular: tryLoad('NotoSans-Regular.ttf'),
    bold: tryLoad('NotoSans-Bold.ttf'),
    italic: tryLoad('NotoSans-Italic.ttf'),
    mono: tryLoad('NotoSansMono-Regular.ttf'),
    devanagari: tryLoad('NotoSansDevanagari-Regular.ttf'),
  );
  return _cached!;
}
