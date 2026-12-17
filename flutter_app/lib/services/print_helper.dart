import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'error_reporter.dart';
import 'api_service.dart';
import 'macos_cups_printer_stub.dart'
    if (dart.library.io) 'macos_cups_printer_io.dart';

/// Safe cross-platform PDF print helper.
/// On macOS, calling NSPrintOperation (Printing.layoutPdf / pickPrinter) when a
/// configured printer is unplugged/offline blocks the AppKit main thread and
/// causes "Not Responding". To prevent macOS from ever freezing, we show an
/// instant in-app PdfPreview dialog (pure raster, zero CUPS query) with
/// 1-click "Save / Open in Preview" and optional "Send to Printer".
class PrintHelper {
  static bool get isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  static bool get isMacOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  /// Always previews [pdfBytes] first on Desktop (Windows/macOS/Linux),
  /// then prints cleanly from the preview dialog. Web & Mobile use the OS/browser print preview.
  static Future<void> printPdf(
    BuildContext context, {
    required Uint8List pdfBytes,
    required String fileName,
    PdfPageFormat format = PdfPageFormat.a4,
    bool directPrint = false,
  }) async {
    ApiService.logPrintEvent(fileName, mode: 'PRINT');
    // Web & Mobile use browser / OS print preview dialog directly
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
            message: 'Could not open print dialog ($e). You can still download the PDF.',
            pdfBytes: pdfBytes,
            fileName: fileName,
          );
        }
      }
      return;
    }

    // Desktop (Windows, macOS, Linux): Always show instant in-app PDF Preview first!
    if (context.mounted) {
      await _showInAppPdfPreview(
        context,
        pdfBytes: pdfBytes,
        fileName: fileName,
        format: format,
      );
    }
  }

  /// Sends the previewed PDF to the printer:
  /// - Windows/Linux: Opens the native OS Print Dialog with exact page format (A5 Landscape for GC / A4 for GDM).
  /// - macOS: Uses safe non-blocking CUPS printer picker + `lp` so offline printers never freeze macOS.
  static Future<void> _sendFromPreview(
    BuildContext ctx, {
    required Uint8List pdfBytes,
    required String fileName,
    required PdfPageFormat format,
  }) async {
    if (!isMacOS) {
      try {
        final printed = await Printing.layoutPdf(
          format: format,
          name: fileName,
          onLayout: (_) async => pdfBytes,
        );
        if (printed && ctx.mounted) {
          Navigator.of(ctx).pop();
        }
      } catch (e, st) {
        ErrorReporter.report(e, st, source: 'PrintHelper.layoutPdf', contextInfo: fileName);
        if (ctx.mounted) {
          ScaffoldMessenger.of(ctx).showSnackBar(
            SnackBar(
              content: Text('Could not open Print Dialog ($e). Use "Save / Open PDF" instead.'),
              backgroundColor: const Color(0xFFDC2626),
            ),
          );
        }
      }
      return;
    }

    List<Printer> printers = [];
    try {
      printers = await listMacCupsPrinters().timeout(const Duration(seconds: 5));
    } catch (_) {}
    if (!ctx.mounted) return;
    if (printers.isEmpty) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        const SnackBar(
          content: Text('No printer connected on this Mac. Use "Save / Open PDF" instead.'),
          backgroundColor: Color(0xFFD97706),
        ),
      );
      return;
    }
    final chosen = await _showSafePrinterPicker(
      ctx,
      printers: printers,
      pdfBytes: pdfBytes,
      fileName: fileName,
      format: format,
    );
    if (chosen == null || !ctx.mounted) return;
    try {
      final res = await printPdfViaMacCups(
        queueName: chosen.url,
        pdfBytes: pdfBytes,
        fileName: fileName,
        format: format,
      );
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(
            content: Text(
              res.ok
                  ? 'Sent $fileName to ${chosen.name}'
                  : res.message,
            ),
            backgroundColor: res.ok ? const Color(0xFF059669) : const Color(0xFFD97706),
          ),
        );
        if (res.ok) {
          Navigator.of(ctx).pop();
        }
      }
    } catch (_) {
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          const SnackBar(
            content: Text('Printer timed out (offline/unplugged). Use "Save / Open PDF".'),
            backgroundColor: Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  /// Instant, zero-CUPS in-app PDF preview dialog (never freezes macOS!)
  static Future<void> _showInAppPdfPreview(
    BuildContext context, {
    required Uint8List pdfBytes,
    required String fileName,
    required PdfPageFormat format,
    String? bannerMessage,
  }) async {
    await showDialog(
      context: context,
      builder: (ctx) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyP, meta: true): () =>
              _sendFromPreview(ctx, pdfBytes: pdfBytes, fileName: fileName, format: format),
          const SingleActivator(LogicalKeyboardKey.keyP, control: true): () =>
              _sendFromPreview(ctx, pdfBytes: pdfBytes, fileName: fileName, format: format),
        },
        child: Focus(
          autofocus: true,
          child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SizedBox(
          width: 820,
          height: 680,
          child: Column(
            children: [
              // Top bar
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                decoration: const BoxDecoration(
                  color: Color(0xFF0F172A),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.picture_as_pdf_rounded, color: Colors.white, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        fileName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => saveOrSharePdf(ctx, pdfBytes: pdfBytes, fileName: fileName),
                      icon: const Icon(Icons.download_rounded, size: 16, color: Colors.white),
                      label: const Text('Save / Share PDF', style: TextStyle(color: Colors.white)),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Colors.white38),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      onPressed: () => _sendFromPreview(
                        ctx,
                        pdfBytes: pdfBytes,
                        fileName: fileName,
                        format: format,
                      ),
                      icon: const Icon(Icons.print_rounded, size: 16),
                      label: const Text('Print'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              if (bannerMessage != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  color: const Color(0xFFFFFBEB),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline_rounded, size: 16, color: Color(0xFFB45309)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          bannerMessage,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF92400E)),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: PdfPreview(
                  build: (_) async => pdfBytes,
                  initialPageFormat: format,
                  allowPrinting: false,
                  allowSharing: false,
                  canChangePageFormat: false,
                  canChangeOrientation: false,
                  canDebug: false,
                  useActions: false,
                ),
              ),
            ],
          ),
        ),
      ),
        ),
      ),
    );
  }

  /// Pure-Flutter printer chooser (never calls blocking native macOS pickPrinter sheet)
  static Future<Printer?> _showSafePrinterPicker(
    BuildContext context, {
    required List<Printer> printers,
    required Uint8List pdfBytes,
    required String fileName,
    required PdfPageFormat format,
  }) async {
    return showDialog<Printer?>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Row(
          children: [
            Icon(Icons.print_rounded, color: Color(0xFF2563EB)),
            SizedBox(width: 8),
            Text('Select Printer', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Make sure the printer is powered on and connected before printing.',
                style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 10),
              ...printers.map(
                (p) => ListTile(
                  dense: true,
                  leading: Icon(
                    Icons.print_rounded,
                    color: p.isDefault ? const Color(0xFF059669) : const Color(0xFF475569),
                  ),
                  title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                  subtitle: Text(
                    p.isDefault ? 'Default Printer' : (p.location ?? p.url),
                    style: const TextStyle(fontSize: 11.5),
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.of(ctx).pop(p),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Cancel'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              Navigator.of(ctx).pop(null);
              await saveOrSharePdf(context, pdfBytes: pdfBytes, fileName: fileName);
            },
            icon: const Icon(Icons.download_rounded, size: 16),
            label: const Text('Save PDF Instead'),
          ),
        ],
      ),
    );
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
