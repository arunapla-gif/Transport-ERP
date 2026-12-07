import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

/// Web stub — macOS CUPS CLI is only available on dart:io platforms.
Future<List<Printer>> listMacCupsPrinters() async => const [];

Future<({bool ok, String message})> printPdfViaMacCups({
  required String queueName,
  required Uint8List pdfBytes,
  required String fileName,
  required PdfPageFormat format,
}) async {
  return (ok: false, message: 'CUPS printing is only supported on macOS.');
}

