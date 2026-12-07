import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'error_reporter.dart';
import 'macos_cups_printer_stub.dart'
    if (dart.library.io) 'macos_cups_printer_io.dart';

/// Safe cross-platform PDF print helper.
/// On macOS, calling NSPrintOperation (Printing.layoutPdf / pickPrinter) when a
/// configured printer is unplugged/offline blocks the AppKit main thread and
/// causes "Not Responding". To prevent macOS from ever freezing, we show an
/// instant in-app PdfPreview dialog (pure raster, zero CUPS query) with
/// 1-click "Save / Open in Preview" and optional "Send to Printer".
class PrintHelper {
  static const String _prefPrinterUrl = 'default_desktop_printer_url';
  static const String _prefPrinterName = 'default_desktop_printer_name';
  static Printer? _cachedPrinter;
  static final ValueNotifier<String?> activePrinterName = ValueNotifier<String?>(null);

  static Future<String?> getSavedPrinterName() async {
    if (_cachedPrinter != null) {
      activePrinterName.value = _cachedPrinter!.name;
      return _cachedPrinter!.name;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString(_prefPrinterName);
      activePrinterName.value = name;
      return name;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearSavedPrinter() async {
    _cachedPrinter = null;
    activePrinterName.value = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefPrinterUrl);
      await prefs.remove(_prefPrinterName);
    } catch (_) {}
  }

  static Future<void> _savePrinter(Printer p) async {
    _cachedPrinter = p;
    activePrinterName.value = p.name;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefPrinterUrl, p.url);
      await prefs.setString(_prefPrinterName, p.name);
    } catch (_) {}
  }

  /// Opens a 1-click Printer Switcher dialog from the Desktop top bar so
  /// multi-location Mac/Windows users can switch Office / Home / Warehouse printers anytime.
  static Future<void> openPrinterSwitcher(BuildContext context) async {
    if (!isDesktop) return;
    final currentName = await getSavedPrinterName();
    List<Printer> printers = [];
    try {
      printers = isMacOS
          ? await listMacCupsPrinters().timeout(const Duration(seconds: 5))
          : await Printing.listPrinters().timeout(const Duration(seconds: 5));
    } catch (_) {}

    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF2FF),
                borderRadius: BorderRadius.circular(9),
              ),
              child: const Icon(Icons.print_rounded, color: Color(0xFF4F46E5), size: 19),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Active Direct Printer',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: printers.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'No printers detected on this computer. Make sure your printer is added in System Settings → Printers & Scanners.',
                    style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Select the printer to use for 1-click Direct Print at this location:',
                      style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 280),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: printers.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (_, i) {
                          final p = printers[i];
                          final isSelected = currentName != null && p.name == currentName;
                          return InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () async {
                              await _savePrinter(p);
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Direct Printer set to "${p.name}"'),
                                    backgroundColor: const Color(0xFF059669),
                                  ),
                                );
                              }
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: isSelected ? const Color(0xFFECFDF5) : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: isSelected ? const Color(0xFF10B981) : const Color(0xFFE2E8F0),
                                  width: isSelected ? 1.5 : 1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    isSelected ? Icons.check_circle_rounded : Icons.print_outlined,
                                    size: 18,
                                    color: isSelected ? const Color(0xFF059669) : const Color(0xFF475569),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          p.name,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: isSelected ? const Color(0xFF047857) : const Color(0xFF0F172A),
                                          ),
                                        ),
                                        if (p.isDefault)
                                          const Text(
                                            'System Default',
                                            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF2563EB)),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (!p.isAvailable)
                                    const Text(
                                      'Paused',
                                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFFD97706)),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
        ),
        actions: [
          if (currentName != null)
            TextButton(
              onPressed: () async {
                await clearSavedPrinter();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Ask Every Time', style: TextStyle(color: Color(0xFF64748B))),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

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

    // Direct Print (Mac / Windows / Linux) or Windows silent print:
    // Uses saved Default Printer (SharedPreferences) + usePrinterSettings: true for Windows DEVMODE
    if (directPrint) {
      List<Printer> printers = [];
      try {
        printers = isMacOS
            ? await listMacCupsPrinters().timeout(const Duration(seconds: 6))
            : await Printing.listPrinters().timeout(const Duration(seconds: 6));
      } catch (e, st) {
        ErrorReporter.report(e, st, source: 'PrintHelper.listPrinters');
        printers = [];
      }

      if (printers.isEmpty) {
        if (context.mounted) {
          await _showInAppPdfPreview(
            context,
            pdfBytes: pdfBytes,
            fileName: fileName,
            format: format,
            bannerMessage: 'No printer found by OS — preview or save PDF below.',
          );
        }
        return;
      }

      // Restore saved default printer from SharedPreferences if not cached in RAM
      if (_cachedPrinter == null) {
        try {
          final prefs = await SharedPreferences.getInstance();
          final savedUrl = prefs.getString(_prefPrinterUrl);
          if (savedUrl != null && savedUrl.isNotEmpty) {
            for (final p in printers) {
              if (p.url == savedUrl) {
                _cachedPrinter = p;
                break;
              }
            }
          }
        } catch (_) {}
      }

      if (_cachedPrinter != null &&
          !printers.any((p) => p.url == _cachedPrinter!.url)) {
        _cachedPrinter = null;
      }

      if (_cachedPrinter == null && context.mounted) {
        final chosen = await _showSafePrinterPicker(
          context,
          printers: printers,
          pdfBytes: pdfBytes,
          fileName: fileName,
          format: format,
        );
        if (chosen != null) {
          await _savePrinter(chosen);
        }
      }
      if (_cachedPrinter == null) return;

      final targetPrinter = _cachedPrinter!;
      // Show visible sending dialog so Windows users always see active progress
      bool progressOpen = false;
      if (context.mounted) {
        progressOpen = true;
        showDialog(
          context: context,
          barrierDismissible: false,
          builder: (_) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            content: Row(
              children: [
                const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    'Sending $fileName to ${targetPrinter.name}...',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        );
      }

      void closeProgress() {
        if (progressOpen && context.mounted) {
          progressOpen = false;
          Navigator.of(context, rootNavigator: false).pop();
        }
      }

      try {
        bool ok = false;
        String? cupsErr;
        if (isMacOS) {
          final res = await printPdfViaMacCups(
            queueName: targetPrinter.url,
            pdfBytes: pdfBytes,
            fileName: fileName,
            format: format,
          );
          ok = res.ok;
          cupsErr = res.ok ? null : res.message;
        } else {
          ok = await Future<bool>.value(
            Printing.directPrintPdf(
              printer: targetPrinter,
              format: format,
              name: fileName,
              usePrinterSettings: true,
              onLayout: (_) async => pdfBytes,
            ),
          ).timeout(const Duration(seconds: 15));
        }

        closeProgress();

        if (ok && context.mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text('Sent $fileName directly to ${targetPrinter.name}'),
                backgroundColor: const Color(0xFF059669),
              ),
            );
          return;
        }
        ErrorReporter.report(
          cupsErr ?? 'directPrintPdf returned false for printer ${targetPrinter.name} (${targetPrinter.url})',
          null,
          source: isMacOS ? 'PrintHelper.macCupsPrint' : 'PrintHelper.directPrintPdf',
          contextInfo: fileName,
        );
        await clearSavedPrinter();
        if (context.mounted) {
          await _showInAppPdfPreview(
            context,
            pdfBytes: pdfBytes,
            fileName: fileName,
            format: format,
            bannerMessage: 'Printer "${targetPrinter.name}" rejected or did not accept the job — preview or save PDF below.',
          );
        }
      } catch (e, st) {
        closeProgress();
        ErrorReporter.report(e, st, source: 'PrintHelper.directPrintPdf', contextInfo: '${targetPrinter.name} | $fileName');
        await clearSavedPrinter();
        if (context.mounted) {
          await _showInAppPdfPreview(
            context,
            pdfBytes: pdfBytes,
            fileName: fileName,
            format: format,
            bannerMessage: 'Could not print to "${targetPrinter.name}" ($e) — preview or save PDF below.',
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
      builder: (ctx) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyP, meta: true): () =>
              printPdf(ctx, pdfBytes: pdfBytes, fileName: fileName, format: format, directPrint: true),
          const SingleActivator(LogicalKeyboardKey.keyP, control: true): () =>
              printPdf(ctx, pdfBytes: pdfBytes, fileName: fileName, format: format, directPrint: true),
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
                      onPressed: () async {
                        List<Printer> printers = [];
                        try {
                          printers = isMacOS
                              ? await listMacCupsPrinters().timeout(const Duration(seconds: 5))
                              : await Printing.listPrinters().timeout(const Duration(seconds: 3));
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
                          bool ok = false;
                          String? failReason;
                          if (isMacOS) {
                            final res = await printPdfViaMacCups(
                              queueName: chosen.url,
                              pdfBytes: pdfBytes,
                              fileName: fileName,
                              format: format,
                            );
                            ok = res.ok;
                            failReason = res.ok ? null : res.message;
                          } else {
                            ok = await Future<bool>.value(
                              Printing.directPrintPdf(
                                printer: chosen,
                                format: format,
                                name: fileName,
                                usePrinterSettings: true,
                                onLayout: (_) async => pdfBytes,
                              ),
                            ).timeout(const Duration(seconds: 15));
                          }
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(
                                content: Text(
                                  ok
                                      ? 'Sent $fileName to ${chosen.name}'
                                      : (failReason ?? 'Printer "${chosen.name}" is offline or rejected the job.'),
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
