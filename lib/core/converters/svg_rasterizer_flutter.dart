import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter_svg/flutter_svg.dart';

Future<Uint8List> rasterizeSvgToPngBytes(
  String svgXml, {
  int? targetWidth,
  int? targetHeight,
  bool opaqueWhite = false,
}) async {
  final pictureInfo = await vg.loadPicture(SvgStringLoader(svgXml), null);
  try {
    final srcW = pictureInfo.size.width > 0 ? pictureInfo.size.width : 512.0;
    final srcH = pictureInfo.size.height > 0 ? pictureInfo.size.height : 512.0;

    int dstW;
    int dstH;
    if (targetWidth != null &&
        targetHeight != null &&
        targetWidth > 0 &&
        targetHeight > 0) {
      dstW = targetWidth;
      dstH = targetHeight;
    } else {
      final minLongEdge = 1024.0;
      final longEdge = srcW > srcH ? srcW : srcH;
      final scale = longEdge < minLongEdge ? (minLongEdge / longEdge) : 1.0;
      dstW = (srcW * scale).round().clamp(1, 4096);
      dstH = (srcH * scale).round().clamp(1, 4096);
    }

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      ui.Rect.fromLTWH(0, 0, dstW.toDouble(), dstH.toDouble()),
    );
    if (opaqueWhite) {
      canvas.drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
    }
    canvas.scale(dstW / srcW, dstH / srcH);
    canvas.drawPicture(pictureInfo.picture);

    final recorded = recorder.endRecording();
    try {
      final image = await recorded.toImage(dstW, dstH);
      try {
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData == null) {
          throw Exception('Failed to encode rasterized SVG.');
        }
        return byteData.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    } finally {
      recorded.dispose();
    }
  } finally {
    pictureInfo.picture.dispose();
  }
}
