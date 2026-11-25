import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;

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

  Future<Uint8List?> tryAsset(String name) async {
    try {
      final bd = await rootBundle.load('assets/fonts/$name');
      return bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
    } catch (_) {
      return null;
    }
  }

  _cached = PdfFontBundle(
    regular: await tryAsset('NotoSans-Regular.ttf'),
    bold: await tryAsset('NotoSans-Bold.ttf'),
    italic: await tryAsset('NotoSans-Italic.ttf'),
    mono: await tryAsset('NotoSansMono-Regular.ttf'),
    devanagari: await tryAsset('NotoSansDevanagari-Regular.ttf'),
  );
  return _cached!;
}
