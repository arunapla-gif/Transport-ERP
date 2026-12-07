import 'dart:io';
import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

/// Lists macOS CUPS printers asynchronously via `/usr/bin/lpstat -p -d`.
/// Never touches AppKit's main thread (zero risk of macOS "Not Responding").
Future<List<Printer>> listMacCupsPrinters() async {
  if (!Platform.isMacOS) return const [];
  try {
    final result = await Process.run(
      '/usr/bin/lpstat',
      ['-p', '-d'],
    ).timeout(const Duration(seconds: 5));

    final output = '${result.stdout}\n${result.stderr}';
    String? defaultQueue;
    final defaultMatch =
        RegExp(r'system default destination:\s*(\S+)').firstMatch(output);
    if (defaultMatch != null) {
      defaultQueue = defaultMatch.group(1)?.trim();
    }

    final List<Printer> printers = [];
    final lineRegex = RegExp(r'^printer\s+(\S+)\s+(.*)$', multiLine: true);
    for (final m in lineRegex.allMatches(output)) {
      final queueName = m.group(1)?.trim() ?? '';
      final statusText = (m.group(2) ?? '').toLowerCase();
      if (queueName.isEmpty) continue;
      final isDisabled = statusText.contains('disabled');
      final isDefault = defaultQueue != null && queueName == defaultQueue;
      printers.add(
        Printer(
          url: queueName,
          name: queueName.replaceAll('_', ' '),
          isDefault: isDefault,
          isAvailable: !isDisabled,
        ),
      );
    }

    // Put the system default printer first
    printers.sort((a, b) {
      if (a.isDefault == b.isDefault) return a.name.compareTo(b.name);
      return a.isDefault ? -1 : 1;
    });
    return printers;
  } catch (_) {
    return const [];
  }
}

/// Prints a PDF directly to a macOS CUPS queue via `/usr/bin/lp` in a separate
/// background OS process. Never calls NSPrintOperation on the AppKit main thread,
/// so AirPrint / Bonjour / Wi-Fi printers (e.g. Canon GX1070) NEVER freeze the app.
Future<({bool ok, String message})> printPdfViaMacCups({
  required String queueName,
  required Uint8List pdfBytes,
  required String fileName,
  required PdfPageFormat format,
}) async {
  if (!Platform.isMacOS) {
    return (ok: false, message: 'Not running on macOS.');
  }

  File? tempFile;
  try {
    final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final ts = DateTime.now().millisecondsSinceEpoch;
    tempFile = File('${Directory.systemTemp.path}/transport_erp_${ts}_$safeName');
    await tempFile.writeAsBytes(pdfBytes, flush: true);

    // Map PdfPageFormat to clean CUPS media & orientation flags
    final double shortSide =
        format.width < format.height ? format.width : format.height;
    final double longSide =
        format.width > format.height ? format.width : format.height;
    final bool isLandscape = format.width > format.height;

    // A5 is ~420 x 595 pt (148 x 210 mm); A4 is ~595 x 842 pt (210 x 297 mm)
    final bool isA5 = shortSide < 460 && longSide < 650;
    final String mediaArg = isA5 ? 'media=A5' : 'media=A4';

    final args = <String>[
      '-d',
      queueName,
      '-t',
      fileName,
      '-o',
      mediaArg,
      '-o',
      'fit-to-page',
      if (isLandscape) ...['-o', 'orientation-requested=4'],
      tempFile.path,
    ];

    final result = await Process.run('/usr/bin/lp', args)
        .timeout(const Duration(seconds: 15));

    // lp copies the file into /var/spool/cups before exiting; clean up temp file shortly after
    final fileToDelete = tempFile;
    Future.delayed(const Duration(seconds: 10), () {
      try {
        if (fileToDelete.existsSync()) fileToDelete.deleteSync();
      } catch (_) {}
    });

    if (result.exitCode == 0) {
      final out = result.stdout.toString().trim();
      return (ok: true, message: out.isNotEmpty ? out : 'Spool job accepted');
    } else {
      final err = result.stderr.toString().trim();
      return (
        ok: false,
        message: err.isNotEmpty ? err : 'CUPS lp exited with code ${result.exitCode}'
      );
    }
  } catch (e) {
    try {
      if (tempFile != null && tempFile.existsSync()) tempFile.deleteSync();
    } catch (_) {}
    return (ok: false, message: e.toString());
  }
}

