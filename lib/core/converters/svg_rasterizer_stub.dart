import 'dart:typed_data';

Future<Uint8List> rasterizeSvgToPngBytes(
  String svgXml, {
  int? targetWidth,
  int? targetHeight,
  bool opaqueWhite = false,
}) async {
  throw UnsupportedError('Flutter SVG rasterization requires Flutter UI.');
}
