import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

/// Safe cross-platform PDF print helper.
/// Prevents macOS/Windows CUPS hangs when no printer is connected and
/// automatically offers a 1-click "Save / Open PDF" fallback.
class PrintHelper {
  static Printer? _cachedPrinter;

  static bool get isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  /// Prints [pdfBytes] safely with timeout & no-printer protection.
  static Future<void> printPdf(
    BuildContext context, {
    required Uint8List pdfBytes,
    required String fileName,
    PdfPageFormat format = PdfPageFormat.a4,
    bool directPrint = false,
  }) async {
    // Web uses browser print dialog directly
    if (!isDesktop) {
      try {
        await Printing.layoutPdf(
          format: format,
          name: fileName,
          onLayout: (_) async => pdfBytes,
        );
      } catch (e) {
        if (context.mounted) {
          await _showFallbackDialog(
            context,
            title: 'Print Interrupted',
            message: 'Could not open browser print dialog ($e). You can still download the PDF.',
            pdfBytes: pdfBytes,
            fileName: fileName,
          );
        }
      }
      return;
    }

    // Desktop (macOS / Windows / Linux): pre-check printers with timeout so CUPS never hangs the UI
    List<Printer> printers = [];
    try {
      printers = await Printing.listPrinters().timeout(const Duration(seconds: 4));
    } catch (_) {
      printers = [];
    }

    final availablePrinters = printers.where((p) => p.isAvailable).toList();
    final usablePrinters = availablePrinters.isNotEmpty ? availablePrinters : printers;

    if (usablePrinters.isEmpty) {
      if (context.mounted) {
        await _showFallbackDialog(
          context,
          title: 'No Printer Connected',
          message:
              'No active printer was detected on this computer.\n\nConnect a printer or save/preview the PDF file below.',
          pdfBytes: pdfBytes,
          fileName: fileName,
        );
      }
      return;
    }

    // If cached printer was unplugged/removed, clear cache
    if (_cachedPrinter != null &&
        !usablePrinters.any((p) => p.url == _cachedPrinter!.url)) {
      _cachedPrinter = null;
    }

    if (directPrint) {
      try {
        if (_cachedPrinter == null) {
          if (usablePrinters.length == 1) {
            _cachedPrinter = usablePrinters.first;
          } else if (context.mounted) {
            _cachedPrinter = await Printing.pickPrinter(context: context)
                .timeout(const Duration(seconds: 20), onTimeout: () => null);
          }
        }
        if (_cachedPrinter == null) return; // user cancelled picker

        final ok = await Future<bool>.value(
          Printing.directPrintPdf(
            printer: _cachedPrinter!,
            format: format,
            name: fileName,
            onLayout: (_) async => pdfBytes,
          ),
        ).timeout(const Duration(seconds: 15));

        if (ok && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Sent $fileName directly to ${_cachedPrinter!.name}'),
              backgroundColor: const Color(0xFF059669),
            ),
          );
          return;
        }
        if (!ok && context.mounted) {
          _cachedPrinter = null;
          await _showFallbackDialog(
            context,
            title: 'Printer Did Not Respond',
            message: 'The printer rejected or cancelled the print job. You can save/preview the PDF instead.',
            pdfBytes: pdfBytes,
            fileName: fileName,
          );
        }
        return;
      } catch (e) {
        _cachedPrinter = null;
        if (context.mounted) {
          await _showFallbackDialog(
            context,
            title: 'Direct Print Failed',
            message: 'Could not reach the printer ($e).\n\nYou can save or preview the PDF instead.',
            pdfBytes: pdfBytes,
            fileName: fileName,
          );
        }
        return;
      }
    }

    // Standard desktop print sheet (only called after confirming at least 1 printer exists)
    try {
      await Printing.layoutPdf(
        format: format,
        name: fileName,
        onLayout: (_) async => pdfBytes,
      ).timeout(const Duration(seconds: 30));
    } catch (e) {
      if (context.mounted) {
        await _showFallbackDialog(
          context,
          title: 'Print Dialog Unavailable',
          message: 'The system print sheet could not complete ($e).\n\nYou can save or preview the PDF instead.',
          pdfBytes: pdfBytes,
          fileName: fileName,
        );
      }
    }
  }

  /// Opens OS Share / Save PDF sheet cleanly
  static Future<void> saveOrSharePdf(
    BuildContext context, {
    required Uint8List pdfBytes,
    required String fileName,
  }) async {
    try {
      await Printing.sharePdf(bytes: pdfBytes, filename: fileName);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not save PDF: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  static Future<void> _showFallbackDialog(
    BuildContext context, {
    required String title,
    required String message,
    required Uint8List pdfBytes,
    required String fileName,
  }) async {
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            const Icon(Icons.print_disabled_rounded, color: Color(0xFFD97706)),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          ],
        ),
        content: Text(message, style: const TextStyle(fontSize: 13.5, color: Color(0xFF334155))),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await saveOrSharePdf(context, pdfBytes: pdfBytes, fileName: fileName);
            },
            icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
            label: const Text('Save / Preview PDF'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0F172A),
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
