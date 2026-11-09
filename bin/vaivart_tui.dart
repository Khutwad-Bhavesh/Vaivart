// || श्री ||

import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:vaivart/core/converters/converter_dispatcher.dart';
import 'package:vaivart/core/converters/ffmpeg_process_runner.dart';
import 'package:vaivart/core/engine/engine_config.dart';
import 'package:vaivart/core/engine/tool_resolver.dart';
import 'package:vaivart/core/models/conversion_job.dart';
import 'package:vaivart/core/services/history_service.dart';
import 'package:vaivart/core/services/output_service.dart';
import 'package:vaivart/core/converters/video_converter.dart';
import 'package:vaivart/tui/tui_ansi.dart';
import 'package:vaivart/tui/tui_app.dart';

/// Entry point for the Vaivart Terminal UI (TUI) and Command-Line Interface (CLI).
void main(List<String> args) async {
  // CLI/TUI prints PID cleanly via onProcessPid instead of raw stderr lines.
  FfmpegProcessRunner.debugLogger = (_) {};

  final filteredArgs = <String>[];
  for (final arg in args) {
    if (arg == '--debug' || arg == '-d') {
      FfmpegProcessRunner.debugOverride = true;
    } else {
      filteredArgs.add(arg);
    }
  }

  if (filteredArgs.isEmpty ||
      filteredArgs.contains('-i') ||
      filteredArgs.contains('--interactive') ||
      filteredArgs.contains('tui')) {
    await TuiApp().run();
    return;
  }

  final command = filteredArgs[0].toLowerCase();

  switch (command) {
    case 'convert':
    case '-c':
      await _handleConvertCli(filteredArgs.sublist(1));
      break;

    case 'tools':
    case 'inspector':
      await _handleToolsCli();
      break;

    case 'merge-video':
    case 'merge-videos':
      await _handleMergeVideoCli(filteredArgs.sublist(1));
      break;

    case 'history':
    case 'log':
      await _handleHistoryCli();
      break;

    case 'help':
    case '-h':
    case '--help':
      _printHelp();
      break;

    default:
      // Direct file conversion shorthand: vaivart input.png -t pdf
      if (File(command).existsSync()) {
        await _handleConvertCli(filteredArgs);
      } else {
        stdout.writeln('${TuiAnsi.coralRed}Unknown command or file not found: $command${TuiAnsi.reset}\n');
        _printHelp();
        exit(1);
      }
  }
}

Future<void> _handleConvertCli(List<String> args) async {
  if (args.isEmpty) {
    stdout.writeln('${TuiAnsi.coralRed}Error: Source file path required for conversion.${TuiAnsi.reset}');
    stdout.writeln('Usage: vaivart convert <source_file> -t <target_format> [-o <output_dir>]\n');
    exit(1);
  }

  String? sourcePath;
  String? targetFormat;
  String? resolution;
  String? outputDir;

  for (int i = 0; i < args.length; i++) {
    final arg = args[i];
    if ((arg == '-t' || arg == '--target') && i + 1 < args.length) {
      targetFormat = args[i + 1].toUpperCase();
      i++;
    } else if ((arg == '-r' || arg == '--resolution') && i + 1 < args.length) {
      resolution = args[i + 1];
      i++;
    } else if ((arg == '-o' || arg == '--output') && i + 1 < args.length) {
      outputDir = args[i + 1];
      i++;
    } else if (sourcePath == null && !arg.startsWith('-')) {
      sourcePath = arg;
    }
  }

  if (sourcePath == null || !File(sourcePath).existsSync()) {
    stdout.writeln('${TuiAnsi.coralRed}Error: Valid source file path required.${TuiAnsi.reset}');
    exit(1);
  }

  if (targetFormat == null || targetFormat.isEmpty) {
    stdout.writeln('${TuiAnsi.coralRed}Error: Target format required (-t <format>).${TuiAnsi.reset}');
    stdout.writeln('Example: vaivart convert sample.docx -t pdf');
    exit(1);
  }

  if (outputDir != null) {
    await OutputService.setOutputDir(outputDir);
  }

  final fileName = p.basename(sourcePath);
  final ext = p.extension(sourcePath).replaceAll('.', '');

  stdout.writeln('${TuiAnsi.cyan}${TuiAnsi.bold}Vaivart CLI Conversion (v1.2.0)${TuiAnsi.reset}');
  stdout.writeln('  Source: $fileName');
  stdout.writeln('  Target: $targetFormat');
  if (resolution != null) {
    stdout.writeln('  Resolution: $resolution');
  }

  final startTime = DateTime.now();

  try {
    final job = ConversionJob.fromFile(sourcePath).copyWith(
      targetFormat: targetFormat,
      resolution: resolution,
    );

    final outPath = await ConverterDispatcher.run(
      job,
      onProcessPid: (pid) =>
          stdout.writeln('  ${TuiAnsi.dim}FFmpeg PID (debug): $pid${TuiAnsi.reset}'),
    );

    stdout.writeln('\n${TuiAnsi.emerald}${TuiAnsi.bold}✔ Conversion successful!${TuiAnsi.reset}');
    stdout.writeln('  Output file: ${TuiAnsi.skyBlue}$outPath${TuiAnsi.reset}');
  } catch (e) {
    stdout.writeln('\n${TuiAnsi.coralRed}${TuiAnsi.bold}✖ Conversion failed!${TuiAnsi.reset}');
    stdout.writeln('  Reason: $e');

    await HistoryService.addEntry(
      HistoryEntry(
        fileName: fileName,
        fromFormat: ext.toUpperCase(),
        toFormat: targetFormat,
        outputPath: '',
        convertedAt: startTime,
        success: false,
      ),
    );
    exit(1);
  }
}

Future<void> _handleMergeVideoCli(List<String> args) async {
  if (args.length < 2) {
    stdout.writeln('${TuiAnsi.coralRed}Error: At least two video files are required to merge.${TuiAnsi.reset}');
    stdout.writeln('Usage: vaivart merge-video <video1> <video2> [video3...] [-o <output_dir>]\n');
    exit(1);
  }

  final files = <String>[];
  String? outputDir;

  for (int i = 0; i < args.length; i++) {
    final arg = args[i];
    if ((arg == '-o' || arg == '--output') && i + 1 < args.length) {
      outputDir = args[i + 1];
      i++;
    } else if (!arg.startsWith('-')) {
      if (!File(arg).existsSync()) {
        stdout.writeln('${TuiAnsi.coralRed}Error: File not found: $arg${TuiAnsi.reset}');
        exit(1);
      }
      files.add(arg);
    }
  }

  if (files.length < 2) {
    stdout.writeln('${TuiAnsi.coralRed}Error: At least two video files are required to merge.${TuiAnsi.reset}');
    exit(1);
  }

  if (outputDir != null) {
    await OutputService.setOutputDir(outputDir);
  }
  final targetDir = await OutputService.getOutputDir();

  stdout.writeln('${TuiAnsi.cyan}${TuiAnsi.bold}Vaivart CLI Video Merge${TuiAnsi.reset}');
  stdout.writeln('  Merging ${files.length} videos...');

  try {
    final outPath = await VideoConverter.mergeVideos(
      sourcePaths: files,
      outputDir: targetDir,
      onProcessPid: (pid) =>
          stdout.writeln('  ${TuiAnsi.dim}FFmpeg PID (debug): $pid${TuiAnsi.reset}'),
    );
    stdout.writeln('\n${TuiAnsi.emerald}${TuiAnsi.bold}✔ Merge successful!${TuiAnsi.reset}');
    stdout.writeln('  Output file: ${TuiAnsi.skyBlue}$outPath${TuiAnsi.reset}');
  } catch (e) {
    stdout.writeln('\n${TuiAnsi.coralRed}${TuiAnsi.bold}✖ Merge failed!${TuiAnsi.reset}');
    stdout.writeln('  Reason: $e');
    exit(1);
  }
}

Future<void> _handleToolsCli() async {
  final engine = await EngineConfig.getEngine();
  stdout.writeln('${TuiAnsi.cyan}${TuiAnsi.bold}Vaivart System Tools & Engine Matrix${TuiAnsi.reset}');
  stdout.writeln('Engine Mode: ${engine.name.toUpperCase()}\n');

  final tools = ['ffmpeg', 'soffice', 'ebook-convert', 'pandoc', 'gs', 'inkscape'];
  for (final exe in tools) {
    final path = await ToolResolver.findExecutable(exe);
    if (path != null) {
      stdout.writeln('  ${TuiAnsi.emerald}✔ $exe${TuiAnsi.reset}: $path');
    } else {
      stdout.writeln('  ${TuiAnsi.coralRed}✖ $exe${TuiAnsi.reset}: Not found');
    }
  }
}

Future<void> _handleHistoryCli() async {
  final history = await HistoryService.getHistory();
  stdout.writeln('${TuiAnsi.cyan}${TuiAnsi.bold}Vaivart Conversion History${TuiAnsi.reset} (Total: ${history.length})\n');

  for (final item in history.take(15)) {
    final status = item.success ? '${TuiAnsi.emerald}[OK]${TuiAnsi.reset}' : '${TuiAnsi.coralRed}[FAIL]${TuiAnsi.reset}';
    stdout.writeln('$status ${item.fileName} (${item.fromFormat} -> ${item.toFormat}) => ${item.outputPath}');
  }
}

void _printHelp() {
  stdout.write(TuiAnsi.getBanner());
  stdout.writeln('''
${TuiAnsi.bold}${TuiAnsi.cyan}USAGE:${TuiAnsi.reset}
  dart run bin/vaivart_tui.dart [COMMAND] [OPTIONS]

${TuiAnsi.bold}${TuiAnsi.cyan}COMMANDS:${TuiAnsi.reset}
  (no args)                        Launch interactive Terminal UI (TUI)
  convert <file> -t <target>       Convert file to specified target format
  merge-video <f1> <f2>...         Merge multiple videos into one
  tools                            Check system conversion tools (FFmpeg, LibreOffice, etc.)
  history                          Show past conversion logs
  help                             Show this help message

${TuiAnsi.bold}${TuiAnsi.cyan}OPTIONS:${TuiAnsi.reset}
  -t, --target <FORMAT>            Target format (e.g. PDF, PNG, MP3, WEBP)
  -r, --resolution <RES>           Target video resolution (e.g. 1080p, 720p, 480p, 360p, 240p)
  -o, --output <DIR>               Custom output directory path
  -i, --interactive                Force interactive TUI dashboard mode
  -d, --debug                      Show spawned FFmpeg process PID for debugging

${TuiAnsi.bold}${TuiAnsi.cyan}EXAMPLES:${TuiAnsi.reset}
  dart run bin/vaivart_tui.dart
  dart run bin/vaivart_tui.dart convert document.docx -t pdf
  dart run bin/vaivart_tui.dart convert video.mp4 -t avi -r 720p
  dart run bin/vaivart_tui.dart convert video.mp4 -t mp3 -o ~/Music
  dart run bin/vaivart_tui.dart merge-video part1.mp4 part2.mp4
''');
}
