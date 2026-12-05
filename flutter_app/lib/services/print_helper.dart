import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

/// Safe cross-platform PDF print helper.
/// On macOS, calling NSPrintOperation (Printing.layoutPdf / pickPrinter) when a
/// configured printer is unplugged/offline blocks the AppKit main thread and
/// causes "Not Responding". To prevent macOS from ever freezing, we show an
/// instant in-app PdfPreview dialog (pure raster, zero CUPS query) with
/// 1-click "Save / Open in Preview" and optional "Send to Printer".
class PrintHelper {
  static Printer? _cachedPrinter;

  static bool get isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  static bool get isMacOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  /// Prints or previews [pdfBytes] safely without ever freezing macOS/Windows.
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

    // macOS: Always open our instant, non-blocking in-app PDF Preview dialog first
    // (never calls blocking NSPrintOperation on the main thread when a printer is offline!)
    if (isMacOS && !directPrint) {
      if (context.mounted) {
        await _showInAppPdfPreview(
          context,
          pdfBytes: pdfBytes,
          fileName: fileName,
          format: format,
        );
      }
      return;
    }

    // Direct Print (Mac / Windows / Linux) or Windows standard print:
    // Use a Flutter printer-picker dialog (never native AppKit pickPrinter)
    if (directPrint) {
      List<Printer> printers = [];
      try {
        printers = await Printing.listPrinters().timeout(const Duration(seconds: 3));
      } catch (_) {
        printers = [];
      }

      if (printers.isEmpty) {
        if (context.mounted) {
          await _showInAppPdfPreview(
            context,
            pdfBytes: pdfBytes,
            fileName: fileName,
            format: format,
            bannerMessage: 'No printer connected — preview or save PDF below.',
          );
        }
        return;
      }

      if (_cachedPrinter != null &&
          !printers.any((p) => p.url == _cachedPrinter!.url)) {
        _cachedPrinter = null;
      }

      if (_cachedPrinter == null && context.mounted) {
        _cachedPrinter = await _showSafePrinterPicker(
          context,
          printers: printers,
          pdfBytes: pdfBytes,
          fileName: fileName,
          format: format,
        );
      }
      if (_cachedPrinter == null) return;

      try {
        final ok = await Future<bool>.value(
          Printing.directPrintPdf(
            printer: _cachedPrinter!,
            format: format,
            name: fileName,
            onLayout: (_) async => pdfBytes,
          ),
        ).timeout(const Duration(seconds: 12));

        if (ok && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Sent $fileName directly to ${_cachedPrinter!.name}'),
              backgroundColor: const Color(0xFF059669),
            ),
          );
          return;
        }
        _cachedPrinter = null;
        if (context.mounted) {
          await _showInAppPdfPreview(
            context,
            pdfBytes: pdfBytes,
            fileName: fileName,
            format: format,
            bannerMessage: 'Printer did not respond — preview or save PDF below.',
          );
        }
      } catch (e) {
        _cachedPrinter = null;
        if (context.mounted) {
          await _showInAppPdfPreview(
            context,
            pdfBytes: pdfBytes,
            fileName: fileName,
            format: format,
            bannerMessage: 'Could not reach printer — preview or save PDF below.',
          );
        }
      }
      return;
    }

    // Windows / Linux standard print dialog
    try {
      await Printing.layoutPdf(
        format: format,
        name: fileName,
        onLayout: (_) async => pdfBytes,
      ).timeout(const Duration(seconds: 25));
    } catch (e) {
      if (context.mounted) {
        await _showInAppPdfPreview(
          context,
          pdfBytes: pdfBytes,
          fileName: fileName,
          format: format,
          bannerMessage: 'Print dialog unavailable — preview or save PDF below.',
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
      builder: (ctx) => Dialog(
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
                      onPressed: () async {
                        List<Printer> printers = [];
                        try {
                          printers = await Printing.listPrinters().timeout(const Duration(seconds: 3));
                        } catch (_) {}
                        if (!ctx.mounted) return;
                        if (printers.isEmpty) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(
                              content: Text('No printer connected on this Mac. Use "Save / Share PDF" instead.'),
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
                          final ok = await Future<bool>.value(
                            Printing.directPrintPdf(
                              printer: chosen,
                              format: format,
                              name: fileName,
                              onLayout: (_) async => pdfBytes,
                            ),
                          ).timeout(const Duration(seconds: 12));
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(
                                content: Text(
                                  ok
                                      ? 'Sent $fileName to ${chosen.name}'
                                      : 'Printer "${chosen.name}" is offline or rejected the job.',
                                ),
                                backgroundColor: ok ? const Color(0xFF059669) : const Color(0xFFD97706),
                              ),
                            );
                          }
                        } catch (_) {
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                content: Text('Printer timed out (offline/unplugged). Use "Save / Share PDF".'),
                                backgroundColor: Color(0xFFDC2626),
                              ),
                            );
                          }
                        }
                      },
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
