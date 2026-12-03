import 'dart:io';
import 'package:path/path.dart' as p;
import '../services/android_bridge.dart';

enum JobStatus { waiting, converting, done, failed, cancelled }

/// Represents a single file conversion job and its available target formats.
class ConversionJob {
  final String id;
  final String sourcePath;
  final String fileName;
  final String extension;
  final String fileSize;
  final String? targetFormat;
  final String? resolution;
  final JobStatus status;
  final double progress;
  final int? processPid;
  final String? errorMessage;
  final String? outputUri;
  final String? outputDisplayPath;

  static const List<String> videoResolutions = [
    'Original',
    '4K',
    '1080p',
    '720p',
    '480p',
    '360p',
    '240p',
  ];

  static const List<String> imageResolutions = [
    'Original',
    '1920x1080',
    '1280x720',
    '1024x768',
    '800x600',
    '640x480',
  ];

  static const Set<String> _videoExtensions = {
    'mp4',
    'avi',
    'mkv',
    'mov',
    'webm',
    'flv',
    'wmv',
    '3gp',
    'm4v',
    'vob',
    'mts',
    'm2ts',
    'ts',
    'divx',
    'asf',
    'recordly',
  };

  static const Set<String> _imageExtensions = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'bmp',
    'tiff',
    'tif',
    'gif',
    'tga',
    'ico',
    'cur',
    'pvr',
    'exr',
    'psd',
    'svg',
    'heic',
  };

  static const List<String> _pdfOnly = ['PDF'];
  static const List<String> _resTresTargets = [
    'PNG',
    'JPG',
    'WEBP',
    'BMP',
    'TIFF',
    'TGA',
  ];
  static const List<String> _pnmExrPsdTargets = [
    'PNG',
    'JPG',
    'BMP',
    'TIFF',
    'WEBP',
    'TGA',
    'RES',
    'TRES',
  ];
  static const List<String> _altVideoTargets = [
    'MP4',
    'AVI',
    'MKV',
    'WEBM',
    'MOV',
    'FLV',
    'WMV',
    'GIF',
    'MP3',
  ];
  static const List<String> _shortAudioTargets = [
    'MP3',
    'WAV',
    'OGG',
    'FLAC',
    'AAC',
    'M4A',
    'OPUS',
  ];

  static const Map<String, List<String>> _formatMap = {
    // ── Images ──
    'jpg': [
      'PNG',
      'WEBP',
      'BMP',
      'TIFF',
      'GIF',
      'TGA',
      'ICO',
      'RES',
      'TRES',
      'PDF',
    ],
    'jpeg': [
      'PNG',
      'WEBP',
      'BMP',
      'TIFF',
      'GIF',
      'TGA',
      'ICO',
      'RES',
      'TRES',
      'PDF',
    ],
    'png': [
      'JPG',
      'WEBP',
      'BMP',
      'TIFF',
      'GIF',
      'TGA',
      'ICO',
      'RES',
      'TRES',
      'PDF',
    ],
    'webp': ['JPG', 'PNG', 'BMP', 'TIFF', 'TGA', 'RES', 'TRES', 'PDF'],
    'bmp': ['JPG', 'PNG', 'WEBP', 'TIFF', 'TGA', 'RES', 'TRES', 'PDF'],
    'tiff': ['JPG', 'PNG', 'WEBP', 'BMP', 'TGA', 'RES', 'TRES', 'PDF'],
    'tif': ['JPG', 'PNG', 'WEBP', 'BMP', 'TGA', 'RES', 'TRES', 'PDF'],
    'gif': ['JPG', 'PNG', 'WEBP', 'BMP', 'TIFF', 'TGA', 'RES', 'TRES'],
    'ico': ['PNG', 'JPG', 'BMP', 'TGA', 'RES', 'TRES'],
    'heic': ['JPG', 'PNG', 'WEBP', 'BMP', 'PDF', 'RES', 'TRES'],
    'svg': ['PNG', 'JPG', 'WEBP', 'RES', 'TRES', 'PDF'],
    'tga': ['PNG', 'JPG', 'BMP', 'TIFF', 'WEBP', 'RES', 'TRES'],
    'psd': _pnmExrPsdTargets,
    'pnm': _pnmExrPsdTargets,
    'pbm': _pnmExrPsdTargets,
    'pgm': _pnmExrPsdTargets,
    'ppm': _pnmExrPsdTargets,
    'exr': _pnmExrPsdTargets,
    'pvr': ['PNG', 'JPG', 'BMP', 'TIFF', 'RES', 'TRES'],
    'cur': ['PNG', 'JPG', 'BMP', 'RES', 'TRES'],
    'res': _resTresTargets,
    'tres': _resTresTargets,

    // ── Video ──
    'mp4': [
      'AVI',
      'MKV',
      'WEBM',
      'MOV',
      'FLV',
      'WMV',
      '3GP',
      'VOB',
      'TS',
      'GIF',
      'MP3',
    ],
    'avi': [
      'MP4',
      'MKV',
      'WEBM',
      'MOV',
      'FLV',
      'WMV',
      '3GP',
      'VOB',
      'TS',
      'GIF',
      'MP3',
    ],
    'mkv': [
      'MP4',
      'AVI',
      'WEBM',
      'MOV',
      'FLV',
      'WMV',
      '3GP',
      'VOB',
      'TS',
      'GIF',
      'MP3',
    ],
    'mov': [
      'MP4',
      'AVI',
      'MKV',
      'WEBM',
      'FLV',
      'WMV',
      '3GP',
      'VOB',
      'TS',
      'GIF',
      'MP3',
    ],
    'webm': [
      'MP4',
      'AVI',
      'MKV',
      'MOV',
      'FLV',
      'WMV',
      '3GP',
      'VOB',
      'TS',
      'GIF',
      'MP3',
    ],
    'recordly': [
      'MP4',
      'MKV',
      'AVI',
      'WEBM',
      'MOV',
      'FLV',
      'WMV',
      '3GP',
      'GIF',
      'MP3',
      'WAV',
    ],
    'flv': [
      'MP4',
      'AVI',
      'MKV',
      'WEBM',
      'MOV',
      'WMV',
      '3GP',
      'VOB',
      'TS',
      'GIF',
      'MP3',
    ],
    'wmv': [
      'MP4',
      'AVI',
      'MKV',
      'WEBM',
      'MOV',
      'FLV',
      '3GP',
      'VOB',
      'TS',
      'GIF',
      'MP3',
    ],
    '3gp': [
      'MP4',
      'AVI',
      'MKV',
      'WEBM',
      'MOV',
      'FLV',
      'WMV',
      'VOB',
      'TS',
      'GIF',
      'MP3',
    ],
    'vob': [
      'MP4',
      'AVI',
      'MKV',
      'WEBM',
      'MOV',
      'FLV',
      'WMV',
      '3GP',
      'TS',
      'GIF',
      'MP3',
    ],
    'mts': _altVideoTargets,
    'm2ts': _altVideoTargets,
    'ts': _altVideoTargets,
    'divx': _altVideoTargets,
    'asf': _altVideoTargets,

    // ── Audio ──
    'mp3': [
      'WAV',
      'OGG',
      'FLAC',
      'AAC',
      'M4A',
      'WMA',
      'AIFF',
      'OPUS',
      'AC3',
      'AU',
    ],
    'wav': [
      'MP3',
      'OGG',
      'FLAC',
      'AAC',
      'M4A',
      'WMA',
      'AIFF',
      'OPUS',
      'AC3',
      'AU',
    ],
    'ogg': [
      'MP3',
      'WAV',
      'FLAC',
      'AAC',
      'M4A',
      'WMA',
      'AIFF',
      'OPUS',
      'AC3',
      'AU',
    ],
    'flac': [
      'MP3',
      'WAV',
      'OGG',
      'AAC',
      'M4A',
      'WMA',
      'AIFF',
      'OPUS',
      'AC3',
      'AU',
    ],
    'aac': [
      'MP3',
      'WAV',
      'OGG',
      'FLAC',
      'M4A',
      'WMA',
      'AIFF',
      'OPUS',
      'AC3',
      'AU',
    ],
    'm4a': [
      'MP3',
      'WAV',
      'OGG',
      'FLAC',
      'AAC',
      'WMA',
      'AIFF',
      'OPUS',
      'AC3',
      'AU',
    ],
    'wma': [
      'MP3',
      'WAV',
      'OGG',
      'FLAC',
      'AAC',
      'M4A',
      'AIFF',
      'OPUS',
      'AC3',
      'AU',
    ],
    'aiff': [
      'MP3',
      'WAV',
      'OGG',
      'FLAC',
      'AAC',
      'M4A',
      'WMA',
      'OPUS',
      'AC3',
      'AU',
    ],
    'opus': [
      'MP3',
      'WAV',
      'OGG',
      'FLAC',
      'AAC',
      'M4A',
      'WMA',
      'AIFF',
      'AC3',
      'AU',
    ],
    'amr': _shortAudioTargets,
    'ac3': ['MP3', 'WAV', 'OGG', 'FLAC', 'AAC', 'M4A', 'WMA', 'AIFF', 'OPUS'],
    'au': _shortAudioTargets,
    'snd': _shortAudioTargets,
    'dts': ['MP3', 'WAV', 'OGG', 'FLAC', 'AAC', 'M4A', 'AC3'],
    'ra': ['MP3', 'WAV', 'OGG', 'FLAC', 'AAC'],
    'ram': ['MP3', 'WAV', 'OGG', 'FLAC', 'AAC'],

    // ── Documents ──
    'pdf': ['DOCX', 'MD', 'TXT', 'PNG', 'JPG', 'WEBP'],
    'docx': _pdfOnly,
    'doc': _pdfOnly,
    'txt': _pdfOnly,
    'md': _pdfOnly,
    'markdown': _pdfOnly,
    'html': _pdfOnly,
    'htm': _pdfOnly,
    'rtf': _pdfOnly,
    'odt': _pdfOnly,
    'odp': _pdfOnly,
    'pptx': _pdfOnly,
    'ppt': _pdfOnly,
    'epub': _pdfOnly,
    'xml': _pdfOnly,
    'json': ['PDF', 'CSV'],
    'yaml': _pdfOnly,
    'yml': _pdfOnly,
    'log': _pdfOnly,
    'ps': _pdfOnly,
    'xps': _pdfOnly,
    'oxps': _pdfOnly,
    'djvu': _pdfOnly,
    'djv': _pdfOnly,

    // ── Data ──
    'csv': ['XLSX', 'JSON', 'TSV', 'PDF'],
    'xlsx': ['CSV', 'JSON'],
    'tsv': ['CSV'],
    'ods': ['CSV', 'XLSX'],
  };

  static const List<String> _androidVideoTargetsApi29 = [
    'MP4',
    'WEBM',
    'MOV',
    '3GP',
    'GIF',
    'MP3',
    'M4A',
    'AAC',
    'WAV',
    'FLAC',
    'OGG',
    'OPUS',
  ];

  static const List<String> _androidVideoTargetsApi28 = [
    'MP4',
    'WEBM',
    'MOV',
    '3GP',
    'GIF',
    'MP3',
    'M4A',
    'AAC',
    'WAV',
    'FLAC',
  ];

  static const List<String> _androidAudioTargetsApi29 = [
    'MP3',
    'M4A',
    'WAV',
    'FLAC',
    'AAC',
    'OGG',
    'OPUS',
    'AMR',
  ];

  static const List<String> _androidAudioTargetsApi28 = [
    'MP3',
    'M4A',
    'WAV',
    'FLAC',
    'AAC',
    'AMR',
  ];

  static const List<String> _androidPdfTargets = [
    'PNG',
    'JPG',
    'WEBP',
    'MD',
    'TXT',
  ];

  const ConversionJob({
    this.id = '',
    required this.sourcePath,
    required this.fileName,
    required this.extension,
    required this.fileSize,
    this.targetFormat,
    this.resolution,
    this.status = JobStatus.waiting,
    this.progress = 0.0,
    this.processPid,
    this.errorMessage,
    this.outputUri,
    this.outputDisplayPath,
  });

  bool get isVideo => _videoExtensions.contains(extension.toLowerCase());

  bool get isImage => _imageExtensions.contains(extension.toLowerCase());

  static int _seqCounter = 0;

  static String formatFileSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  factory ConversionJob.fromFile(String path, {bool? isAndroidOverride}) {
    final name = p.basename(path);
    final ext = p.extension(path).replaceFirst('.', '').toUpperCase();
    String sizeStr = '';
    try {
      final f = File(path);
      if (f.existsSync()) {
        sizeStr = formatFileSize(f.lengthSync());
      }
    } catch (_) {}

    _seqCounter++;
    final jobId = '${DateTime.now().microsecondsSinceEpoch}_$_seqCounter';
    final formats = formatsForExtension(ext, isAndroidOverride: isAndroidOverride);

    return ConversionJob(
      id: jobId,
      sourcePath: path,
      fileName: name,
      extension: ext,
      fileSize: sizeStr,
      targetFormat: formats.isNotEmpty ? formats.first : null,
    );
  }

  static List<String> formatsForExtension(
    String extension, {
    bool? isAndroidOverride,
    bool? supportsOpusOggOverride,
  }) {
    final ext = extension.toLowerCase();
    final android = isAndroidOverride ?? Platform.isAndroid;
    if (!android) {
      return _formatMap[ext] ?? const [];
    }

    final opusOggMux = supportsOpusOggOverride ??
        AndroidBridge.capabilities?.opusOggMux ??
        (AndroidBridge.sdkInt == 0 || AndroidBridge.sdkInt >= 29);

    if (ext == 'pdf') {
      return _androidPdfTargets;
    }

    // Hide desktop office / Calibre / DjVu formats on Android
    const androidUnsupportedDocs = {
      'docx',
      'doc',
      'pptx',
      'ppt',
      'epub',
      'rtf',
      'odt',
      'odp',
      'ods',
      'ps',
      'xps',
      'oxps',
      'djvu',
      'djv',
    };
    if (androidUnsupportedDocs.contains(ext)) {
      return const [];
    }

    // Native Media3 / LAME / libFLAC video targets on Android
    if (_videoExtensions.contains(ext)) {
      const supportedVideoInputs = {
        'mp4',
        'mov',
        'mkv',
        'webm',
        '3gp',
        'm4v',
        'avi',
        'flv',
        'ts',
        'mts',
        'm2ts',
        'recordly',
      };
      if (!supportedVideoInputs.contains(ext)) return const [];
      final base =
          opusOggMux ? _androidVideoTargetsApi29 : _androidVideoTargetsApi28;
      // Put a non-identical target first so default isn't a no-op copy
      return base.where((t) => t.toLowerCase() != ext).toList(growable: false);
    }

    // Native MediaCodec / LAME / libFLAC audio targets on Android
    const supportedAudioInputs = {
      'mp3',
      'wav',
      'ogg',
      'flac',
      'aac',
      'm4a',
      'opus',
      'amr',
    };
    if (supportedAudioInputs.contains(ext)) {
      final base =
          opusOggMux ? _androidAudioTargetsApi29 : _androidAudioTargetsApi28;
      return base.where((t) => t.toLowerCase() != ext).toList(growable: false);
    }

    const legacyAudioBlocked = {'wma', 'aiff', 'ac3', 'au', 'snd', 'dts', 'ra', 'ram'};
    if (legacyAudioBlocked.contains(ext)) {
      return const [];
    }

    return _formatMap[ext] ?? const [];
  }

  ConversionJob copyWith({
    String? targetFormat,
    String? resolution,
    JobStatus? status,
    double? progress,
    int? processPid,
    bool clearProcessPid = false,
    String? errorMessage,
    bool clearError = false,
    String? outputUri,
    String? outputDisplayPath,
  }) {
    return ConversionJob(
      id: id,
      sourcePath: sourcePath,
      fileName: fileName,
      extension: extension,
      fileSize: fileSize,
      targetFormat: targetFormat ?? this.targetFormat,
      resolution: resolution ?? this.resolution,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      processPid: clearProcessPid ? null : (processPid ?? this.processPid),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      outputUri: outputUri ?? this.outputUri,
      outputDisplayPath: outputDisplayPath ?? this.outputDisplayPath,
    );
  }

  List<String> get availableFormats => formatsForExtension(extension);
}
