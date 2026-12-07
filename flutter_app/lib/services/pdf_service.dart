import 'dart:math' as math;
import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class PdfService {
  static String _numberToWords(num number) {
    if (number == 0) return 'ZERO ONLY';
    final int n = number.round();
    const List<String> a = [
      '',
      'ONE ',
      'TWO ',
      'THREE ',
      'FOUR ',
      'FIVE ',
      'SIX ',
      'SEVEN ',
      'EIGHT ',
      'NINE ',
      'TEN ',
      'ELEVEN ',
      'TWELVE ',
      'THIRTEEN ',
      'FOURTEEN ',
      'FIFTEEN ',
      'SIXTEEN ',
      'SEVENTEEN ',
      'EIGHTEEN ',
      'NINETEEN '
    ];
    const List<String> b = [
      '',
      '',
      'TWENTY',
      'THIRTY',
      'FORTY',
      'FIFTY',
      'SIXTY',
      'SEVENTY',
      'EIGHTY',
      'NINETY'
    ];

    final String numStr = n.toString().padLeft(9, '0');
    if (numStr.length > 9) return 'AMOUNT TOO LARGE';

    final int crores = int.parse(numStr.substring(0, 2));
    final int lakhs = int.parse(numStr.substring(2, 4));
    final int thousands = int.parse(numStr.substring(4, 6));
    final int hundreds = int.parse(numStr.substring(6, 7));
    final int tensUnits = int.parse(numStr.substring(7, 9));

    String str = '';

    if (crores != 0) {
      if (crores < 20) {
        str += a[crores];
      } else {
        str += '${b[(crores / 10).floor()]} ${a[crores % 10]}';
      }
      str += 'CRORE ';
    }
    if (lakhs != 0) {
      if (lakhs < 20) {
        str += a[lakhs];
      } else {
        str += '${b[(lakhs / 10).floor()]} ${a[lakhs % 10]}';
      }
      str += 'LAKH ';
    }
    if (thousands != 0) {
      if (thousands < 20) {
        str += a[thousands];
      } else {
        str += '${b[(thousands / 10).floor()]} ${a[thousands % 10]}';
      }
      str += 'THOUSAND ';
    }
    if (hundreds != 0) {
      str += '${a[hundreds]}HUNDRED ';
    }
    if (tensUnits != 0) {
      if (str.isNotEmpty) str += 'AND ';
      if (tensUnits < 20) {
        str += a[tensUnits];
      } else {
        str += '${b[(tensUnits / 10).floor()]} ${a[tensUnits % 10]}';
      }
    }
    return '${str.trim()} ONLY';
  }

  static String _formatDdMmYyyy(dynamic rawDate) {
    if (rawDate == null) return '-';
    final s = rawDate.toString().trim();
    if (s.isEmpty) return '-';
    final dt = DateTime.tryParse(s);
    if (dt != null) {
      return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
    }
    return s.split(' ').first;
  }

  static String _formatIndianNumber(num value, {int decimals = 2}) {
    final bool neg = value < 0;
    final fixed = value.abs().toStringAsFixed(decimals);
    final parts = fixed.split('.');
    final intPart = parts[0];
    final decPart = parts.length > 1 ? '.${parts[1]}' : '';

    if (intPart.length <= 3) {
      return '${neg ? '-' : ''}$intPart$decPart';
    }
    final lastThree = intPart.substring(intPart.length - 3);
    final rest = intPart.substring(0, intPart.length - 3);
    final buf = StringBuffer();
    for (int i = 0; i < rest.length; i++) {
      if (i > 0 && (rest.length - i) % 2 == 0) buf.write(',');
      buf.write(rest[i]);
    }
    return '${neg ? '-' : ''}${buf.toString()},$lastThree$decPart';
  }

  /// Generates Multi-Copy GC PDF in A5 Landscape (210mm x 148mm), 100% monochrome black
  /// with hairline borders, zero background fills, and print-shop grid alignment.
  /// - LORRY COPY: Full numeric Freight, Statistical, Unloading, Advance, Balance & Rupees in words.
  /// - CONSIGNOR COPY & CONSIGNEE COPY: Freight figures masked as 'FIXED'.
  static Future<Uint8List> generateGcPdf(
    List<Map<String, dynamic>> gcs,
    List<String> copies, {
    String paperMode = 'a5', // 'a5' (pre-cut A5 landscape) or 'a4_half' (A4 portrait top-half + dotted cut line)
  }) async {
    final pdf = pw.Document();

    final timesBold = pw.Font.timesBold();
    final timesItalic = pw.Font.timesItalic();

    const black = PdfColors.black;
    const muted = PdfColors.grey700;
    const double outerLine = 0.85;
    const double thinLine = 0.45;
    const double hairLine = 0.3;

    const labelStyle = pw.TextStyle(fontSize: 7.2, color: muted);
    final labelBoldStyle = pw.TextStyle(
      fontSize: 7.6,
      fontWeight: pw.FontWeight.bold,
      color: black,
    );
    final valStyle = pw.TextStyle(
      fontSize: 8.8,
      fontWeight: pw.FontWeight.bold,
      color: black,
    );
    const bodyStyle = pw.TextStyle(fontSize: 8.6, color: black);
    const smallStyle = pw.TextStyle(fontSize: 7.8, color: black);
    const tinyStyle = pw.TextStyle(fontSize: 7.0, color: muted);

    final List<pw.Widget Function()> a4HalfQueue = [];

    for (final gc in gcs) {
      final gcNo = (gc['gcNumber'] ?? '').toString().trim();
      final isAp = gcNo.toUpperCase().startsWith('AP');
      final isBng = gcNo.toUpperCase().startsWith('AP_BNG') ||
          gcNo.toUpperCase().startsWith('APB') ||
          (gc['branch']?.toString().toUpperCase().contains('BNG') ?? false);

      final companyName =
          isAp ? 'A.P. ROADLINES' : 'THE BELL LORRY AGENCIES';
      const companyAddress =
          '359, THIRUTHANGAL ROAD, (OPP. TNEB), SIVAKASI - 626 123';
      final companyGstin =
          isAp ? '33AADHP9192F1Z0' : '33AGKPK2374D1ZN';
      final companyPhone = isAp ? '' : '  |  Ph: 04562-221253';
      final invocationText =
          isAp ? 'GOODS CONSIGNMENT NOTE' : 'Thiruchendur Murugan Thunai';
      final originCity = (gc['origin']?.toString().trim().isNotEmpty == true)
          ? gc['origin'].toString().trim().toUpperCase()
          : (isBng ? 'BENGALURU' : 'SIVAKASI');

      final double totalFreight =
          double.tryParse(gc['freightTotal']?.toString() ?? '0') ?? 0;
      final double statChg =
          double.tryParse(gc['statisticalCharges']?.toString() ?? '0') ?? 0;
      final double unloadChg =
          double.tryParse(gc['unloadingCharges']?.toString() ?? '0') ?? 0;
      final double advance = double.tryParse(
            (gc['advancePaid'] ?? gc['advance'] ?? '0').toString(),
          ) ??
          0;
      final double balance =
          double.tryParse(gc['balanceFreight']?.toString() ?? '') ??
              (totalFreight + statChg + unloadChg - advance);
      final String freightType =
          (gc['freightType'] ?? 'To Pay').toString().toUpperCase();

      final cnor = gc['consignor'] as Map<String, dynamic>? ?? {};
      final cnee = gc['consignee'] as Map<String, dynamic>? ?? {};
      final vehicleMap = gc['vehicle'] as Map<String, dynamic>? ??
          (gc['gdm'] is Map ? (gc['gdm']['vehicle'] as Map<String, dynamic>? ?? {}) : {});
      final vehicleNo = (vehicleMap['vehicleNumber'] ?? gc['vehicleNo'] ?? gc['vehicleNumber'] ?? '')
          .toString()
          .trim()
          .toUpperCase();
      final pvtMark = (gc['privateMark'] ?? '').toString().trim().toUpperCase();
      final invNoRaw = (gc['invoiceNumber'] ?? '-').toString().trim();
      final invDateStr = _formatDdMmYyyy(gc['invoiceDate']);
      final invNo = (invNoRaw.isNotEmpty && invNoRaw != '-' && invDateStr != '-')
          ? '$invNoRaw\n$invDateStr'
          : invNoRaw;
      final invValRaw = double.tryParse(gc['invoiceValue']?.toString() ?? '');
      final invValStr = invValRaw != null && invValRaw > 0
          ? 'Rs. ${_formatIndianNumber(invValRaw, decimals: 0)}'
          : '-';
      final destCity = (cnee['city'] ?? gc['destination'] ?? '-')
          .toString()
          .trim()
          .toUpperCase();
      final chargedUpto = (gc['chargedUpto']?.toString().trim().isNotEmpty == true)
          ? gc['chargedUpto'].toString().trim().toUpperCase()
          : destCity;
      final deliveryAt = (gc['deliveryAt']?.toString().trim().isNotEmpty == true)
          ? gc['deliveryAt'].toString().trim().toUpperCase()
          : destCity;
      final goodsList = (gc['goods'] as List? ?? []);

      final cnorName =
          '${cnor['name'] ?? gc['consignorName'] ?? '-'}'.trim().toUpperCase();
      final cnorAddr = (cnor['address'] ?? '').toString().trim().toUpperCase();
      final cnorCity = (cnor['city'] ?? originCity).toString().trim().toUpperCase();
      final cnorGstin = (cnor['gstin'] ?? 'URP').toString().trim().toUpperCase();
      final cnorPhone = (gc['senderContactPhone'] ??
              gc['senderPhone'] ??
              cnor['phone'] ??
              '')
          .toString()
          .trim();

      final cneeName =
          '${cnee['name'] ?? gc['consigneeName'] ?? '-'}'.trim().toUpperCase();
      final cneeAddr = (cnee['address'] ?? '').toString().trim().toUpperCase();
      final cneeGstin = (cnee['gstin'] ?? 'URP').toString().trim().toUpperCase();
      final cneePhone = (gc['receiverContactPhone'] ??
              gc['receiverPhone'] ??
              cnee['phone'] ??
              '')
          .toString()
          .trim();

      // Build total packages count
      int totalPkgs = 0;
      for (final g in goodsList) {
        totalPkgs += int.tryParse(
              (g['articleCount'] ?? g['articles'] ?? '0').toString(),
            ) ??
            0;
      }

      for (final rawCopyType in copies) {
        final normalizedCopy = rawCopyType.trim().toUpperCase();
        final isLorryCopy =
            normalizedCopy == 'LORRY COPY' || normalizedCopy == 'DRIVER';
        final isConsigneeCopy =
            normalizedCopy == 'CONSIGNEE' || normalizedCopy == 'CONSIGNEE COPY';
        final displayCopyLabel = isLorryCopy
            ? 'LORRY COPY'
            : (normalizedCopy.endsWith('COPY')
                ? normalizedCopy
                : '$normalizedCopy COPY');

        // Build clean goods table rows (always at least 4 rows for balanced print-form geometry)
        final List<pw.TableRow> goodsTableRows = [
          pw.TableRow(
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: black, width: thinLine),
              ),
            ),
            children: [
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 3, horizontal: 4),
                child: pw.Text('PKGS', style: labelBoldStyle, textAlign: pw.TextAlign.center),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 3, horizontal: 6),
                child: pw.Text('DESCRIPTION (SAID TO CONTAIN)', style: labelBoldStyle),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 3, horizontal: 5),
                child: pw.Text('WEIGHT', style: labelBoldStyle, textAlign: pw.TextAlign.right),
              ),
            ],
          ),
        ];

        final int rowCount = goodsList.length > 5 ? goodsList.length : 5;
        for (int i = 0; i < rowCount; i++) {
          if (i < goodsList.length) {
            final g = goodsList[i];
            final qty = g['articleCount']?.toString() ??
                g['articles']?.toString() ??
                '0';
            final unitDesc = [
              (g['units'] ?? '').toString().trim(),
              (g['description'] ?? '').toString().trim(),
            ].where((s) => s.isNotEmpty).join(' - ').toUpperCase();
            final wt = (g['weight'] ?? (i == 0 ? gc['actualWeight'] : null) ?? '-')
                .toString();
            goodsTableRows.add(
              pw.TableRow(
                children: [
                  pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(vertical: 3.8, horizontal: 4),
                    child: pw.Text(
                      qty,
                      style: pw.TextStyle(
                        fontSize: 9.8,
                        fontWeight: pw.FontWeight.bold,
                        color: black,
                      ),
                      textAlign: pw.TextAlign.center,
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(vertical: 3.8, horizontal: 6),
                    child: pw.Text(
                      unitDesc.isNotEmpty ? unitDesc : '-',
                      style: bodyStyle,
                      maxLines: 2,
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(vertical: 3.8, horizontal: 5),
                    child: pw.Text(
                      wt,
                      style: bodyStyle,
                      textAlign: pw.TextAlign.right,
                    ),
                  ),
                ],
              ),
            );
          } else {
            goodsTableRows.add(
              pw.TableRow(
                children: [
                  pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(vertical: 5.2, horizontal: 4),
                    child: pw.Text(' ', style: bodyStyle),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(vertical: 5.2, horizontal: 6),
                    child: pw.Text(' ', style: bodyStyle),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(vertical: 5.2, horizontal: 5),
                    child: pw.Text(' ', style: bodyStyle),
                  ),
                ],
              ),
            );
          }
        }

        // Totals strip inside goods table
        goodsTableRows.add(
          pw.TableRow(
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(color: black, width: thinLine),
              ),
            ),
            children: [
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 3, horizontal: 4),
                child: pw.Text(
                  totalPkgs > 0 ? '$totalPkgs' : '-',
                  style: pw.TextStyle(
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                    color: black,
                  ),
                  textAlign: pw.TextAlign.center,
                ),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 3, horizontal: 6),
                child: pw.Text('TOTAL PACKAGES', style: labelStyle),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 3, horizontal: 5),
                child: pw.Text(
                  (gc['actualWeight'] ?? '-').toString(),
                  style: labelBoldStyle,
                  textAlign: pw.TextAlign.right,
                ),
              ),
            ],
          ),
        );

        final isA4Half = paperMode == 'a4_half';

        pw.Widget buildGcCard() => pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                  // 1. TOP BAR (Outside main border — classic Sivakasi jurisdiction + invocation + copy badge)
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      pw.Text(
                        'Subject to Sivakasi Jurisdiction',
                        style: tinyStyle,
                      ),
                      pw.Text(
                        invocationText,
                        style: pw.TextStyle(
                          font: isAp ? null : timesItalic,
                          fontSize: isAp ? 7.5 : 8.5,
                          fontWeight: pw.FontWeight.bold,
                          letterSpacing: isAp ? 1.0 : 0.3,
                          color: black,
                        ),
                      ),
                      pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: pw.BoxDecoration(
                          border: pw.Border.all(color: black, width: 0.75),
                        ),
                        child: pw.Text(
                          displayCopyLabel,
                          style: pw.TextStyle(
                            fontSize: 7.5,
                            fontWeight: pw.FontWeight.bold,
                            letterSpacing: 0.4,
                            color: black,
                          ),
                        ),
                      ),
                    ],
                  ),
                  pw.SizedBox(height: 3.5),

                  // 2. OUTER FRAME
                  pw.Container(
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(color: black, width: outerLine),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                      children: [
                        // 2A. COMPANY HEADER + G.C. NOTE NO. BOX (Master 65% | 35% vertical spine)
                        pw.Table(
                          border: const pw.TableBorder(
                            bottom: pw.BorderSide(color: black, width: thinLine),
                            verticalInside: pw.BorderSide(color: black, width: thinLine),
                          ),
                          columnWidths: const {
                            0: pw.FlexColumnWidth(65),
                            1: pw.FlexColumnWidth(35),
                          },
                          children: [
                            pw.TableRow(
                              verticalAlignment: pw.TableCellVerticalAlignment.full,
                              children: [
                                // Company Branding
                                pw.Padding(
                                  padding: const pw.EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 5,
                                  ),
                                  child: pw.Row(
                                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                                    children: [
                                      pw.Container(
                                        width: 28,
                                        height: 28,
                                        alignment: pw.Alignment.center,
                                        decoration: pw.BoxDecoration(
                                          border: pw.Border.all(color: black, width: 0.8),
                                        ),
                                        child: pw.Text(
                                          isAp ? 'AP' : 'BL',
                                          style: pw.TextStyle(
                                            font: timesBold,
                                            fontSize: 12.5,
                                            color: black,
                                          ),
                                        ),
                                      ),
                                      pw.SizedBox(width: 8),
                                      pw.Expanded(
                                        child: pw.Column(
                                          crossAxisAlignment: pw.CrossAxisAlignment.center,
                                          children: [
                                            pw.Text(
                                              companyName,
                                              style: pw.TextStyle(
                                                font: timesBold,
                                                fontSize: 17.5,
                                                letterSpacing: 0.5,
                                                color: black,
                                              ),
                                            ),
                                            pw.SizedBox(height: 1),
                                            pw.Text(
                                              companyAddress,
                                              style: const pw.TextStyle(
                                                fontSize: 7.4,
                                                color: black,
                                              ),
                                              textAlign: pw.TextAlign.center,
                                            ),
                                            pw.SizedBox(height: 1),
                                            pw.Text(
                                              'GSTIN: $companyGstin$companyPhone',
                                              style: labelBoldStyle,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                // GC Number / Date / Terms Box (aligned to 65/35 spine)
                                pw.Padding(
                                  padding: const pw.EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4.5,
                                  ),
                                  child: pw.Column(
                                    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                                    mainAxisAlignment: pw.MainAxisAlignment.center,
                                    children: [
                                      _kvRow(
                                        'G.C. Note No.',
                                        gcNo.isNotEmpty ? gcNo : '-',
                                        labelStyle,
                                        pw.TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: pw.FontWeight.bold,
                                          color: black,
                                        ),
                                      ),
                                      pw.Container(
                                        margin: const pw.EdgeInsets.symmetric(vertical: 2.5),
                                        height: hairLine,
                                        color: PdfColors.grey400,
                                      ),
                                      _kvRow(
                                        'Date',
                                        _formatDdMmYyyy(gc['date']),
                                        labelStyle,
                                        valStyle,
                                      ),
                                      pw.SizedBox(height: 2),
                                      _kvRow(
                                        'Terms',
                                        freightType,
                                        labelStyle,
                                        valStyle,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),

                        // 2B. CLASSIC LORRY / VEHICLE STRIP
                        pw.Container(
                          decoration: const pw.BoxDecoration(
                            border: pw.Border(
                              bottom: pw.BorderSide(color: black, width: thinLine),
                            ),
                          ),
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3.5,
                          ),
                          child: pw.Row(
                            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: pw.CrossAxisAlignment.center,
                            children: [
                              pw.Row(
                                crossAxisAlignment: pw.CrossAxisAlignment.end,
                                children: [
                                  pw.Text('Lorry / Vehicle No. :  ', style: labelStyle),
                                  if (vehicleNo.isNotEmpty)
                                    pw.Text(vehicleNo, style: valStyle)
                                  else
                                    pw.Container(
                                      width: 115,
                                      height: 8,
                                      decoration: const pw.BoxDecoration(
                                        border: pw.Border(
                                          bottom: pw.BorderSide(
                                            color: PdfColors.grey600,
                                            width: thinLine,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              pw.Text(
                                'FROM: $originCity   |   TO: $destCity',
                                style: labelBoldStyle,
                              ),
                            ],
                          ),
                        ),

                        // 2C. 3-COLUMN CONSIGNOR | FREIGHT (CHARGED UPTO) | CONSIGNEE (Symmetric 42 | 16 | 42)
                        pw.Table(
                          border: const pw.TableBorder(
                            bottom: pw.BorderSide(color: black, width: thinLine),
                            verticalInside: pw.BorderSide(color: black, width: thinLine),
                          ),
                          columnWidths: const {
                            0: pw.FlexColumnWidth(42),
                            1: pw.FlexColumnWidth(16),
                            2: pw.FlexColumnWidth(42),
                          },
                          children: [
                            pw.TableRow(
                              verticalAlignment: pw.TableCellVerticalAlignment.full,
                              children: [
                                // Consignor
                                pw.Padding(
                                  padding: const pw.EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4.5,
                                  ),
                                  child: pw.Column(
                                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                                    children: [
                                      pw.Row(
                                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                                        children: [
                                          pw.Text('Consignor M/s.', style: labelStyle),
                                          if (!isConsigneeCopy && cnorPhone.isNotEmpty)
                                            pw.Text('Ph: $cnorPhone', style: labelBoldStyle),
                                        ],
                                      ),
                                      pw.SizedBox(height: 1.5),
                                      pw.Text(
                                        cnorName,
                                        style: pw.TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: pw.FontWeight.bold,
                                          color: black,
                                        ),
                                        maxLines: 2,
                                      ),
                                      if (cnorAddr.isNotEmpty) ...[
                                        pw.SizedBox(height: 1),
                                        pw.Text(
                                          cnorAddr,
                                          style: tinyStyle,
                                          maxLines: 2,
                                        ),
                                      ],
                                      pw.SizedBox(height: 1.5),
                                      pw.Text(
                                        '$cnorCity  |  GSTIN: $cnorGstin',
                                        style: smallStyle,
                                        maxLines: 1,
                                      ),
                                      if (isConsigneeCopy && cnorPhone.isNotEmpty) ...[
                                        pw.SizedBox(height: 1),
                                        pw.Text(
                                          'Ph: $cnorPhone',
                                          style: labelBoldStyle,
                                          maxLines: 1,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                // Classic Center Freight Charged Upto Box
                                pw.Padding(
                                  padding: const pw.EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 4.5,
                                  ),
                                  child: pw.Column(
                                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                                    mainAxisAlignment: pw.MainAxisAlignment.center,
                                    children: [
                                      pw.Text(
                                        'FREIGHT',
                                        style: pw.TextStyle(
                                          fontSize: 8.2,
                                          fontWeight: pw.FontWeight.bold,
                                          letterSpacing: 0.4,
                                          color: black,
                                        ),
                                      ),
                                      pw.SizedBox(height: 2),
                                      pw.Text('Charged Upto', style: tinyStyle),
                                      pw.SizedBox(height: 2),
                                      pw.Text(
                                        chargedUpto,
                                        style: pw.TextStyle(
                                          fontSize: 9.0,
                                          fontWeight: pw.FontWeight.bold,
                                          color: black,
                                        ),
                                        textAlign: pw.TextAlign.center,
                                        maxLines: 2,
                                      ),
                                    ],
                                  ),
                                ),
                                // Consignee
                                pw.Padding(
                                  padding: const pw.EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4.5,
                                  ),
                                  child: pw.Column(
                                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                                    children: [
                                      pw.Row(
                                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                                        children: [
                                          pw.Text('Consignee M/s.', style: labelStyle),
                                          if (!isConsigneeCopy && cneePhone.isNotEmpty)
                                            pw.Text('Ph: $cneePhone', style: labelBoldStyle),
                                        ],
                                      ),
                                      pw.SizedBox(height: 1.5),
                                      pw.Text(
                                        cneeName,
                                        style: pw.TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: pw.FontWeight.bold,
                                          color: black,
                                        ),
                                        maxLines: 2,
                                      ),
                                      if (cneeAddr.isNotEmpty) ...[
                                        pw.SizedBox(height: 1),
                                        pw.Text(
                                          cneeAddr,
                                          style: tinyStyle,
                                          maxLines: 2,
                                        ),
                                      ],
                                      pw.SizedBox(height: 1.5),
                                      pw.Text(
                                        '$destCity  |  GSTIN: $cneeGstin',
                                        style: smallStyle,
                                        maxLines: 1,
                                      ),
                                      if (isConsigneeCopy && cneePhone.isNotEmpty) ...[
                                        pw.SizedBox(height: 1),
                                        pw.Text(
                                          'Ph: $cneePhone',
                                          style: labelBoldStyle,
                                          maxLines: 1,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),

                        // 2D. MAIN BODY (Master 65% | 35% spine, 2 stacked rows so horizontal lines meet cleanly!)
                        pw.Table(
                          border: const pw.TableBorder(
                            bottom: pw.BorderSide(color: black, width: thinLine),
                            verticalInside: pw.BorderSide(color: black, width: thinLine),
                            horizontalInside: pw.BorderSide(color: black, width: thinLine),
                          ),
                          columnWidths: const {
                            0: pw.FlexColumnWidth(65),
                            1: pw.FlexColumnWidth(35),
                          },
                          children: [
                            // ROW 2D-A: Ruled Goods Table (65%) | Freight Charges with Amount Divider (35%)
                            pw.TableRow(
                              verticalAlignment: pw.TableCellVerticalAlignment.full,
                              children: [
                                pw.Table(
                                  border: const pw.TableBorder(
                                    verticalInside: pw.BorderSide(
                                      color: PdfColors.grey500,
                                      width: hairLine,
                                    ),
                                    horizontalInside: pw.BorderSide(
                                      color: PdfColors.grey300,
                                      width: hairLine,
                                    ),
                                  ),
                                  columnWidths: const {
                                    0: pw.FixedColumnWidth(42),
                                    1: pw.FlexColumnWidth(1),
                                    2: pw.FixedColumnWidth(48),
                                  },
                                  children: goodsTableRows,
                                ),
                                pw.Table(
                                  border: const pw.TableBorder(
                                    verticalInside: pw.BorderSide(
                                      color: PdfColors.grey500,
                                      width: hairLine,
                                    ),
                                    horizontalInside: pw.BorderSide(
                                      color: PdfColors.grey300,
                                      width: hairLine,
                                    ),
                                  ),
                                  columnWidths: const {
                                    0: pw.FlexColumnWidth(56),
                                    1: pw.FlexColumnWidth(44),
                                  },
                                  children: [
                                    pw.TableRow(
                                      decoration: const pw.BoxDecoration(
                                        border: pw.Border(
                                          bottom: pw.BorderSide(
                                            color: black,
                                            width: thinLine,
                                          ),
                                        ),
                                      ),
                                      children: [
                                        pw.Padding(
                                          padding: const pw.EdgeInsets.symmetric(
                                            vertical: 3,
                                            horizontal: 6,
                                          ),
                                          child: pw.Text(
                                            'FREIGHT DETAILS',
                                            style: labelBoldStyle,
                                          ),
                                        ),
                                        pw.Padding(
                                          padding: const pw.EdgeInsets.symmetric(
                                            vertical: 3,
                                            horizontal: 6,
                                          ),
                                          child: pw.Text(
                                            'AMOUNT (Rs.)',
                                            style: labelBoldStyle,
                                            textAlign: pw.TextAlign.right,
                                          ),
                                        ),
                                      ],
                                    ),
                                    _freightRow(
                                      'Freight',
                                      isLorryCopy
                                          ? _formatIndianNumber(totalFreight)
                                          : 'FIXED',
                                      prominent: true,
                                    ),
                                    _freightRow(
                                      'Statistical Chg.',
                                      isLorryCopy
                                          ? (statChg > 0
                                              ? _formatIndianNumber(statChg)
                                              : '-')
                                          : 'FIXED',
                                    ),
                                    _freightRow(
                                      'Unloading Chg.',
                                      isLorryCopy
                                          ? (unloadChg > 0
                                              ? _formatIndianNumber(unloadChg)
                                              : '-')
                                          : 'FIXED',
                                    ),
                                    _freightRow(
                                      'Less: Advance',
                                      isLorryCopy
                                          ? (advance > 0
                                              ? _formatIndianNumber(advance)
                                              : '-')
                                          : '-',
                                    ),
                                    for (int s = 0; s < (rowCount - 5); s++)
                                      pw.TableRow(
                                        children: [
                                          pw.Padding(
                                            padding: const pw.EdgeInsets.symmetric(
                                              vertical: 3.8,
                                              horizontal: 6,
                                            ),
                                            child: pw.Text(' ', style: bodyStyle),
                                          ),
                                          pw.Padding(
                                            padding: const pw.EdgeInsets.symmetric(
                                              vertical: 3.8,
                                              horizontal: 6,
                                            ),
                                            child: pw.Text(' ', style: bodyStyle),
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              ],
                            ),

                            // ROW 2D-B: Classic 4-Box Strip (65%) | BALANCE Box aligned to exact same horizontal & vertical lines (35%)
                            pw.TableRow(
                              verticalAlignment: pw.TableCellVerticalAlignment.full,
                              children: [
                                pw.Table(
                                  border: const pw.TableBorder(
                                    verticalInside: pw.BorderSide(color: black, width: thinLine),
                                  ),
                                  columnWidths: const {
                                    0: pw.FlexColumnWidth(29),
                                    1: pw.FlexColumnWidth(23),
                                    2: pw.FlexColumnWidth(20),
                                    3: pw.FlexColumnWidth(28),
                                  },
                                  children: [
                                    pw.TableRow(
                                      verticalAlignment: pw.TableCellVerticalAlignment.full,
                                      children: [
                                        pw.Padding(
                                          padding: const pw.EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 4,
                                          ),
                                          child: pw.Column(
                                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                                            mainAxisAlignment: pw.MainAxisAlignment.center,
                                            children: [
                                              pw.Text('Bill No. & Date', style: labelStyle),
                                              pw.SizedBox(height: 1.5),
                                              pw.Text(invNo, style: valStyle, maxLines: 2),
                                            ],
                                          ),
                                        ),
                                        pw.Padding(
                                          padding: const pw.EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 4,
                                          ),
                                          child: pw.Column(
                                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                                            mainAxisAlignment: pw.MainAxisAlignment.center,
                                            children: [
                                              pw.Text('Private Mark', style: labelStyle),
                                              pw.SizedBox(height: 1.5),
                                              pw.Text(
                                                pvtMark.isNotEmpty ? pvtMark : 'AS PER BILL',
                                                style: valStyle,
                                                maxLines: 2,
                                              ),
                                            ],
                                          ),
                                        ),
                                        pw.Padding(
                                          padding: const pw.EdgeInsets.symmetric(
                                            horizontal: 4,
                                            vertical: 4,
                                          ),
                                          child: pw.Center(
                                            child: pw.Text(
                                              'AT\nOWNER\'S\nRISK',
                                              style: pw.TextStyle(
                                                fontSize: 7.5,
                                                fontWeight: pw.FontWeight.bold,
                                                color: black,
                                              ),
                                              textAlign: pw.TextAlign.center,
                                            ),
                                          ),
                                        ),
                                        pw.Padding(
                                          padding: const pw.EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 4,
                                          ),
                                          child: pw.Column(
                                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                                            mainAxisAlignment: pw.MainAxisAlignment.center,
                                            children: [
                                              pw.Text('Goods Value', style: labelStyle),
                                              pw.SizedBox(height: 1),
                                              pw.Text(invValStr, style: valStyle, maxLines: 1),
                                              pw.SizedBox(height: 1),
                                              pw.Text(
                                                '(Unloading by Party)',
                                                style: const pw.TextStyle(
                                                  fontSize: 6.2,
                                                  color: muted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                // Right: BALANCE Box sharing the exact 56% | 44% amount column divider!
                                pw.Table(
                                  border: const pw.TableBorder(
                                    verticalInside: pw.BorderSide(
                                      color: PdfColors.grey500,
                                      width: hairLine,
                                    ),
                                  ),
                                  columnWidths: const {
                                    0: pw.FlexColumnWidth(56),
                                    1: pw.FlexColumnWidth(44),
                                  },
                                  children: [
                                    pw.TableRow(
                                      verticalAlignment: pw.TableCellVerticalAlignment.middle,
                                      children: [
                                        pw.Padding(
                                          padding: const pw.EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 8,
                                          ),
                                          child: pw.Text(
                                            'BALANCE\n($freightType)',
                                            style: pw.TextStyle(
                                              fontSize: 8.6,
                                              fontWeight: pw.FontWeight.bold,
                                              color: black,
                                            ),
                                          ),
                                        ),
                                        pw.Padding(
                                          padding: const pw.EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 8,
                                          ),
                                          child: pw.Text(
                                            isLorryCopy
                                                ? _formatIndianNumber(balance)
                                                : 'FIXED',
                                            style: pw.TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: pw.FontWeight.bold,
                                              color: black,
                                            ),
                                            textAlign: pw.TextAlign.right,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),

                        // 2E. FULL-WIDTH RUPEES IN WORDS BAR (Classic Bell & Lakshmi Style)
                        pw.Container(
                          decoration: const pw.BoxDecoration(
                            border: pw.Border(
                              bottom: pw.BorderSide(color: black, width: thinLine),
                            ),
                          ),
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4.5,
                          ),
                          child: pw.Row(
                            crossAxisAlignment: pw.CrossAxisAlignment.center,
                            children: [
                              pw.Text('$freightType Rupees :  ', style: labelBoldStyle),
                              pw.Expanded(
                                child: pw.Text(
                                  isLorryCopy
                                      ? _numberToWords(
                                          balance > 0 ? balance : totalFreight,
                                        )
                                      : '***',
                                  style: pw.TextStyle(
                                    font: timesItalic,
                                    fontSize: 8.8,
                                    fontWeight: pw.FontWeight.bold,
                                    color: black,
                                  ),
                                  maxLines: 1,
                                ),
                              ),
                            ],
                          ),
                        ),

                        // 2F. BOTTOM FOOTER (Snapped to Master 65% | 35% vertical spine!)
                        pw.Table(
                          border: const pw.TableBorder(
                            verticalInside: pw.BorderSide(color: black, width: thinLine),
                          ),
                          columnWidths: const {
                            0: pw.FlexColumnWidth(65),
                            1: pw.FlexColumnWidth(35),
                          },
                          children: [
                            pw.TableRow(
                              verticalAlignment: pw.TableCellVerticalAlignment.full,
                              children: [
                                pw.Padding(
                                  padding: const pw.EdgeInsets.fromLTRB(8, 5, 8, 5),
                                  child: pw.Column(
                                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                                    children: [
                                      pw.Row(
                                        children: [
                                          pw.Text(
                                            'Delivery At / Transhipment :  ',
                                            style: labelStyle,
                                          ),
                                          pw.Expanded(
                                            child: pw.Text(
                                              deliveryAt,
                                              style: valStyle,
                                              maxLines: 1,
                                            ),
                                          ),
                                        ],
                                      ),
                                      pw.SizedBox(height: 11),
                                      pw.Row(
                                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                                        children: [
                                          pw.Text(
                                            'GST RCM PAYABLE BY CONSIGNEE / CONSIGNOR',
                                            style: labelBoldStyle,
                                          ),
                                          pw.Text(
                                            'Not responsible for fire, leakage or breakage.',
                                            style: const pw.TextStyle(fontSize: 6.2, color: muted),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                pw.Padding(
                                  padding: const pw.EdgeInsets.fromLTRB(8, 5, 8, 5),
                                  child: pw.Column(
                                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                                    children: [
                                      pw.Text(
                                        'For $companyName',
                                        style: pw.TextStyle(
                                          fontSize: 7.8,
                                          fontWeight: pw.FontWeight.bold,
                                          color: black,
                                        ),
                                        textAlign: pw.TextAlign.center,
                                      ),
                                      pw.SizedBox(height: 18),
                                      pw.Text(
                                        'Authorised Signatory',
                                        style: tinyStyle,
                                        textAlign: pw.TextAlign.center,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              );

        pw.Widget buildOldErpA5ConsigneeCard() {
          // Exact Old-ERP Plain-Paper A5 layout (Lakshmi / Bell Sivakasi classic skeleton)
          final List<pw.Widget> articleQtyWidgets = [];
          final List<pw.Widget> descLineWidgets = [];
          if (goodsList.isEmpty) {
            articleQtyWidgets.add(pw.Text('-', style: valStyle));
            descLineWidgets.add(pw.Text('-', style: bodyStyle));
          } else {
            for (final g in goodsList) {
              final qty = (g['articleCount'] ?? g['articles'] ?? '0').toString();
              final unitDesc = [
                (g['units'] ?? '').toString().trim(),
                (g['description'] ?? '').toString().trim(),
              ].where((s) => s.isNotEmpty).join(' - ').toUpperCase();
              final wt = (g['weight'] ?? '').toString().trim();
              final wtSuffix = wt.isNotEmpty ? ' ($wt)' : '';
              articleQtyWidgets.add(
                pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 2.5),
                  child: pw.Text(
                    qty,
                    style: pw.TextStyle(
                      fontSize: 9.2,
                      fontWeight: pw.FontWeight.bold,
                      color: black,
                    ),
                    textAlign: pw.TextAlign.center,
                  ),
                ),
              );
              descLineWidgets.add(
                pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 2.5),
                  child: pw.Text(
                    '${unitDesc.isNotEmpty ? unitDesc : '-'}$wtSuffix',
                    style: bodyStyle,
                    maxLines: 1,
                  ),
                ),
              );
            }
          }

          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              // Subtle top line above outer frame
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('Subject to Sivakasi Jurisdiction', style: tinyStyle),
                  pw.Text(
                    invocationText,
                    style: pw.TextStyle(
                      font: isAp ? null : timesItalic,
                      fontSize: isAp ? 7.4 : 8.2,
                      fontWeight: pw.FontWeight.bold,
                      color: black,
                    ),
                  ),
                  pw.Text(
                    'CONSIGNEE COPY',
                    style: pw.TextStyle(
                      fontSize: 7.4,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 0.4,
                      color: black,
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 2.5),

              // SINGLE OUTER BOX (Old ERP A5 skeleton)
              pw.Container(
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: black, width: outerLine),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                  children: [
                    // ROW 1: COMPANY HEADER (66%) | G.C. NOTE NO. & DATE (34%)
                    pw.Table(
                      border: const pw.TableBorder(
                        bottom: pw.BorderSide(color: black, width: thinLine),
                        verticalInside: pw.BorderSide(color: black, width: thinLine),
                      ),
                      columnWidths: const {
                        0: pw.FlexColumnWidth(66),
                        1: pw.FlexColumnWidth(34),
                      },
                      children: [
                        pw.TableRow(
                          verticalAlignment: pw.TableCellVerticalAlignment.full,
                          children: [
                            pw.Padding(
                              padding: const pw.EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 5,
                              ),
                              child: pw.Row(
                                crossAxisAlignment: pw.CrossAxisAlignment.center,
                                children: [
                                  pw.Container(
                                    width: 30,
                                    height: 30,
                                    alignment: pw.Alignment.center,
                                    child: pw.Text(
                                      isAp ? 'AP' : 'BL',
                                      style: pw.TextStyle(
                                        font: timesBold,
                                        fontSize: 19,
                                        fontWeight: pw.FontWeight.bold,
                                        color: black,
                                      ),
                                    ),
                                  ),
                                  pw.SizedBox(width: 6),
                                  pw.Expanded(
                                    child: pw.Column(
                                      crossAxisAlignment: pw.CrossAxisAlignment.center,
                                      children: [
                                        pw.Text(
                                          companyName,
                                          style: pw.TextStyle(
                                            font: timesBold,
                                            fontSize: 17.5,
                                            letterSpacing: 0.4,
                                            color: black,
                                          ),
                                        ),
                                        pw.SizedBox(height: 1),
                                        pw.Text(
                                          companyAddress,
                                          style: const pw.TextStyle(
                                            fontSize: 7.4,
                                            color: black,
                                          ),
                                          textAlign: pw.TextAlign.center,
                                        ),
                                        pw.SizedBox(height: 1),
                                        pw.Text(
                                          'GSTIN : $companyGstin$companyPhone',
                                          style: labelBoldStyle,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            pw.Padding(
                              padding: const pw.EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              child: pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                                mainAxisAlignment: pw.MainAxisAlignment.center,
                                children: [
                                  pw.Row(
                                    children: [
                                      pw.SizedBox(
                                        width: 62,
                                        child: pw.Text('G.C. Note No.', style: smallStyle),
                                      ),
                                      pw.Text(':  ', style: smallStyle),
                                      pw.Expanded(
                                        child: pw.Text(
                                          gcNo.isNotEmpty ? gcNo : '-',
                                          style: pw.TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: pw.FontWeight.bold,
                                            color: black,
                                          ),
                                          maxLines: 1,
                                        ),
                                      ),
                                    ],
                                  ),
                                  pw.SizedBox(height: 5),
                                  pw.Row(
                                    children: [
                                      pw.SizedBox(
                                        width: 62,
                                        child: pw.Text('Date', style: smallStyle),
                                      ),
                                      pw.Text(':  ', style: smallStyle),
                                      pw.Expanded(
                                        child: pw.Text(
                                          _formatDdMmYyyy(gc['date']),
                                          style: valStyle,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),

                    // ROW 2: LORRY OWNER ADDRESS / VEHICLE NO.
                    pw.Container(
                      decoration: const pw.BoxDecoration(
                        border: pw.Border(
                          bottom: pw.BorderSide(color: black, width: thinLine),
                        ),
                      ),
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3.5,
                      ),
                      child: pw.Row(
                        children: [
                          pw.Text(
                            'Lorry Owner Address :  ',
                            style: labelBoldStyle,
                          ),
                          pw.Text(
                            vehicleNo.isNotEmpty ? vehicleNo : '',
                            style: valStyle,
                          ),
                        ],
                      ),
                    ),

                    // ROW 3: CONSIGNOR M/s. (42%) | FREIGHT (16%) | CONSIGNEE M/s. (42%)
                    pw.Table(
                      border: const pw.TableBorder(
                        bottom: pw.BorderSide(color: black, width: thinLine),
                        verticalInside: pw.BorderSide(color: black, width: thinLine),
                      ),
                      columnWidths: const {
                        0: pw.FlexColumnWidth(42),
                        1: pw.FlexColumnWidth(16),
                        2: pw.FlexColumnWidth(42),
                      },
                      children: [
                        pw.TableRow(
                          verticalAlignment: pw.TableCellVerticalAlignment.full,
                          children: [
                            pw.Padding(
                              padding: const pw.EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 4.5,
                              ),
                              child: pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.start,
                                children: [
                                  pw.Text('Consignor M/s.', style: labelBoldStyle),
                                  pw.SizedBox(height: 1.5),
                                  pw.Text(
                                    cnorName,
                                    style: pw.TextStyle(
                                      fontSize: 9.0,
                                      fontWeight: pw.FontWeight.bold,
                                      color: black,
                                    ),
                                    maxLines: 2,
                                  ),
                                  if (cnorAddr.isNotEmpty) ...[
                                    pw.SizedBox(height: 1),
                                    pw.Text(cnorAddr, style: tinyStyle, maxLines: 2),
                                  ],
                                  pw.SizedBox(height: 1),
                                  pw.Text(
                                    'GST-$cnorGstin  |  $cnorCity',
                                    style: smallStyle,
                                    maxLines: 1,
                                  ),
                                ],
                              ),
                            ),
                            pw.Padding(
                              padding: const pw.EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 4.5,
                              ),
                              child: pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.center,
                                mainAxisAlignment: pw.MainAxisAlignment.center,
                                children: [
                                  pw.Text(
                                    'FREIGHT',
                                    style: pw.TextStyle(
                                      fontSize: 8.6,
                                      fontWeight: pw.FontWeight.bold,
                                      color: black,
                                    ),
                                  ),
                                  pw.SizedBox(height: 2.5),
                                  pw.Text('Charged', style: smallStyle),
                                  pw.SizedBox(height: 2),
                                  pw.Text(
                                    chargedUpto,
                                    style: pw.TextStyle(
                                      fontSize: 8.8,
                                      fontWeight: pw.FontWeight.bold,
                                      color: black,
                                    ),
                                    textAlign: pw.TextAlign.center,
                                    maxLines: 2,
                                  ),
                                ],
                              ),
                            ),
                            pw.Padding(
                              padding: const pw.EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 4.5,
                              ),
                              child: pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.start,
                                children: [
                                  pw.Text('Consignee M/s.', style: labelBoldStyle),
                                  pw.SizedBox(height: 1.5),
                                  pw.Text(
                                    cneeName,
                                    style: pw.TextStyle(
                                      fontSize: 9.0,
                                      fontWeight: pw.FontWeight.bold,
                                      color: black,
                                    ),
                                    maxLines: 2,
                                  ),
                                  if (cneeAddr.isNotEmpty) ...[
                                    pw.SizedBox(height: 1),
                                    pw.Text(cneeAddr, style: tinyStyle, maxLines: 2),
                                  ],
                                  pw.SizedBox(height: 1),
                                  pw.Text(
                                    'GST-$cneeGstin  |  $destCity',
                                    style: smallStyle,
                                    maxLines: 1,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),

                    // ROW 4: MAIN TABLE — Exact 4-Column Old ERP A5 Layout
                    // Col 0: No. of Articles (10%) | Col 1: Description + RCM Box + 4-Box Strip (56%)
                    // Col 2: Charge Labels (18%)   | Col 3: Amount (16%)
                    // Header strip
                    pw.Table(
                      border: const pw.TableBorder(
                        bottom: pw.BorderSide(color: black, width: thinLine),
                        verticalInside: pw.BorderSide(color: black, width: thinLine),
                      ),
                      columnWidths: const {
                        0: pw.FlexColumnWidth(10),
                        1: pw.FlexColumnWidth(56),
                        2: pw.FlexColumnWidth(18),
                        3: pw.FlexColumnWidth(16),
                      },
                      children: [
                        pw.TableRow(
                          verticalAlignment: pw.TableCellVerticalAlignment.middle,
                          children: [
                            pw.Padding(
                              padding: const pw.EdgeInsets.symmetric(
                                vertical: 3,
                                horizontal: 3,
                              ),
                              child: pw.Text(
                                'No. of\nArticles',
                                style: labelBoldStyle,
                                textAlign: pw.TextAlign.center,
                              ),
                            ),
                            pw.Padding(
                              padding: const pw.EdgeInsets.symmetric(
                                vertical: 3,
                                horizontal: 6,
                              ),
                              child: pw.Text(
                                'Description',
                                style: labelBoldStyle,
                                textAlign: pw.TextAlign.center,
                              ),
                            ),
                            pw.Padding(
                              padding: const pw.EdgeInsets.symmetric(
                                vertical: 3,
                                horizontal: 4,
                              ),
                              child: pw.Text(' ', style: labelBoldStyle),
                            ),
                            pw.Padding(
                              padding: const pw.EdgeInsets.symmetric(
                                vertical: 3,
                                horizontal: 6,
                              ),
                              child: pw.Text(
                                'Amount',
                                style: labelBoldStyle,
                                textAlign: pw.TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),

                    // Main Body Content (exact 10 | 56 | 18 | 16 alignment!)
                    pw.Table(
                      border: const pw.TableBorder(
                        bottom: pw.BorderSide(color: black, width: thinLine),
                        verticalInside: pw.BorderSide(color: black, width: thinLine),
                      ),
                      columnWidths: const {
                        0: pw.FlexColumnWidth(10),
                        1: pw.FlexColumnWidth(56),
                        2: pw.FlexColumnWidth(18),
                        3: pw.FlexColumnWidth(16),
                      },
                      children: [
                        pw.TableRow(
                          verticalAlignment: pw.TableCellVerticalAlignment.full,
                          children: [
                            // Col 0: No. of Articles
                            pw.Padding(
                              padding: const pw.EdgeInsets.fromLTRB(4, 15, 4, 6),
                              child: pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.center,
                                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                                children: [
                                  pw.Column(children: articleQtyWidgets),
                                  if (goodsList.length > 1)
                                    pw.Container(
                                      padding: const pw.EdgeInsets.only(top: 3),
                                      decoration: const pw.BoxDecoration(
                                        border: pw.Border(
                                          top: pw.BorderSide(
                                            color: black,
                                            width: hairLine,
                                          ),
                                        ),
                                      ),
                                      child: pw.Text(
                                        'Tot: $totalPkgs',
                                        style: labelBoldStyle,
                                      ),
                                    ),
                                ],
                              ),
                            ),

                            // Col 1: Said to Contain + Boxed RCM Stamp + 4-Box Strip
                            pw.Column(
                              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                              children: [
                                // Open Said to Contain goods list
                                pw.Padding(
                                  padding: const pw.EdgeInsets.fromLTRB(6, 5, 6, 4),
                                  child: pw.Column(
                                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                                    children: [
                                      pw.Text(
                                        'Said to Contain',
                                        style: labelBoldStyle,
                                      ),
                                      pw.SizedBox(height: 3),
                                      ...descLineWidgets,
                                    ],
                                  ),
                                ),
                                // Classic bottom section inside Description: Boxed RCM stamp + 4-Box Strip
                                pw.Column(
                                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                                  children: [
                                    // Tucked RCM box right above Bill No. & Date (just like Image 2!)
                                    pw.Container(
                                      padding: const pw.EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 2.5,
                                      ),
                                      decoration: const pw.BoxDecoration(
                                        border: pw.Border(
                                          top: pw.BorderSide(
                                            color: black,
                                            width: thinLine,
                                          ),
                                          right: pw.BorderSide(
                                            color: black,
                                            width: thinLine,
                                          ),
                                        ),
                                      ),
                                      child: pw.Column(
                                        crossAxisAlignment:
                                            pw.CrossAxisAlignment.start,
                                        children: [
                                          pw.Text(
                                            'FREIGHT CHARGES',
                                            style: pw.TextStyle(
                                              fontSize: 6.5,
                                              fontWeight: pw.FontWeight.bold,
                                              color: black,
                                            ),
                                          ),
                                          pw.Text(
                                            'GST PAYABLE BY CONSIGNEE / CONSIGNOR',
                                            style: pw.TextStyle(
                                              fontSize: 6.5,
                                              fontWeight: pw.FontWeight.bold,
                                              color: black,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    // 4-Box Strip: Bill No. & Date | Private Mark | AT OWNER'S RISK | Goods Value
                                    pw.Table(
                                      border: const pw.TableBorder(
                                        top: pw.BorderSide(
                                          color: black,
                                          width: thinLine,
                                        ),
                                        verticalInside: pw.BorderSide(
                                          color: black,
                                          width: thinLine,
                                        ),
                                      ),
                                      columnWidths: const {
                                        0: pw.FlexColumnWidth(29),
                                        1: pw.FlexColumnWidth(23),
                                        2: pw.FlexColumnWidth(19),
                                        3: pw.FlexColumnWidth(29),
                                      },
                                      children: [
                                        pw.TableRow(
                                          verticalAlignment:
                                              pw.TableCellVerticalAlignment.full,
                                          children: [
                                            pw.Padding(
                                              padding: const pw.EdgeInsets.symmetric(
                                                horizontal: 4,
                                                vertical: 3.5,
                                              ),
                                              child: pw.Column(
                                                crossAxisAlignment:
                                                    pw.CrossAxisAlignment.center,
                                                children: [
                                                  pw.Text(
                                                    'Bill No. & Date',
                                                    style: labelBoldStyle,
                                                  ),
                                                  pw.SizedBox(height: 2),
                                                  pw.Text(
                                                    invNo,
                                                    style: smallStyle,
                                                    textAlign: pw.TextAlign.center,
                                                    maxLines: 2,
                                                  ),
                                                ],
                                              ),
                                            ),
                                            pw.Padding(
                                              padding: const pw.EdgeInsets.symmetric(
                                                horizontal: 4,
                                                vertical: 3.5,
                                              ),
                                              child: pw.Column(
                                                crossAxisAlignment:
                                                    pw.CrossAxisAlignment.center,
                                                children: [
                                                  pw.Text(
                                                    'Private Mark',
                                                    style: labelBoldStyle,
                                                  ),
                                                  pw.SizedBox(height: 2),
                                                  pw.Text(
                                                    pvtMark.isNotEmpty
                                                        ? pvtMark
                                                        : 'AS PER BILL',
                                                    style: smallStyle,
                                                    textAlign: pw.TextAlign.center,
                                                    maxLines: 2,
                                                  ),
                                                ],
                                              ),
                                            ),
                                            pw.Padding(
                                              padding: const pw.EdgeInsets.symmetric(
                                                horizontal: 3,
                                                vertical: 3.5,
                                              ),
                                              child: pw.Center(
                                                child: pw.Text(
                                                  'AT\nOWNER\'S\nRISK',
                                                  style: pw.TextStyle(
                                                    fontSize: 7.4,
                                                    fontWeight: pw.FontWeight.bold,
                                                    color: black,
                                                  ),
                                                  textAlign: pw.TextAlign.center,
                                                ),
                                              ),
                                            ),
                                            pw.Padding(
                                              padding: const pw.EdgeInsets.symmetric(
                                                horizontal: 4,
                                                vertical: 3.5,
                                              ),
                                              child: pw.Column(
                                                crossAxisAlignment:
                                                    pw.CrossAxisAlignment.center,
                                                children: [
                                                  pw.Text(
                                                    'Goods Value',
                                                    style: labelBoldStyle,
                                                  ),
                                                  pw.SizedBox(height: 1.5),
                                                  pw.Text(
                                                    invValStr,
                                                    style: valStyle,
                                                    maxLines: 1,
                                                  ),
                                                  pw.SizedBox(height: 1),
                                                  pw.Text(
                                                    '(Unloading Charges\nPayable by Party)',
                                                    style: const pw.TextStyle(
                                                      fontSize: 5.8,
                                                      color: muted,
                                                    ),
                                                    textAlign: pw.TextAlign.center,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ],
                            ),

                            // Col 2: Right-aligned Charge Labels (matching Image 2!)
                            pw.Column(
                              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                              children: [
                                pw.Padding(
                                  padding: const pw.EdgeInsets.fromLTRB(4, 9, 6, 4),
                                  child: pw.Column(
                                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                                    children: [
                                      pw.Text('Freight Fixed', style: labelBoldStyle),
                                      pw.SizedBox(height: 11),
                                      pw.Text('Advance Paid', style: labelBoldStyle),
                                      pw.SizedBox(height: 11),
                                      pw.Text('Balance', style: labelBoldStyle),
                                      pw.SizedBox(height: 11),
                                      pw.Text(
                                        'Statistical Charges',
                                        style: labelBoldStyle,
                                      ),
                                    ],
                                  ),
                                ),
                                pw.Container(
                                  decoration: const pw.BoxDecoration(
                                    border: pw.Border(
                                      top: pw.BorderSide(
                                        color: black,
                                        width: thinLine,
                                      ),
                                    ),
                                  ),
                                  padding: const pw.EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 8,
                                  ),
                                  child: pw.Text(
                                    'Total $freightType',
                                    style: pw.TextStyle(
                                      fontSize: 8.2,
                                      fontWeight: pw.FontWeight.bold,
                                      color: black,
                                    ),
                                    textAlign: pw.TextAlign.right,
                                  ),
                                ),
                              ],
                            ),

                            // Col 3: Right-aligned Amounts (FIXED on Consignee Copy, horizontal rules matching Image 2)
                            pw.Column(
                              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                              children: [
                                pw.Padding(
                                  padding: const pw.EdgeInsets.fromLTRB(4, 9, 6, 4),
                                  child: pw.Column(
                                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                                    children: [
                                      pw.Text('FIXED', style: valStyle),
                                      pw.SizedBox(height: 10),
                                      pw.Container(
                                        padding: const pw.EdgeInsets.only(bottom: 3),
                                        decoration: const pw.BoxDecoration(
                                          border: pw.Border(
                                            bottom: pw.BorderSide(
                                              color: black,
                                              width: hairLine,
                                            ),
                                          ),
                                        ),
                                        width: double.infinity,
                                        child: pw.Text(
                                          'Nil',
                                          style: smallStyle,
                                          textAlign: pw.TextAlign.right,
                                        ),
                                      ),
                                      pw.SizedBox(height: 7),
                                      pw.Text('FIXED', style: valStyle),
                                      pw.SizedBox(height: 10),
                                      pw.Text('FIXED', style: smallStyle),
                                    ],
                                  ),
                                ),
                                pw.Container(
                                  decoration: const pw.BoxDecoration(
                                    border: pw.Border(
                                      top: pw.BorderSide(
                                        color: black,
                                        width: thinLine,
                                      ),
                                    ),
                                  ),
                                  padding: const pw.EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 8,
                                  ),
                                  child: pw.Text(
                                    'FIXED',
                                    style: pw.TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: pw.FontWeight.bold,
                                      color: black,
                                    ),
                                    textAlign: pw.TextAlign.right,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),

                    // ROW 5: FULL-WIDTH TO PAY RUPEES ROW (exact match to Image 2)
                    pw.Container(
                      decoration: const pw.BoxDecoration(
                        border: pw.Border(
                          bottom: pw.BorderSide(color: black, width: thinLine),
                        ),
                      ),
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4.5,
                      ),
                      child: pw.Row(
                        children: [
                          pw.Text(
                            '$freightType Rupees  :   ',
                            style: labelBoldStyle,
                          ),
                          pw.Text(
                            '***',
                            style: valStyle,
                          ),
                        ],
                      ),
                    ),

                    // ROW 6: DELIVERY AT (66%) | FOR COMPANY (34%) — snapped to exact same 66/34 spine!
                    pw.Table(
                      border: const pw.TableBorder(
                        verticalInside: pw.BorderSide(color: black, width: thinLine),
                      ),
                      columnWidths: const {
                        0: pw.FlexColumnWidth(66),
                        1: pw.FlexColumnWidth(34),
                      },
                      children: [
                        pw.TableRow(
                          verticalAlignment: pw.TableCellVerticalAlignment.full,
                          children: [
                            pw.Padding(
                              padding: const pw.EdgeInsets.fromLTRB(8, 5, 8, 16),
                              child: pw.Row(
                                crossAxisAlignment: pw.CrossAxisAlignment.start,
                                children: [
                                  pw.Text('Delivery At', style: labelBoldStyle),
                                  pw.SizedBox(width: 48),
                                  pw.Text(':   ', style: labelBoldStyle),
                                  pw.Expanded(
                                    child: pw.Text(
                                      deliveryAt,
                                      style: valStyle,
                                      maxLines: 1,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            pw.Padding(
                              padding: const pw.EdgeInsets.fromLTRB(8, 5, 8, 5),
                              child: pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.center,
                                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                                children: [
                                  pw.Text(
                                    'For $companyName',
                                    style: pw.TextStyle(
                                      fontSize: 8.2,
                                      fontWeight: pw.FontWeight.bold,
                                      color: black,
                                    ),
                                    textAlign: pw.TextAlign.center,
                                  ),
                                  pw.SizedBox(height: 18),
                                  pw.Text(
                                    'Authorised Signatory',
                                    style: tinyStyle,
                                    textAlign: pw.TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        }

        // Unified GC layout across Consignor, Consignee & Lorry copies
        // (freight figures remain masked as 'FIXED' on Consignor/Consignee and full on Lorry Copy)
        final pw.Widget Function() activeCardBuilder = buildGcCard;

        if (isA4Half) {
          a4HalfQueue.add(activeCardBuilder);
        } else if (paperMode == 'a5_rotated') {
          // Legacy rotated A5 option kept for backwards compatibility
          const double innerLandscapeW = 595.28 - 36.0;
          const double innerLandscapeH = 419.53 - 24.0;
          pdf.addPage(
            pw.Page(
              pageFormat: PdfPageFormat.a5,
              margin: const pw.EdgeInsets.fromLTRB(12, 18, 12, 18),
              build: (pw.Context context) {
                return pw.Center(
                  child: pw.Transform.rotateBox(
                    angle: math.pi / 2,
                    child: pw.SizedBox(
                      width: innerLandscapeW,
                      height: innerLandscapeH,
                      child: activeCardBuilder(),
                    ),
                  ),
                );
              },
            ),
          );
        } else {
          pdf.addPage(
            pw.Page(
              pageFormat: PdfPageFormat.a5.landscape,
              margin: const pw.EdgeInsets.fromLTRB(18, 12, 18, 12),
              build: (pw.Context context) => activeCardBuilder(),
            ),
          );
        }
      }
    }

    // Flush A4 2-in-1 queue: pair copies 2-per-A4 sheet (Consignor top + dotted cut line + Consignee bottom)
    for (int i = 0; i < a4HalfQueue.length; i += 2) {
      final topCard = a4HalfQueue[i];
      final bottomCard = (i + 1 < a4HalfQueue.length) ? a4HalfQueue[i + 1] : null;
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.zero,
          build: (pw.Context context) {
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Expanded(
                  child: pw.Container(
                    padding: const pw.EdgeInsets.fromLTRB(20, 14, 20, 8),
                    alignment: pw.Alignment.topCenter,
                    child: topCard(),
                  ),
                ),
                // Crisp minimal-ink dotted tear/cut line between top & bottom copies
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 18, vertical: 2),
                  child: pw.Row(
                    children: List.generate(
                      64,
                      (_) => pw.Expanded(
                        child: pw.Container(
                          height: 0.6,
                          margin: const pw.EdgeInsets.symmetric(horizontal: 1.5),
                          color: PdfColors.grey600,
                        ),
                      ),
                    ),
                  ),
                ),
                pw.Expanded(
                  child: bottomCard != null
                      ? pw.Container(
                          padding: const pw.EdgeInsets.fromLTRB(20, 8, 20, 14),
                          alignment: pw.Alignment.topCenter,
                          child: bottomCard(),
                        )
                      : pw.SizedBox(),
                ),
              ],
            );
          },
        ),
      );
    }

    return pdf.save();
  }

  static pw.TableRow _freightRow(String label, String value, {bool prominent = false}) {
    return pw.TableRow(
      children: [
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 6.5, horizontal: 6),
          child: pw.Text(
            label,
            style: pw.TextStyle(
              fontSize: prominent ? 8.8 : 8.4,
              fontWeight: prominent ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: prominent ? PdfColors.black : PdfColors.grey700,
            ),
          ),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 6.5, horizontal: 6),
          child: pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: prominent ? 11 : 9.2,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.black,
            ),
            textAlign: pw.TextAlign.right,
          ),
        ),
      ],
    );
  }

  static pw.Widget _kvRow(
    String k,
    String v,
    pw.TextStyle ks,
    pw.TextStyle vs,
  ) {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(k, style: ks),
        pw.Flexible(child: pw.Text(v, style: vs, maxLines: 1)),
      ],
    );
  }

  /// Backward-compatible single GDM Standard PDF generator.
  static Future<Uint8List> generateGdmPreview(Map<String, dynamic> gdm) async {
    return generateGdmsPdf([gdm], format: 'gdm');
  }

  /// Generates Standard GDM ('gdm'), Official NIC CEWB ('cewb'), or Combined ('gdm-combined')
  /// across one or multiple GDMs in a single batch PDF.
  static Future<Uint8List> generateGdmsPdf(
    List<Map<String, dynamic>> gdms, {
    String format = 'gdm',
  }) async {
    final pdf = pw.Document();

    for (final gdm in gdms) {
      if (format == 'gdm' || format == 'gdm-combined') {
        _addStandardGdmPages(pdf, gdm);
      }
      if (format == 'cewb' || format == 'gdm-combined') {
        _addOfficialCewbPages(pdf, gdm);
      }
    }

    return pdf.save();
  }

  /// Generates 100% monochrome black, minimal-ink, true multi-page A4 Standard GDM Manifest.
  static void _addStandardGdmPages(pw.Document pdf, Map<String, dynamic> gdm) {
    final gcs = gdm['gcs'] as List? ?? [];
    final firstGcNo =
        gcs.isNotEmpty ? (gcs.first['gcNumber']?.toString() ?? '') : '';
    final gdmNo = (gdm['gdmNumber'] ?? '').toString().trim();
    final isAp = firstGcNo.toUpperCase().startsWith('AP') ||
        gdmNo.toUpperCase().startsWith('AP');

    final companyName = isAp ? 'A.P. ROADLINES' : 'THE BELL LORRY AGENCIES';
    const address = '359, THIRUTHANGAL ROAD, SIVAKASI - 626123';
    final phone = isAp ? '' : 'PH: 04562-221253';
    final gstin = isAp ? '33AADHP9192F1Z0' : '33AGKPK2374D1ZN';

    const black = PdfColors.black;
    const labelGrey = PdfColors.grey700;
    const double outerLine = 0.7;
    const double thinLine = 0.4;

    const labelStyle = pw.TextStyle(fontSize: 7.5, color: labelGrey);
    final boldText = pw.TextStyle(
      fontWeight: pw.FontWeight.bold,
      fontSize: 8.5,
      color: black,
    );
    const normText = pw.TextStyle(fontSize: 8.2, color: black);
    const tinyStyle = pw.TextStyle(fontSize: 7.2, color: labelGrey);

    int globalCases = 0;
    int globalCartons = 0;
    int globalBundles = 0;
    double totalFreight = 0.0;

    final List<pw.TableRow> tableRows = [
      // Repeating crisp monochrome header row (zero background fill)
      pw.TableRow(
        repeat: true,
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            top: pw.BorderSide(color: black, width: outerLine),
            bottom: pw.BorderSide(color: black, width: outerLine),
          ),
        ),
        children: [
          _gdmHeaderCell('S.NO', align: pw.TextAlign.center),
          _gdmHeaderCell('GC NO', align: pw.TextAlign.center),
          _gdmHeaderCell('CONSIGNOR', align: pw.TextAlign.left),
          _gdmHeaderCell('CONSIGNEE', align: pw.TextAlign.left),
          _gdmHeaderCell('C/S', align: pw.TextAlign.center),
          _gdmHeaderCell('C/N', align: pw.TextAlign.center),
          _gdmHeaderCell('BDL/S', align: pw.TextAlign.center),
          _gdmHeaderCell('FREIGHT', align: pw.TextAlign.right),
        ],
      ),
    ];

    for (int i = 0; i < gcs.length; i++) {
      final gc = gcs[i] as Map<String, dynamic>;
      int rowCases = 0, rowCartons = 0, rowBundles = 0;

      final goodsList = gc['goods'] as List? ?? [];
      if (goodsList.isNotEmpty) {
        for (final g in goodsList) {
          final int count = int.tryParse(
                (g['articleCount'] ?? g['articles'] ?? '0').toString(),
              ) ??
              0;
          final unitStr = (g['units'] ?? '').toString().toLowerCase();
          if (unitStr.contains('carton') || unitStr.contains('ctn')) {
            rowCartons += count;
          } else if (unitStr.contains('bundle') || unitStr.contains('bdl')) {
            rowBundles += count;
          } else {
            rowCases += count;
          }
        }
      } else {
        rowCases += int.tryParse((gc['articles'] ?? '0').toString()) ?? 0;
      }

      globalCases += rowCases;
      globalCartons += rowCartons;
      globalBundles += rowBundles;

      final freight =
          double.tryParse(gc['freightTotal']?.toString() ?? '0') ?? 0.0;
      totalFreight += freight;

      final cnorName =
          (gc['consignor']?['name'] ?? gc['consignorName'] ?? '')
              .toString()
              .trim()
              .toUpperCase();
      final cneeName =
          (gc['consignee']?['name'] ?? gc['consigneeName'] ?? '')
              .toString()
              .trim()
              .toUpperCase();
      final cneeCity = (gc['consignee']?['city'] ?? '')
          .toString()
          .trim()
          .toUpperCase();
      final cneeDisplay =
          cneeCity.isNotEmpty ? '$cneeName\n($cneeCity)' : cneeName;

      tableRows.add(
        pw.TableRow(
          children: [
            _gdmCell('${i + 1}', normText, align: pw.TextAlign.center),
            _gdmCell(
              (gc['gcNumber'] ?? '').toString(),
              boldText,
              align: pw.TextAlign.center,
            ),
            _gdmCell(cnorName.isNotEmpty ? cnorName : '-', normText),
            _gdmCell(cneeDisplay.isNotEmpty ? cneeDisplay : '-', normText),
            _gdmCell(
              rowCases > 0 ? '$rowCases' : '-',
              boldText,
              align: pw.TextAlign.center,
            ),
            _gdmCell(
              rowCartons > 0 ? '$rowCartons' : '-',
              boldText,
              align: pw.TextAlign.center,
            ),
            _gdmCell(
              rowBundles > 0 ? '$rowBundles' : '-',
              boldText,
              align: pw.TextAlign.center,
            ),
            _gdmCell(
              freight > 0 ? freight.toStringAsFixed(2) : '-',
              boldText,
              align: pw.TextAlign.right,
            ),
          ],
        ),
      );
    }

    // Bold Totals Row (thin top/bottom rule, zero grey fill)
    final totalStyle = pw.TextStyle(
      fontWeight: pw.FontWeight.bold,
      fontSize: 9,
      color: black,
    );
    tableRows.add(
      pw.TableRow(
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            top: pw.BorderSide(color: black, width: outerLine),
            bottom: pw.BorderSide(color: black, width: outerLine),
          ),
        ),
        children: [
          _gdmCell('', totalStyle),
          _gdmCell('${gcs.length} GCs', tinyStyle, align: pw.TextAlign.center),
          _gdmCell('', totalStyle),
          _gdmCell('TOTAL', totalStyle, align: pw.TextAlign.right),
          _gdmCell(
            globalCases > 0 ? '$globalCases' : '-',
            totalStyle,
            align: pw.TextAlign.center,
          ),
          _gdmCell(
            globalCartons > 0 ? '$globalCartons' : '-',
            totalStyle,
            align: pw.TextAlign.center,
          ),
          _gdmCell(
            globalBundles > 0 ? '$globalBundles' : '-',
            totalStyle,
            align: pw.TextAlign.center,
          ),
          _gdmCell(
            totalFreight.toStringAsFixed(2),
            totalStyle,
            align: pw.TextAlign.right,
          ),
        ],
      ),
    );

    final vehicle = gdm['vehicle'] as Map<String, dynamic>? ?? {};
    final vehicleNo =
        (vehicle['vehicleNumber'] ?? gdm['vehicleNumber'] ?? '-')
            .toString()
            .toUpperCase();
    final ownerName = (vehicle['ownerName'] ?? '-').toString();
    final ownerPhone = (vehicle['ownerPhone'] ?? '').toString().trim();
    final driverName =
        (gdm['driverName'] ?? vehicle['driverName'] ?? '-').toString();
    final driverPhone =
        (gdm['driverPhone'] ?? vehicle['driverPhone'] ?? '').toString().trim();
    final cewbNo = (gdm['cewbNumber'] ?? '').toString().trim();
    final formattedDate = _formatDdMmYyyy(gdm['date']);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(20, 18, 20, 20),
        header: (pw.Context context) {
          if (context.pageNumber > 1) {
            return pw.Container(
              margin: const pw.EdgeInsets.only(bottom: 6),
              padding: const pw.EdgeInsets.only(bottom: 4),
              decoration: const pw.BoxDecoration(
                border: pw.Border(
                  bottom: pw.BorderSide(color: black, width: thinLine),
                ),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    '$companyName  -  GDM $gdmNo (Cont.)',
                    style: boldText,
                  ),
                  pw.Text(
                    'Lorry: $vehicleNo  |  Date: $formattedDate',
                    style: tinyStyle,
                  ),
                ],
              ),
            );
          }
          return pw.SizedBox();
        },
        footer: (pw.Context context) {
          return pw.Container(
            margin: const pw.EdgeInsets.only(top: 6),
            padding: const pw.EdgeInsets.only(top: 4),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(color: black, width: thinLine),
              ),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'GDM No: ${gdmNo.isNotEmpty ? gdmNo : '-'}  |  Lorry: $vehicleNo',
                  style: tinyStyle,
                ),
                pw.Text(
                  'Page ${context.pageNumber} of ${context.pagesCount}',
                  style: tinyStyle,
                ),
              ],
            ),
          );
        },
        build: (pw.Context context) {
          return [
            // 1. Monochrome Company Header Box
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: black, width: outerLine),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(color: black, width: 0.6),
                    ),
                    child: pw.Text(
                      isAp ? 'AP' : 'BL',
                      style: pw.TextStyle(
                        fontSize: 15,
                        fontWeight: pw.FontWeight.bold,
                        color: black,
                      ),
                    ),
                  ),
                  pw.Expanded(
                    child: pw.Column(
                      children: [
                        pw.Text(
                          companyName,
                          style: pw.TextStyle(
                            fontSize: 15.5,
                            fontWeight: pw.FontWeight.bold,
                            color: black,
                            letterSpacing: 0.4,
                          ),
                        ),
                        pw.SizedBox(height: 1.5),
                        pw.Text(
                          address,
                          style: const pw.TextStyle(fontSize: 8, color: black),
                        ),
                        pw.Text(
                          'GOODS DISPATCH MEMO (MANIFEST)',
                          style: tinyStyle,
                        ),
                      ],
                    ),
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text('GSTIN: $gstin', style: boldText),
                      if (phone.isNotEmpty)
                        pw.Text(phone, style: normText),
                    ],
                  ),
                ],
              ),
            ),

            // 2. 3-Column Dispatch Meta Strip (attached flush beneath header)
            pw.Container(
              decoration: const pw.BoxDecoration(
                border: pw.Border(
                  left: pw.BorderSide(color: black, width: outerLine),
                  right: pw.BorderSide(color: black, width: outerLine),
                  bottom: pw.BorderSide(color: black, width: outerLine),
                ),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Expanded(
                    flex: 36,
                    child: pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text('Lorry No: $vehicleNo', style: boldText),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            'Owner: $ownerName${ownerPhone.isNotEmpty ? ' ($ownerPhone)' : ''}',
                            style: normText,
                            maxLines: 1,
                          ),
                          pw.SizedBox(height: 1.5),
                          pw.Text(
                            'Driver: $driverName${driverPhone.isNotEmpty ? ' ($driverPhone)' : ''}',
                            style: normText,
                            maxLines: 1,
                          ),
                        ],
                      ),
                    ),
                  ),
                  pw.Container(width: thinLine, height: 48, color: black),
                  pw.Expanded(
                    flex: 34,
                    child: pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.center,
                        children: [
                          pw.Text('TO', style: labelStyle),
                          pw.SizedBox(height: 1),
                          pw.Text(
                            (gdm['toName'] ?? 'AS PER BILLS')
                                .toString()
                                .toUpperCase(),
                            style: pw.TextStyle(
                              fontSize: 10.5,
                              fontWeight: pw.FontWeight.bold,
                              color: black,
                            ),
                            textAlign: pw.TextAlign.center,
                            maxLines: 1,
                          ),
                          pw.SizedBox(height: 1.5),
                          pw.Text(
                            'DELIVERY AT ${(gdm['deliveryAt'] ?? gdm['destination'] ?? 'N/A').toString().toUpperCase()}',
                            style: boldText,
                            textAlign: pw.TextAlign.center,
                            maxLines: 1,
                          ),
                        ],
                      ),
                    ),
                  ),
                  pw.Container(width: thinLine, height: 48, color: black),
                  pw.Expanded(
                    flex: 30,
                    child: pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.end,
                        children: [
                          pw.Text(
                            'GDM No: ${gdmNo.isNotEmpty ? gdmNo : '-'}',
                            style: boldText,
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text('Date: $formattedDate', style: normText),
                          if (cewbNo.isNotEmpty) ...[
                            pw.SizedBox(height: 1.5),
                            pw.Text(
                              'CEWB: $cewbNo',
                              style: tinyStyle,
                              maxLines: 1,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            pw.SizedBox(height: 6),

            // 3. Multi-Page 8-Column Split Table (direct child of MultiPage so it paginates cleanly)
            pw.Table(
              border: const pw.TableBorder(
                left: pw.BorderSide(color: black, width: outerLine),
                right: pw.BorderSide(color: black, width: outerLine),
                top: pw.BorderSide(color: black, width: outerLine),
                bottom: pw.BorderSide(color: black, width: outerLine),
                horizontalInside: pw.BorderSide(color: PdfColors.grey500, width: 0.35),
                verticalInside: pw.BorderSide(color: black, width: thinLine),
              ),
              columnWidths: const {
                0: pw.FixedColumnWidth(32),
                1: pw.FixedColumnWidth(68),
                2: pw.FlexColumnWidth(2.6),
                3: pw.FlexColumnWidth(2.8),
                4: pw.FixedColumnWidth(32),
                5: pw.FixedColumnWidth(32),
                6: pw.FixedColumnWidth(36),
                7: pw.FixedColumnWidth(60),
              },
              children: tableRows,
            ),

            pw.SizedBox(height: 24),

            // 4. Signatures
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Container(width: 140, height: 0.5, color: black),
                    pw.SizedBox(height: 3),
                    pw.Text('Driver Signature', style: boldText),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Container(width: 160, height: 0.5, color: black),
                    pw.SizedBox(height: 3),
                    pw.Text('For $companyName', style: boldText),
                  ],
                ),
              ],
            ),
          ];
        },
      ),
    );
  }

  static pw.Widget _gdmHeaderCell(
    String text, {
    pw.TextAlign align = pw.TextAlign.left,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 4.5, horizontal: 3.5),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontSize: 7.8,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.black,
        ),
        textAlign: align,
      ),
    );
  }

  static pw.Widget _gdmCell(
    String text,
    pw.TextStyle style, {
    pw.TextAlign align = pw.TextAlign.left,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 3.5),
      child: pw.Text(
        text,
        style: style,
        textAlign: align,
      ),
    );
  }

  /// Official NIC Consolidated E-Way Bill (Form GST EWB-02) with QR Code
  /// 100% monochrome black, minimal-ink hairline design using true MultiPage pagination
  /// so multi-line addresses & 12–15 digit EWBs never overflow or crash.
  static void _addOfficialCewbPages(pw.Document pdf, Map<String, dynamic> gdm) {
    final gcs = gdm['gcs'] as List? ?? [];
    final firstGc = gcs.isNotEmpty ? gcs.first as Map<String, dynamic> : {};
    final firstGcNo = (firstGc['gcNumber'] ?? '').toString().toUpperCase();
    final gdmNo = (gdm['gdmNumber'] ?? '').toString().toUpperCase();
    final isBell = firstGcNo.startsWith('BELL') || gdmNo.startsWith('BELL');
    final isBng = firstGcNo.startsWith('AP_BNG') ||
        firstGcNo.startsWith('APB') ||
        gdmNo.contains('BNG') ||
        (gdm['branch']?.toString().toUpperCase().contains('BNG') ?? false);
    final rawFrom = (gdm['fromLocation'] ?? gdm['fromPlace'] ?? '').toString().trim();
    final fromPlace = rawFrom.isNotEmpty
        ? rawFrom.toUpperCase()
        : (isBng ? 'BENGALURU-KARNATAKA' : 'SIVAKASI-TAMIL NADU');

    final transporterGstin = firstGc['ewbRawData']?['transporterId']?.toString() ??
        (isBell ? '33AGKPK2374D1ZN' : '33AADHP9192F1Z0');
    final cewbNo = (gdm['cewbNumber'] ?? '').toString().trim();
    final formattedDate = _formatDdMmYyyy(gdm['date']);
    final vehicleNo =
        (gdm['vehicle']?['vehicleNumber'] ?? gdm['vehicleNumber'] ?? '-')
            .toString()
            .toUpperCase();

    const black = PdfColors.black;
    const labelGrey = PdfColors.grey700;
    const double outerLine = 0.7;
    const double thinLine = 0.4;

    const labelStyle = pw.TextStyle(fontSize: 8, color: labelGrey);
    final boldValStyle = pw.TextStyle(
      fontSize: 8.5,
      fontWeight: pw.FontWeight.bold,
      color: black,
    );
    const cellStyle = pw.TextStyle(fontSize: 7.4, color: black);
    const tinyStyle = pw.TextStyle(fontSize: 7.2, color: labelGrey);

    final List<pw.TableRow> itemTableRows = [
      pw.TableRow(
        repeat: true,
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(color: black, width: outerLine),
          ),
        ),
        children: [
          _gdmHeaderCell('S.No.', align: pw.TextAlign.center),
          _gdmHeaderCell('E-WayBill No. & Date'),
          _gdmHeaderCell('E-WayBill By'),
          _gdmHeaderCell('Document No. & Date'),
          _gdmHeaderCell('Value', align: pw.TextAlign.right),
          _gdmHeaderCell('To'),
          _gdmHeaderCell('Valid Till', align: pw.TextAlign.center),
        ],
      ),
    ];

    if (gcs.isEmpty) {
      itemTableRows.add(
        pw.TableRow(
          children: [
            _gdmCell('-', cellStyle, align: pw.TextAlign.center),
            _gdmCell('No Consignments Attached', cellStyle),
            _gdmCell('-', cellStyle),
            _gdmCell('-', cellStyle),
            _gdmCell('-', cellStyle, align: pw.TextAlign.right),
            _gdmCell('-', cellStyle),
            _gdmCell('-', cellStyle, align: pw.TextAlign.center),
          ],
        ),
      );
    } else {
      for (int i = 0; i < gcs.length; i++) {
        final gc = gcs[i] as Map<String, dynamic>;
        final rawEwb = gc['ewbRawData'] as Map<String, dynamic>? ?? {};
        final ewbNo = (gc['ewbNumber'] ?? gc['privateMark'] ?? '-').toString();
        final ewbDate = _formatDdMmYyyy(rawEwb['ewayBillDate'] ?? gc['date']);
        final ewbBy =
            (rawEwb['genGstin'] ?? gc['consignor']?['gstin'] ?? '-').toString();
        final docNo = (gc['invoiceNumber'] ?? gc['gcNumber'] ?? '-').toString();
        final docDate = _formatDdMmYyyy(gc['invoiceDate'] ?? gc['date']);
        final validTill = _formatDdMmYyyy(rawEwb['validUpto']);

        final cnee = gc['consignee'] as Map<String, dynamic>? ?? {};
        final toPlace = [cnee['city'], cnee['state']]
            .where((e) => e != null && e.toString().trim().isNotEmpty)
            .join(' - ')
            .toUpperCase();
        final toPin = (cnee['pincode'] ?? '').toString();
        final toCol = toPlace.isNotEmpty
            ? (toPin.isNotEmpty ? '$toPlace\n$toPin' : toPlace)
            : '-';

        final invVal = double.tryParse(gc['invoiceValue']?.toString() ?? '');
        itemTableRows.add(
          pw.TableRow(
            children: [
              _gdmCell('${i + 1}', cellStyle, align: pw.TextAlign.center),
              _gdmCell('$ewbNo\n$ewbDate', cellStyle),
              _gdmCell(ewbBy, cellStyle),
              _gdmCell('$docNo\n$docDate', cellStyle),
              _gdmCell(
                invVal != null ? invVal.toStringAsFixed(2) : '-',
                cellStyle,
                align: pw.TextAlign.right,
              ),
              _gdmCell(toCol, cellStyle),
              _gdmCell(validTill, cellStyle, align: pw.TextAlign.center),
            ],
          ),
        );
      }
    }

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(20, 20, 20, 20),
        header: (pw.Context context) {
          if (context.pageNumber > 1) {
            return pw.Container(
              margin: const pw.EdgeInsets.only(bottom: 6),
              padding: const pw.EdgeInsets.only(bottom: 4),
              decoration: const pw.BoxDecoration(
                border: pw.Border(
                  bottom: pw.BorderSide(color: black, width: thinLine),
                ),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'CONSOLIDATED E-WAY BILL (FORM GST EWB-02) - Cont.',
                    style: boldValStyle,
                  ),
                  pw.Text(
                    'CEWB: ${cewbNo.isNotEmpty ? cewbNo : 'PENDING'}  |  Vehicle: $vehicleNo',
                    style: tinyStyle,
                  ),
                ],
              ),
            );
          }
          return pw.SizedBox();
        },
        footer: (pw.Context context) {
          return pw.Container(
            margin: const pw.EdgeInsets.only(top: 6),
            padding: const pw.EdgeInsets.only(top: 4),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(color: black, width: thinLine),
              ),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'CEWB: ${cewbNo.isNotEmpty ? cewbNo : 'PENDING'}  |  Vehicle: $vehicleNo  |  Total EWBs: ${gcs.length}',
                  style: tinyStyle,
                ),
                pw.Text(
                  'Page ${context.pageNumber} of ${context.pagesCount}',
                  style: tinyStyle,
                ),
              ],
            ),
          );
        },
        build: (pw.Context context) {
          return [
            // Outlined Monochrome Title Bar (zero grey fill)
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 6),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: black, width: outerLine),
              ),
              alignment: pw.Alignment.center,
              child: pw.Text(
                'CONSOLIDATED E-WAY BILL (FORM GST EWB-02)',
                style: pw.TextStyle(
                  fontSize: 12,
                  fontWeight: pw.FontWeight.bold,
                  color: black,
                  letterSpacing: 0.3,
                ),
              ),
            ),
            pw.SizedBox(height: 10),
            pw.Text(
              '1. Consolidated E-Way Bill Details',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: black,
              ),
            ),
            pw.SizedBox(height: 5),
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.SizedBox(
                  width: 425,
                  child: pw.Table(
                    border: pw.TableBorder.all(color: black, width: thinLine),
                    columnWidths: const {
                      0: pw.FixedColumnWidth(155),
                      1: pw.FixedColumnWidth(270),
                    },
                    children: [
                      _cewbMetaRow(
                        'Consolidated E-Way Bill No',
                        cewbNo.isNotEmpty ? cewbNo : 'PENDING',
                        labelStyle,
                        boldValStyle,
                      ),
                      _cewbMetaRow('Date', formattedDate, labelStyle, boldValStyle),
                      _cewbMetaRow(
                        'Transporter ID',
                        transporterGstin,
                        labelStyle,
                        boldValStyle,
                      ),
                      _cewbMetaRow('Vehicle No', vehicleNo, labelStyle, boldValStyle),
                      _cewbMetaRow('From', fromPlace, labelStyle, boldValStyle),
                      _cewbMetaRow('Mode', 'Road', labelStyle, boldValStyle),
                    ],
                  ),
                ),
                pw.SizedBox(width: 14),
                pw.Container(
                  width: 116,
                  height: 112,
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: black, width: thinLine),
                  ),
                  alignment: pw.Alignment.center,
                  child: cewbNo.isNotEmpty
                      ? pw.BarcodeWidget(
                          barcode: pw.Barcode.qrCode(),
                          data: cewbNo,
                          width: 92,
                          height: 92,
                        )
                      : pw.Text(
                          'PENDING\nCEWB QR',
                          textAlign: pw.TextAlign.center,
                          style: tinyStyle,
                        ),
                ),
              ],
            ),
            pw.SizedBox(height: 12),
            pw.Text(
              '2. Item Details',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: black,
              ),
            ),
            pw.SizedBox(height: 5),
            pw.Table(
              border: pw.TableBorder.all(color: black, width: thinLine),
              columnWidths: const {
                0: pw.FixedColumnWidth(30),
                1: pw.FixedColumnWidth(88),
                2: pw.FixedColumnWidth(84),
                3: pw.FlexColumnWidth(1.5),
                4: pw.FixedColumnWidth(58),
                5: pw.FlexColumnWidth(1.8),
                6: pw.FixedColumnWidth(56),
              },
              children: itemTableRows,
            ),
          ];
        },
      ),
    );
  }

  static pw.TableRow _cewbMetaRow(
    String label,
    String value,
    pw.TextStyle labelStyle,
    pw.TextStyle valueStyle,
  ) {
    return pw.TableRow(
      children: [
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: pw.Text(label, style: labelStyle),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: pw.Text(value, style: valueStyle),
        ),
      ],
    );
  }

  /// Official Monochrome Form GST EWB-01 PDF with scannable NIC QR Code & 1D Barcode
  static Future<Uint8List> generateEwb01Pdf(Map<String, dynamic> ewbData) async {
    final raw = (ewbData['rawData'] is Map)
        ? Map<String, dynamic>.from(ewbData['rawData'] as Map)
        : Map<String, dynamic>.from(ewbData);

    String pick(List<String> keys, [String fallback = '-']) {
      for (final k in keys) {
        final v = raw[k] ?? ewbData[k];
        if (v != null && v.toString().trim().isNotEmpty) {
          return v.toString().trim();
        }
      }
      return fallback;
    }

    String cleanAscii(String s) =>
        s.replaceAll(RegExp(r'[^\x20-\x7E]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

    final ewbNo = cleanAscii(pick(['ewbNo', 'ewayBillNo'], ''));
    final ewbDate = cleanAscii(pick(['ewayBillDate', 'ewbDate'], ''));
    final genGstin = cleanAscii(pick(['userGstin', 'genGstin', 'fromGstin'], ''));
    final validUpto = cleanAscii(pick(['validUpto'], '-'));
    final docNo = cleanAscii(pick(['docNo', 'documentNo'], '-'));
    final docDate = cleanAscii(pick(['docDate', 'documentDate'], '-'));
    final totInvValue = cleanAscii(pick(['totInvValue', 'totalValue'], '0'));
    final transDist = cleanAscii(pick(['actualDist', 'transDistance'], '-'));
    final transporterId = cleanAscii(pick(['transporterId'], '-'));
    final transporterName = cleanAscii(pick(['transporterName'], '-'));

    final fromGstin = cleanAscii(pick(['fromGstin'], '-'));
    final fromName = cleanAscii(pick(['fromTrdName', 'fromTradeName'], '-'));
    final fromAddr = cleanAscii([
      pick(['fromAddr1', 'fromAddress1'], ''),
      pick(['fromAddr2', 'fromAddress2'], ''),
      pick(['fromPlace'], ''),
      pick(['fromPincode'], ''),
    ].where((s) => s.isNotEmpty).join(', '));

    final toGstin = cleanAscii(pick(['toGstin'], '-'));
    final toName = cleanAscii(pick(['toTrdName', 'toTradeName'], '-'));
    final toAddr = cleanAscii([
      pick(['toAddr1', 'toAddress1'], ''),
      pick(['toAddr2', 'toAddress2'], ''),
      pick(['toPlace'], ''),
      pick(['toPincode'], ''),
    ].where((s) => s.isNotEmpty).join(', '));

    // Official NIC EWB-01 QR format: <ewbNo>/<genGstin>/<ewayBillDate>
    final qrPayload = [ewbNo, genGstin, ewbDate].where((s) => s.isNotEmpty).join('/');

    final itemsRaw = (raw['itemList'] is List)
        ? (raw['itemList'] as List)
        : (ewbData['itemList'] is List ? ewbData['itemList'] as List : const []);

    final vehRaw = (raw['VehiclListDetails'] is List)
        ? (raw['VehiclListDetails'] as List)
        : const [];

    const black = PdfColors.black;
    const grey = PdfColors.grey700;
    const thinLine = 0.6;
    const thickLine = 1.1;

    const labelStyle = pw.TextStyle(fontSize: 8, color: grey);
    const valStyle = pw.TextStyle(fontSize: 8.5, color: black);
    final boldStyle = pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: black);
    final secStyle = pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: black);

    final doc = pw.Document();

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(26),
        build: (context) => [
          // Header with NIC QR
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'e-Way Bill',
                      style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: black),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      'FORM GST EWB-01  |  (See Rule 138)',
                      style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: grey),
                    ),
                    pw.SizedBox(height: 10),
                    pw.Table(
                      border: pw.TableBorder.all(color: black, width: thinLine),
                      columnWidths: const {
                        0: pw.FixedColumnWidth(115),
                        1: pw.FlexColumnWidth(),
                      },
                      children: [
                        _cewbMetaRow('e-Way Bill No.', ewbNo.isEmpty ? '-' : ewbNo, labelStyle, boldStyle),
                        _cewbMetaRow('Generated Date', ewbDate.isEmpty ? '-' : ewbDate, labelStyle, valStyle),
                        _cewbMetaRow('Generated By', genGstin.isEmpty ? '-' : genGstin, labelStyle, valStyle),
                        _cewbMetaRow('Valid Upto', validUpto, labelStyle, boldStyle),
                      ],
                    ),
                  ],
                ),
              ),
              pw.SizedBox(width: 14),
              pw.Container(
                width: 112,
                padding: const pw.EdgeInsets.all(6),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: black, width: thinLine),
                ),
                child: pw.Column(
                  children: [
                    if (qrPayload.isNotEmpty)
                      pw.BarcodeWidget(
                        barcode: pw.Barcode.qrCode(),
                        data: qrPayload,
                        width: 92,
                        height: 92,
                      )
                    else
                      pw.SizedBox(height: 92),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      'NIC EWB QR',
                      style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold, color: grey),
                    ),
                  ],
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 12),

          // PART - A
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(color: black, width: thickLine),
                bottom: pw.BorderSide(color: black, width: thinLine),
              ),
            ),
            child: pw.Text('PART - A  (Consignment & Invoice Details)', style: secStyle),
          ),
          pw.Table(
            border: pw.TableBorder.all(color: black, width: thinLine),
            columnWidths: const {
              0: pw.FlexColumnWidth(1),
              1: pw.FlexColumnWidth(1),
            },
            children: [
              pw.TableRow(
                children: [
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(6),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('FROM (CONSIGNOR / SUPPLIER)', style: labelStyle),
                        pw.SizedBox(height: 2),
                        pw.Text(fromName, style: boldStyle),
                        pw.Text('GSTIN: $fromGstin', style: valStyle),
                        if (fromAddr.isNotEmpty) pw.Text(fromAddr, style: valStyle),
                      ],
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(6),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('TO (CONSIGNEE / RECIPIENT)', style: labelStyle),
                        pw.SizedBox(height: 2),
                        pw.Text(toName, style: boldStyle),
                        pw.Text('GSTIN: $toGstin', style: valStyle),
                        if (toAddr.isNotEmpty) pw.Text(toAddr, style: valStyle),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          pw.Table(
            border: pw.TableBorder.all(color: black, width: thinLine),
            columnWidths: const {
              0: pw.FlexColumnWidth(1.2),
              1: pw.FlexColumnWidth(1),
              2: pw.FlexColumnWidth(1.1),
              3: pw.FlexColumnWidth(0.9),
            },
            children: [
              pw.TableRow(
                children: [
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(5),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('Document No.', style: labelStyle),
                        pw.Text(docNo, style: boldStyle),
                      ],
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(5),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('Document Date', style: labelStyle),
                        pw.Text(docDate, style: boldStyle),
                      ],
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(5),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('Total Invoice Value', style: labelStyle),
                        pw.Text('Rs. $totInvValue', style: boldStyle),
                      ],
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(5),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('Approx Distance', style: labelStyle),
                        pw.Text('$transDist KM', style: boldStyle),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 8),

          // Goods / HSN Table
          pw.Text('Goods Details', style: secStyle),
          pw.SizedBox(height: 4),
          pw.Table(
            border: pw.TableBorder.all(color: black, width: thinLine),
            columnWidths: const {
              0: pw.FixedColumnWidth(64),
              1: pw.FlexColumnWidth(2.2),
              2: pw.FixedColumnWidth(72),
              3: pw.FixedColumnWidth(84),
            },
            children: [
              pw.TableRow(
                children: [
                  pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('HSN Code', style: boldStyle)),
                  pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('Product Name & Description', style: boldStyle)),
                  pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('Quantity', style: boldStyle)),
                  pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('Taxable Amt', style: boldStyle)),
                ],
              ),
              if (itemsRaw.isEmpty)
                pw.TableRow(
                  children: [
                    pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('-', style: valStyle)),
                    pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('As per Tax Invoice', style: valStyle)),
                    pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('-', style: valStyle)),
                    pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('Rs. $totInvValue', style: valStyle)),
                  ],
                )
              else
                ...itemsRaw.map((item) {
                  final m = item is Map ? item : const {};
                  final hsn = cleanAscii('${m['hsnCode'] ?? '-'}');
                  final name = cleanAscii('${m['productName'] ?? m['productDesc'] ?? '-'}');
                  final qty = cleanAscii('${m['quantity'] ?? '-'} ${m['qtyUnit'] ?? ''}');
                  final amt = cleanAscii('${m['taxableAmount'] ?? '-'}');
                  return pw.TableRow(
                    children: [
                      pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text(hsn, style: valStyle)),
                      pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text(name, style: valStyle)),
                      pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text(qty, style: valStyle)),
                      pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('Rs. $amt', style: valStyle)),
                    ],
                  );
                }),
            ],
          ),
          pw.SizedBox(height: 10),

          // Transportation Details & Part-B
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(color: black, width: thickLine),
                bottom: pw.BorderSide(color: black, width: thinLine),
              ),
            ),
            child: pw.Text('PART - B  (Transportation & Vehicle Details)', style: secStyle),
          ),
          pw.Table(
            border: pw.TableBorder.all(color: black, width: thinLine),
            columnWidths: const {
              0: pw.FixedColumnWidth(115),
              1: pw.FlexColumnWidth(),
            },
            children: [
              _cewbMetaRow('Transporter ID', transporterId, labelStyle, boldStyle),
              _cewbMetaRow('Transporter Name', transporterName, labelStyle, valStyle),
            ],
          ),
          pw.SizedBox(height: 4),
          pw.Table(
            border: pw.TableBorder.all(color: black, width: thinLine),
            columnWidths: const {
              0: pw.FixedColumnWidth(50),
              1: pw.FlexColumnWidth(1.2),
              2: pw.FlexColumnWidth(1.2),
              3: pw.FlexColumnWidth(1.2),
              4: pw.FlexColumnWidth(1.2),
            },
            children: [
              pw.TableRow(
                children: [
                  pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('Mode', style: boldStyle)),
                  pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('Vehicle / Trans Doc', style: boldStyle)),
                  pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('From Place', style: boldStyle)),
                  pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('Entered Date', style: boldStyle)),
                  pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('Entered By', style: boldStyle)),
                ],
              ),
              if (vehRaw.isEmpty)
                pw.TableRow(
                  children: [
                    pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('Road', style: valStyle)),
                    pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('Pending Part-B', style: valStyle)),
                    pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('-', style: valStyle)),
                    pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('-', style: valStyle)),
                    pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text('-', style: valStyle)),
                  ],
                )
              else
                ...vehRaw.map((v) {
                  final m = v is Map ? v : const {};
                  final mode = m['transMode']?.toString() == '1' ? 'Road' : cleanAscii('${m['transMode'] ?? 'Road'}');
                  final veh = cleanAscii('${m['vehicleNo'] ?? '-'}');
                  final fromP = cleanAscii('${m['fromPlace'] ?? '-'}');
                  final entDt = cleanAscii('${m['enteredDate'] ?? '-'}');
                  final entBy = cleanAscii('${m['userGSTINTransin'] ?? '-'}');
                  return pw.TableRow(
                    children: [
                      pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text(mode, style: valStyle)),
                      pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text(veh, style: boldStyle)),
                      pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text(fromP, style: valStyle)),
                      pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text(entDt, style: valStyle)),
                      pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Text(entBy, style: valStyle)),
                    ],
                  );
                }),
            ],
          ),
          pw.SizedBox(height: 18),

          // Bottom 1D Barcode of EWB No
          if (ewbNo.isNotEmpty)
            pw.Center(
              child: pw.Column(
                children: [
                  pw.BarcodeWidget(
                    barcode: pw.Barcode.code128(),
                    data: ewbNo,
                    width: 240,
                    height: 44,
                    drawText: true,
                    textStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: black),
                  ),
                  pw.SizedBox(height: 6),
                  pw.Text(
                    'Generated via Transport ERP  |  NIC Verified QR Payload: $qrPayload',
                    style: const pw.TextStyle(fontSize: 7, color: grey),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    return doc.save();
  }
}
