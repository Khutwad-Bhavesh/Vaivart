import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;

class _IntPoint {
  final int x;
  final int y;
  const _IntPoint(this.x, this.y);
}

/// Converts raster images into multi-color scalable vector graphics (SVG)
/// using pure-Dart color quantization, despeckling, and contour path tracing.
class SvgVectorizer {
  SvgVectorizer._();

  /// Decodes raster [bytes] (JPEG, PNG, WebP, BMP, etc.) and traces vector paths
  /// into a self-contained SVG document string.
  static String rasterBytesToSvg(
    Uint8List bytes, {
    int? targetWidth,
    int? targetHeight,
    int maxTraceDim = 320,
    int maxColors = 24,
  }) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw Exception('Could not decode image for SVG conversion');
    }
    return rasterToSvg(
      decoded,
      targetWidth: targetWidth,
      targetHeight: targetHeight,
      maxTraceDim: maxTraceDim,
      maxColors: maxColors,
    );
  }

  /// Traces [srcImage] into an SVG document string.
  static String rasterToSvg(
    img.Image srcImage, {
    int? targetWidth,
    int? targetHeight,
    int maxTraceDim = 320,
    int maxColors = 24,
  }) {
    final image = _normalizeOrientation(srcImage);
    final origW = math.max(1, image.width);
    final origH = math.max(1, image.height);
    final (outW, outH, stretched) =
        _resolveOutputDimensions(origW, origH, targetWidth, targetHeight);

    var traceImage = _prepareTraceImage(image, maxTraceDim);
    if (traceImage.format != img.Format.uint8 ||
        traceImage.numChannels != 4 ||
        traceImage.hasPalette) {
      traceImage = traceImage.convert(
        format: img.Format.uint8,
        numChannels: 4,
        noAnimation: true,
      );
    }
    final traceW = traceImage.width;
    final traceH = traceImage.height;

    final quantized = _quantizeImage(traceImage, maxColors);
    if (traceW > 64 || traceH > 64) {
      _despeckle(quantized.labels, traceW, traceH, quantized.counts);
    }

    return _buildSvgDocument(
      quantized: quantized,
      traceW: traceW,
      traceH: traceH,
      outW: outW,
      outH: outH,
      stretched: stretched,
    );
  }

  static img.Image _normalizeOrientation(img.Image srcImage) {
    if (srcImage.exif.imageIfd.hasOrientation &&
        srcImage.exif.imageIfd.orientation != 1) {
      return img.bakeOrientation(srcImage);
    }
    return srcImage;
  }

  static (int, int, bool) _resolveOutputDimensions(
    int origW,
    int origH,
    int? targetWidth,
    int? targetHeight,
  ) {
    final hasW = targetWidth != null && targetWidth > 0;
    final hasH = targetHeight != null && targetHeight > 0;
    if (hasW && hasH) {
      return (targetWidth, targetHeight, true);
    }
    if (hasW) {
      final h = (origH * targetWidth / origW).round().clamp(1, 100000);
      return (targetWidth, h, false);
    }
    if (hasH) {
      final w = (origW * targetHeight / origH).round().clamp(1, 100000);
      return (w, targetHeight, false);
    }
    return (origW, origH, false);
  }

  static img.Image _prepareTraceImage(img.Image image, int maxTraceDim) {
    final w = image.width;
    final h = image.height;
    final longest = math.max(w, h);
    if (longest <= maxTraceDim) {
      return image;
    }
    final scale = maxTraceDim / longest;
    final traceW = (w * scale).round().clamp(1, maxTraceDim);
    final traceH = (h * scale).round().clamp(1, maxTraceDim);
    return img.copyResize(
      image,
      width: traceW,
      height: traceH,
      interpolation: img.Interpolation.average,
    );
  }

  static _QuantizedGrid _quantizeImage(img.Image image, int maxColors) {
    final w = image.width;
    final h = image.height;
    final labels = Int32List(w * h);
    final exactColorToIdx = <int, int>{};
    final paletteRgb = <int>[];
    bool hasTransparency = false;
    bool exceededMaxColors = false;

    var idx = 0;
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final px = image.getPixel(x, y);
        if (px.a < 128) {
          hasTransparency = true;
          labels[idx++] = -1;
          continue;
        }
        final rgb = ((px.r.toInt() & 0xFF) << 16) |
            ((px.g.toInt() & 0xFF) << 8) |
            (px.b.toInt() & 0xFF);
        var colorIdx = exactColorToIdx[rgb];
        if (colorIdx == null) {
          if (paletteRgb.length >= maxColors) {
            exceededMaxColors = true;
            break;
          }
          colorIdx = paletteRgb.length;
          exactColorToIdx[rgb] = colorIdx;
          paletteRgb.add(rgb);
        }
        labels[idx++] = colorIdx;
      }
      if (exceededMaxColors) break;
    }

    if (!exceededMaxColors) {
      final counts = List<int>.filled(paletteRgb.length, 0);
      for (final label in labels) {
        if (label >= 0) counts[label]++;
      }
      return _QuantizedGrid(
        labels: labels,
        paletteRgb: paletteRgb,
        counts: counts,
        hasTransparency: hasTransparency,
      );
    }

    return _quantizeMedianCutKMeans(image, maxColors);
  }

  /// Quantizes arbitrary raster images cleanly using 5-bit color histogram,
  /// Median-Cut splitting, weighted K-means refinement, and exact Euclidean lookup.
  static _QuantizedGrid _quantizeMedianCutKMeans(
    img.Image image,
    int maxColors,
  ) {
    final w = image.width;
    final h = image.height;
    final bucketsByKey = <int, _ColorBucket>{};
    bool hasTransparency = false;

    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final px = image.getPixel(x, y);
        if (px.a < 128) {
          hasTransparency = true;
          continue;
        }
        final r = px.r.toInt() & 0xFF;
        final g = px.g.toInt() & 0xFF;
        final b = px.b.toInt() & 0xFF;
        final key = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3);
        final bucket = bucketsByKey[key];
        if (bucket == null) {
          bucketsByKey[key] = _ColorBucket(r, g, b);
        } else {
          bucket.add(r, g, b);
        }
      }
    }

    final buckets = bucketsByKey.values.toList();
    if (buckets.isEmpty) {
      return _QuantizedGrid(
        labels: Int32List(w * h)..fillRange(0, w * h, -1),
        paletteRgb: const [],
        counts: const [],
        hasTransparency: hasTransparency,
      );
    }

    // Build initial centroids via Median-Cut on weighted color buckets.
    var centroids = _medianCutCentroids(buckets, maxColors);
    // Refine centroids with weighted K-means over the compact histogram buckets.
    centroids = _refineKMeans(buckets, centroids, iterations: 4);
    // Snap solid-color clusters to their densest bucket mean and sort largest-first
    // so merging near-identical centroids preserves primary colors over edge fringes.
    centroids = _snapDominantColorsAndSort(buckets, centroids);
    // Merge near-identical centroids (suppresses JPEG compression duplicates).
    centroids = _mergeCloseCentroids(centroids, minDistSq: 18 * 18);

    final paletteRgb = List<int>.generate(centroids.length, (i) {
      final c = centroids[i];
      return (c.$1.clamp(0, 255) << 16) |
          (c.$2.clamp(0, 255) << 8) |
          c.$3.clamp(0, 255);
    });

    final labels = Int32List(w * h);
    final counts = List<int>.filled(paletteRgb.length, 0);
    final nearestCache = <int, int>{};

    var idx = 0;
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final px = image.getPixel(x, y);
        if (px.a < 128) {
          labels[idx++] = -1;
          continue;
        }
        final r = px.r.toInt() & 0xFF;
        final g = px.g.toInt() & 0xFF;
        final b = px.b.toInt() & 0xFF;
        final exactKey = (r << 16) | (g << 8) | b;
        var cIdx = nearestCache[exactKey];
        if (cIdx == null) {
          cIdx = _findNearestCentroid(r, g, b, centroids);
          nearestCache[exactKey] = cIdx;
        }
        labels[idx++] = cIdx;
        counts[cIdx]++;
      }
    }

    return _QuantizedGrid(
      labels: labels,
      paletteRgb: paletteRgb,
      counts: counts,
      hasTransparency: hasTransparency,
    );
  }

  static List<(int, int, int)> _medianCutCentroids(
    List<_ColorBucket> allBuckets,
    int maxColors,
  ) {
    if (allBuckets.length <= maxColors) {
      return allBuckets
          .map((b) => (b.meanR, b.meanG, b.meanB))
          .toList(growable: false);
    }

    final boxes = <List<_ColorBucket>>[List<_ColorBucket>.from(allBuckets)];
    while (boxes.length < maxColors) {
      var bestBoxIdx = -1;
      var bestScore = -1.0;
      var bestAxis = 0;

      for (int i = 0; i < boxes.length; i++) {
        final box = boxes[i];
        if (box.length < 2) continue;
        var minR = 255, maxR = 0;
        var minG = 255, maxG = 0;
        var minB = 255, maxB = 0;
        var pop = 0;
        for (final b in box) {
          final mr = b.meanR;
          final mg = b.meanG;
          final mb = b.meanB;
          if (mr < minR) minR = mr;
          if (mr > maxR) maxR = mr;
          if (mg < minG) minG = mg;
          if (mg > maxG) maxG = mg;
          if (mb < minB) minB = mb;
          if (mb > maxB) maxB = mb;
          pop += b.count;
        }
        final spanR = maxR - minR;
        final spanG = maxG - minG;
        final spanB = maxB - minB;
        final maxSpan = math.max(spanR, math.max(spanG, spanB));
        if (maxSpan == 0) continue;
        // Weight by sqrt(population) so both large regions and vivid accents split well.
        final score = maxSpan * math.sqrt(pop);
        if (score > bestScore) {
          bestScore = score;
          bestBoxIdx = i;
          bestAxis = spanR >= spanG && spanR >= spanB
              ? 0
              : (spanG >= spanB ? 1 : 2);
        }
      }

      if (bestBoxIdx == -1) break;
      final target = boxes.removeAt(bestBoxIdx);
      target.sort((a, b) => switch (bestAxis) {
            0 => a.meanR.compareTo(b.meanR),
            1 => a.meanG.compareTo(b.meanG),
            _ => a.meanB.compareTo(b.meanB),
          });
      final mid = target.length ~/ 2;
      boxes.add(target.sublist(0, mid));
      boxes.add(target.sublist(mid));
    }

    return boxes.map((box) {
      var sr = 0, sg = 0, sb = 0, sc = 0;
      for (final b in box) {
        sr += b.sumR;
        sg += b.sumG;
        sb += b.sumB;
        sc += b.count;
      }
      if (sc == 0) return (0, 0, 0);
      return ((sr / sc).round(), (sg / sc).round(), (sb / sc).round());
    }).toList();
  }

  static List<(int, int, int)> _refineKMeans(
    List<_ColorBucket> buckets,
    List<(int, int, int)> initial, {
    required int iterations,
  }) {
    var centroids = List<(int, int, int)>.from(initial);
    final k = centroids.length;
    final sumR = Int64List(k);
    final sumG = Int64List(k);
    final sumB = Int64List(k);
    final sumW = Int64List(k);

    for (int iter = 0; iter < iterations; iter++) {
      sumR.fillRange(0, k, 0);
      sumG.fillRange(0, k, 0);
      sumB.fillRange(0, k, 0);
      sumW.fillRange(0, k, 0);

      for (final bucket in buckets) {
        final mr = bucket.meanR;
        final mg = bucket.meanG;
        final mb = bucket.meanB;
        final cIdx = _findNearestCentroid(mr, mg, mb, centroids);
        sumR[cIdx] += bucket.sumR;
        sumG[cIdx] += bucket.sumG;
        sumB[cIdx] += bucket.sumB;
        sumW[cIdx] += bucket.count;
      }

      for (int i = 0; i < k; i++) {
        final w = sumW[i];
        if (w > 0) {
          centroids[i] = (
            (sumR[i] / w).round(),
            (sumG[i] / w).round(),
            (sumB[i] / w).round(),
          );
        }
      }
    }
    return centroids;
  }

  static List<(int, int, int)> _snapDominantColorsAndSort(
    List<_ColorBucket> buckets,
    List<(int, int, int)> centroids,
  ) {
    final k = centroids.length;
    final totalPop = List<int>.filled(k, 0);
    final bestBucket = List<_ColorBucket?>.filled(k, null);

    for (final bucket in buckets) {
      final cIdx = _findNearestCentroid(
          bucket.meanR, bucket.meanG, bucket.meanB, centroids);
      totalPop[cIdx] += bucket.count;
      final prev = bestBucket[cIdx];
      if (prev == null || bucket.count > prev.count) {
        bestBucket[cIdx] = bucket;
      }
    }

    final ranked = List<({int r, int g, int b, int pop})>.generate(k, (i) {
      final top = bestBucket[i];
      if (top != null && totalPop[i] > 0 && top.count * 10 >= totalPop[i] * 3) {
        return (r: top.meanR, g: top.meanG, b: top.meanB, pop: totalPop[i]);
      }
      return (
        r: centroids[i].$1,
        g: centroids[i].$2,
        b: centroids[i].$3,
        pop: totalPop[i],
      );
    })
      ..sort((a, b) => b.pop.compareTo(a.pop));

    return ranked.map((c) => (c.r, c.g, c.b)).toList(growable: false);
  }

  static List<(int, int, int)> _mergeCloseCentroids(
    List<(int, int, int)> centroids, {
    required int minDistSq,
  }) {
    final kept = <(int, int, int)>[];
    for (final c in centroids) {
      var tooClose = false;
      for (final k in kept) {
        final dr = c.$1 - k.$1;
        final dg = c.$2 - k.$2;
        final db = c.$3 - k.$3;
        if (dr * dr + dg * dg + db * db < minDistSq) {
          tooClose = true;
          break;
        }
      }
      if (!tooClose) kept.add(c);
    }
    return kept;
  }

  static int _findNearestCentroid(
    int r,
    int g,
    int b,
    List<(int, int, int)> centroids,
  ) {
    var bestIdx = 0;
    var bestDist = 0x7fffffff;
    for (int i = 0; i < centroids.length; i++) {
      final c = centroids[i];
      final dr = r - c.$1;
      final dg = g - c.$2;
      final db = b - c.$3;
      final dist = dr * dr + dg * dg + db * db;
      if (dist < bestDist) {
        bestDist = dist;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  /// Removes isolated 1-pixel speckles caused by JPEG DCT ringing while
  /// preserving 1-pixel diagonal or orthogonal lines (checks 8-neighborhood).
  static void _despeckle(
    Int32List labels,
    int w,
    int h,
    List<int> counts,
  ) {
    for (int y = 1; y < h - 1; y++) {
      final rowOffset = y * w;
      for (int x = 1; x < w - 1; x++) {
        final idx = rowOffset + x;
        final c = labels[idx];
        if (c < 0) continue;

        final tl = labels[idx - w - 1];
        final t = labels[idx - w];
        final tr = labels[idx - w + 1];
        final l = labels[idx - 1];
        final r = labels[idx + 1];
        final bl = labels[idx + w - 1];
        final b = labels[idx + w];
        final br = labels[idx + w + 1];

        if (tl == c ||
            t == c ||
            tr == c ||
            l == c ||
            r == c ||
            bl == c ||
            b == c ||
            br == c) {
          continue;
        }

        // Replace isolated pixel with majority among valid 4-neighbors.
        final replacement = _majorityOrthogonalLabel(t, r, b, l);
        if (replacement >= 0 && replacement != c) {
          counts[c]--;
          counts[replacement]++;
          labels[idx] = replacement;
        }
      }
    }
  }

  static int _majorityOrthogonalLabel(int t, int r, int b, int l) {
    if (t == b && t >= 0) return t;
    if (l == r && l >= 0) return l;
    if (t == l && t >= 0) return t;
    if (t == r && t >= 0) return t;
    if (b == l && b >= 0) return b;
    if (b == r && b >= 0) return b;
    if (t >= 0) return t;
    if (l >= 0) return l;
    if (r >= 0) return r;
    if (b >= 0) return b;
    return -1;
  }

  static String _buildSvgDocument({
    required _QuantizedGrid quantized,
    required int traceW,
    required int traceH,
    required int outW,
    required int outH,
    required bool stretched,
  }) {
    final preserveAttr = stretched ? ' preserveAspectRatio="none"' : '';
    final sb = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln(
          '<svg xmlns="http://www.w3.org/2000/svg" width="$outW" height="$outH" viewBox="0 0 $traceW $traceH"$preserveAttr>');

    if (quantized.paletteRgb.isEmpty) {
      sb.writeln('</svg>');
      return sb.toString();
    }

    int? bgIdx;
    if (!quantized.hasTransparency) {
      var bestIdx = 0;
      for (int i = 1; i < quantized.counts.length; i++) {
        if (quantized.counts[i] > quantized.counts[bestIdx]) {
          bestIdx = i;
        }
      }
      if (quantized.counts[bestIdx] > 0) {
        bgIdx = bestIdx;
        final bgHex = _toHex(quantized.paletteRgb[bestIdx]);
        sb.writeln('  <rect width="$traceW" height="$traceH" fill="$bgHex"/>');
      }
    }

    // Order color layers largest-area-first so smaller details sit cleanly on top.
    final colorOrder = List<int>.generate(quantized.paletteRgb.length, (i) => i)
      ..sort((a, b) => quantized.counts[b].compareTo(quantized.counts[a]));

    final edgeBuffer = Uint8List((traceW + 1) * (traceH + 1));
    final longest = math.max(traceW, traceH);
    final epsilon = longest <= 64 ? 0.0 : 0.72;
    final useSeamStroke = longest > 64;

    for (final cIdx in colorOrder) {
      if (cIdx == bgIdx || quantized.counts[cIdx] == 0) continue;

      final loops = _extractColorContours(
        quantized.labels,
        traceW,
        traceH,
        cIdx,
        edgeBuffer,
      );
      if (loops.isEmpty) continue;

      final pathData = _formatLoopsAsPathData(
        loops,
        epsilon: epsilon,
      );
      if (pathData.isEmpty) continue;

      final hex = _toHex(quantized.paletteRgb[cIdx]);
      if (useSeamStroke) {
        // Subtle 0.25px stroke prevents subpixel anti-aliasing cracks between adjacent paths.
        sb.writeln(
            '  <path fill="$hex" fill-rule="evenodd" stroke="$hex" stroke-width="0.25" stroke-linejoin="round" d="$pathData"/>');
      } else {
        sb.writeln('  <path fill="$hex" fill-rule="evenodd" d="$pathData"/>');
      }
    }

    sb.writeln('</svg>');
    return sb.toString();
  }

  static String _toHex(int rgb) {
    final r = ((rgb >> 16) & 0xFF).toRadixString(16).padLeft(2, '0');
    final g = ((rgb >> 8) & 0xFF).toRadixString(16).padLeft(2, '0');
    final b = (rgb & 0xFF).toRadixString(16).padLeft(2, '0');
    return '#$r$g$b';
  }

  /// Extracts closed boundary loops around all pixels equal to [colorIdx]
  /// using directed half-edges on grid corners (0=Right, 1=Down, 2=Left, 3=Up).
  static List<List<_IntPoint>> _extractColorContours(
    Int32List labels,
    int w,
    int h,
    int colorIdx,
    Uint8List edges,
  ) {
    edges.fillRange(0, edges.length, 0);
    final stride = w + 1;

    for (int y = 0; y < h; y++) {
      final row = y * w;
      for (int x = 0; x < w; x++) {
        if (labels[row + x] != colorIdx) continue;
        if (y == 0 || labels[row - w + x] != colorIdx) {
          edges[y * stride + x] |= 1; // Top: (x,y) -> (x+1,y)
        }
        if (x == w - 1 || labels[row + x + 1] != colorIdx) {
          edges[y * stride + x + 1] |= 2; // Right: (x+1,y) -> (x+1,y+1)
        }
        if (y == h - 1 || labels[row + w + x] != colorIdx) {
          edges[(y + 1) * stride + x + 1] |= 4; // Bottom: (x+1,y+1) -> (x,y+1)
        }
        if (x == 0 || labels[row + x - 1] != colorIdx) {
          edges[(y + 1) * stride + x] |= 8; // Left: (x,y+1) -> (x,y)
        }
      }
    }

    const dx = [1, 0, -1, 0];
    const dy = [0, 1, 0, -1];
    final loops = <List<_IntPoint>>[];

    for (int sy = 0; sy <= h; sy++) {
      for (int sx = 0; sx <= w; sx++) {
        final startIdx = sy * stride + sx;
        var mask = edges[startIdx];
        while (mask != 0) {
          final startDir = _lowestSetBit(mask);
          edges[startIdx] &= ~(1 << startDir);
          mask = edges[startIdx];

          final vertices = <_IntPoint>[];
          var u = sx;
          var v = sy;
          var dir = startDir;
          var prevDir = -1;

          while (true) {
            if (dir != prevDir) {
              vertices.add(_IntPoint(u, v));
              prevDir = dir;
            }
            u += dx[dir];
            v += dy[dir];

            final vIdx = v * stride + u;
            final avail = edges[vIdx];
            final nextDir = _pickNextDir(
              avail: avail,
              inDir: dir,
              atStart: u == sx && v == sy,
              startDir: startDir,
            );
            if (nextDir < 0) {
              break;
            }
            edges[vIdx] &= ~(1 << nextDir);
            dir = nextDir;
          }

          if (vertices.length >= 3) {
            loops.add(vertices);
          }
        }
      }
    }

    return loops;
  }

  static int _lowestSetBit(int mask) {
    if ((mask & 1) != 0) return 0;
    if ((mask & 2) != 0) return 1;
    if ((mask & 4) != 0) return 2;
    return 3;
  }

  /// Prefers sharp right turn, then straight, then left turn to cleanly
  /// separate touching islands while enclosing nested holes consistently.
  static int _pickNextDir({
    required int avail,
    required int inDir,
    required bool atStart,
    required int startDir,
  }) {
    final right = (inDir + 1) & 3;
    final straight = inDir;
    final left = (inDir + 3) & 3;

    for (final candidate in [right, straight, left]) {
      if (atStart && candidate == startDir && (avail & (1 << candidate)) == 0) {
        return -1;
      }
      if ((avail & (1 << candidate)) != 0) {
        return candidate;
      }
    }
    return -1;
  }

  static String _formatLoopsAsPathData(
    List<List<_IntPoint>> loops, {
    required double epsilon,
  }) {
    final sb = StringBuffer();

    for (final poly in loops) {
      final area2 = _signedDoubleArea(poly).abs();
      if (area2 == 0) continue;

      final simplified = (epsilon > 0 && poly.length > 6)
          ? _simplifyClosedPolygon(poly, epsilon)
          : poly;
      final finalPoly =
          (simplified.length >= 3 && _signedDoubleArea(simplified).abs() > 0)
              ? simplified
              : poly;

      if (sb.isNotEmpty) sb.write(' ');
      sb
        ..write('M')
        ..write(finalPoly[0].x)
        ..write(' ')
        ..write(finalPoly[0].y);
      var prevX = finalPoly[0].x;
      var prevY = finalPoly[0].y;
      for (int i = 1; i < finalPoly.length; i++) {
        final pt = finalPoly[i];
        if (pt.y == prevY) {
          sb
            ..write(' H')
            ..write(pt.x);
        } else if (pt.x == prevX) {
          sb
            ..write(' V')
            ..write(pt.y);
        } else {
          sb
            ..write(' L')
            ..write(pt.x)
            ..write(' ')
            ..write(pt.y);
        }
        prevX = pt.x;
        prevY = pt.y;
      }
      sb.write(' Z');
    }

    return sb.toString();
  }

  static int _signedDoubleArea(List<_IntPoint> pts) {
    var sum = 0;
    final n = pts.length;
    for (int i = 0; i < n; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % n];
      sum += a.x * b.y - b.x * a.y;
    }
    return sum;
  }

  /// Splits closed loop deterministically at its top-leftmost vertex and the
  /// farthest opposite vertex so closed RDP simplification never collapses.
  static List<_IntPoint> _simplifyClosedPolygon(
    List<_IntPoint> pts,
    double epsilon,
  ) {
    final n = pts.length;
    var iMin = 0;
    for (int i = 1; i < n; i++) {
      if (pts[i].y < pts[iMin].y ||
          (pts[i].y == pts[iMin].y && pts[i].x < pts[iMin].x)) {
        iMin = i;
      }
    }

    final rotated = List<_IntPoint>.generate(n, (i) => pts[(iMin + i) % n]);
    var iMax = 1;
    var bestDist2 = -1;
    final origin = rotated[0];
    for (int i = 1; i < n; i++) {
      final dx = rotated[i].x - origin.x;
      final dy = rotated[i].y - origin.y;
      final d2 = dx * dx + dy * dy;
      if (d2 > bestDist2) {
        bestDist2 = d2;
        iMax = i;
      }
    }

    final chainA = _rdpOpen(rotated.sublist(0, iMax + 1), epsilon);
    final chainB = _rdpOpen([...rotated.sublist(iMax), origin], epsilon);

    final result = <_IntPoint>[
      ...chainA,
      ...chainB.sublist(1, chainB.length - 1),
    ];
    return result;
  }

  static List<_IntPoint> _rdpOpen(List<_IntPoint> pts, double epsilon) {
    final n = pts.length;
    if (n <= 2) return pts;

    final keep = Uint8List(n);
    keep[0] = 1;
    keep[n - 1] = 1;

    final epsSq = epsilon * epsilon;
    final stack = <(int, int)>[(0, n - 1)];

    while (stack.isNotEmpty) {
      final (start, end) = stack.removeLast();
      if (end - start < 2) continue;

      final a = pts[start];
      final b = pts[end];
      final vx = b.x - a.x;
      final vy = b.y - a.y;
      final lenSq = vx * vx + vy * vy;

      var maxDistSq = -1.0;
      var maxIdx = -1;
      for (int i = start + 1; i < end; i++) {
        final p = pts[i];
        final px = p.x - a.x;
        final py = p.y - a.y;
        final double distSq;
        if (lenSq == 0) {
          distSq = (px * px + py * py).toDouble();
        } else {
          final cross = px * vy - py * vx;
          distSq = (cross * cross) / lenSq;
        }
        if (distSq > maxDistSq) {
          maxDistSq = distSq;
          maxIdx = i;
        }
      }

      if (maxDistSq > epsSq && maxIdx != -1) {
        keep[maxIdx] = 1;
        stack.add((start, maxIdx));
        stack.add((maxIdx, end));
      }
    }

    final out = <_IntPoint>[];
    for (int i = 0; i < n; i++) {
      if (keep[i] != 0) out.add(pts[i]);
    }
    return out;
  }
}

class _ColorBucket {
  int sumR = 0;
  int sumG = 0;
  int sumB = 0;
  int count = 0;

  _ColorBucket(int r, int g, int b) {
    add(r, g, b);
  }

  void add(int r, int g, int b) {
    sumR += r;
    sumG += g;
    sumB += b;
    count++;
  }

  int get meanR => (sumR / count).round();
  int get meanG => (sumG / count).round();
  int get meanB => (sumB / count).round();
}

class _QuantizedGrid {
  final Int32List labels;
  final List<int> paletteRgb;
  final List<int> counts;
  final bool hasTransparency;

  const _QuantizedGrid({
    required this.labels,
    required this.paletteRgb,
    required this.counts,
    required this.hasTransparency,
  });
}
