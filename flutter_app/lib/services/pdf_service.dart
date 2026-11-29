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

  /// Generates Multi-Copy GC PDF in A5 Landscape (210mm x 148mm), 100% monochrome black
  /// with hairline borders and zero background fills for minimal ink usage.
  /// - LORRY COPY: Full numeric Freight, Statistical, Unloading, Advance, Balance & Rupees in words.
  /// - CONSIGNOR COPY & CONSIGNEE COPY: Freight figures masked as 'FIXED'.
  static Future<Uint8List> generateGcPdf(
    List<Map<String, dynamic>> gcs,
    List<String> copies,
  ) async {
    final pdf = pw.Document();

    const black = PdfColors.black;
    const labelGrey = PdfColors.grey700;
    const double outerLine = 0.7;
    const double thinLine = 0.4;

    const labelStyle = pw.TextStyle(fontSize: 7.2, color: labelGrey);
    final valueStyle = pw.TextStyle(
      fontSize: 8.5,
      fontWeight: pw.FontWeight.bold,
      color: black,
    );
    const normStyle = pw.TextStyle(fontSize: 8, color: black);
    const tinyStyle = pw.TextStyle(fontSize: 6.8, color: labelGrey);

    for (final gc in gcs) {
      final gcNo = (gc['gcNumber'] ?? '').toString().trim();
      final isAp = gcNo.toUpperCase().startsWith('AP');
      final isBng = gcNo.toUpperCase().startsWith('AP_BNG') ||
          gcNo.toUpperCase().startsWith('APB') ||
          (gc['branch']?.toString().toUpperCase().contains('BNG') ?? false);

      final companyName =
          isAp ? 'A.P. ROADLINES' : 'THE BELL LORRY AGENCIES';
      const companyAddress = '359, THIRUTHANGAL ROAD, SIVAKASI - 626123';
      final companyGstin =
          isAp ? '33AADHP9192F1Z0' : '33AGKPK2374D1ZN';
      final companyPhone = isAp ? '' : ' | PH: 04562-221253';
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
      final vehicleMap = gc['vehicle'] as Map<String, dynamic>? ?? {};
      final vehicleNo = (vehicleMap['vehicleNumber'] ?? gc['vehicleNo'] ?? '')
          .toString()
          .trim()
          .toUpperCase();
      final ewbNo = (gc['ewbNumber'] ?? '').toString().trim();
      final pvtMark = (gc['privateMark'] ?? '').toString().trim().toUpperCase();
      final invNo = (gc['invoiceNumber'] ?? '-').toString().trim();
      final invValRaw = double.tryParse(gc['invoiceValue']?.toString() ?? '');
      final invValStr = invValRaw != null && invValRaw > 0
          ? 'Rs. ${invValRaw.toStringAsFixed(0)}'
          : '-';
      final destCity = (cnee['city'] ?? gc['destination'] ?? '-')
          .toString()
          .trim()
          .toUpperCase();
      final goodsList = (gc['goods'] as List? ?? []);

      for (final rawCopyType in copies) {
        final normalizedCopy = rawCopyType.trim().toUpperCase();
        final isLorryCopy =
            normalizedCopy == 'LORRY COPY' || normalizedCopy == 'DRIVER';
        final displayCopyLabel = isLorryCopy
            ? 'LORRY COPY'
            : (normalizedCopy.endsWith('COPY')
                ? normalizedCopy
                : '$normalizedCopy COPY');

        pdf.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a5.landscape,
            margin: const pw.EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            build: (pw.Context context) {
              return pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  // 1. Top borderless strip (minimal ink: outlined copy label, no fill)
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      pw.Text(
                        'AT OWNER\'S RISK  |  Subject to Sivakasi Jurisdiction',
                        style: tinyStyle,
                      ),
                      pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 1.5,
                        ),
                        decoration: pw.BoxDecoration(
                          border: pw.Border.all(color: black, width: 0.6),
                        ),
                        child: pw.Text(
                          displayCopyLabel,
                          style: pw.TextStyle(
                            fontSize: 7.5,
                            fontWeight: pw.FontWeight.bold,
                            color: black,
                          ),
                        ),
                      ),
                    ],
                  ),
                  pw.SizedBox(height: 3),

                  // 2. Main A5 Outer Frame
                  pw.Expanded(
                    child: pw.Container(
                      decoration: pw.BoxDecoration(
                        border: pw.Border.all(color: black, width: outerLine),
                      ),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                        children: [
                          // 2A. Company Header + GC No / Date Box
                          pw.Container(
                            decoration: const pw.BoxDecoration(
                              border: pw.Border(
                                bottom: pw.BorderSide(
                                  color: black,
                                  width: thinLine,
                                ),
                              ),
                            ),
                            child: pw.Row(
                              crossAxisAlignment: pw.CrossAxisAlignment.center,
                              children: [
                                pw.Expanded(
                                  child: pw.Padding(
                                    padding: const pw.EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 5,
                                    ),
                                    child: pw.Column(
                                      crossAxisAlignment:
                                          pw.CrossAxisAlignment.center,
                                      children: [
                                        pw.Text(
                                          companyName,
                                          style: pw.TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: pw.FontWeight.bold,
                                            color: black,
                                            letterSpacing: 0.4,
                                          ),
                                        ),
                                        pw.SizedBox(height: 1.5),
                                        pw.Text(
                                          '$companyAddress$companyPhone',
                                          style: const pw.TextStyle(
                                            fontSize: 7.5,
                                            color: black,
                                          ),
                                        ),
                                        pw.Text(
                                          'GSTIN: $companyGstin',
                                          style: pw.TextStyle(
                                            fontSize: 7.5,
                                            fontWeight: pw.FontWeight.bold,
                                            color: black,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                pw.Container(
                                  width: 152,
                                  decoration: const pw.BoxDecoration(
                                    border: pw.Border(
                                      left: pw.BorderSide(
                                        color: black,
                                        width: thinLine,
                                      ),
                                    ),
                                  ),
                                  padding: const pw.EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 4,
                                  ),
                                  child: pw.Column(
                                    crossAxisAlignment:
                                        pw.CrossAxisAlignment.stretch,
                                    children: [
                                      _kvRow(
                                        'G.C. No:',
                                        gcNo.isNotEmpty ? gcNo : '-',
                                        labelStyle,
                                        pw.TextStyle(
                                          fontSize: 10,
                                          fontWeight: pw.FontWeight.bold,
                                          color: black,
                                        ),
                                      ),
                                      pw.SizedBox(height: 2),
                                      _kvRow(
                                        'Date:',
                                        _formatDdMmYyyy(gc['date']),
                                        labelStyle,
                                        valueStyle,
                                      ),
                                      pw.SizedBox(height: 2),
                                      _kvRow(
                                        'Terms:',
                                        freightType,
                                        labelStyle,
                                        valueStyle,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // 2B. 4-Column Route / Invoice / EWB Strip
                          pw.Container(
                            decoration: const pw.BoxDecoration(
                              border: pw.Border(
                                bottom: pw.BorderSide(
                                  color: black,
                                  width: thinLine,
                                ),
                              ),
                            ),
                            child: pw.Row(
                              children: [
                                _metaCell('From', originCity, labelStyle, valueStyle, hasRightBorder: true, flex: 2),
                                _metaCell('To', destCity, labelStyle, valueStyle, hasRightBorder: true, flex: 2),
                                _metaCell('Invoice No / Value', '$invNo  ($invValStr)', labelStyle, valueStyle, hasRightBorder: true, flex: 3),
                                _metaCell(
                                  'E-Way Bill / Pvt Mark',
                                  [
                                    if (ewbNo.isNotEmpty) ewbNo,
                                    if (pvtMark.isNotEmpty) 'PM: $pvtMark',
                                  ].isEmpty
                                      ? '-'
                                      : [
                                          if (ewbNo.isNotEmpty) ewbNo,
                                          if (pvtMark.isNotEmpty) 'PM: $pvtMark',
                                        ].join(' | '),
                                  labelStyle,
                                  valueStyle,
                                  hasRightBorder: false,
                                  flex: 3,
                                ),
                              ],
                            ),
                          ),

                          // 2C. Consignor & Consignee 50/50 Row
                          pw.Container(
                            decoration: const pw.BoxDecoration(
                              border: pw.Border(
                                bottom: pw.BorderSide(
                                  color: black,
                                  width: thinLine,
                                ),
                              ),
                            ),
                            child: pw.Row(
                              crossAxisAlignment: pw.CrossAxisAlignment.start,
                              children: [
                                pw.Expanded(
                                  child: pw.Padding(
                                    padding: const pw.EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 4,
                                    ),
                                    child: pw.Column(
                                      crossAxisAlignment:
                                          pw.CrossAxisAlignment.start,
                                      children: [
                                        pw.Text('CONSIGNOR:', style: labelStyle),
                                        pw.SizedBox(height: 1),
                                        pw.Text(
                                          '${cnor['name'] ?? gc['consignorName'] ?? '-'}'
                                              .toUpperCase(),
                                          style: valueStyle,
                                          maxLines: 1,
                                        ),
                                        if ((cnor['address'] ?? '')
                                            .toString()
                                            .trim()
                                            .isNotEmpty)
                                          pw.Text(
                                            '${cnor['address']}'.toUpperCase(),
                                            style: tinyStyle,
                                            maxLines: 1,
                                          ),
                                        pw.Text(
                                          '${(cnor['city'] ?? originCity).toString().toUpperCase()}  |  GSTIN: ${cnor['gstin'] ?? 'URP'}',
                                          style: const pw.TextStyle(
                                            fontSize: 7.2,
                                            color: black,
                                          ),
                                          maxLines: 1,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                pw.Container(
                                  width: thinLine,
                                  height: 44,
                                  color: black,
                                ),
                                pw.Expanded(
                                  child: pw.Padding(
                                    padding: const pw.EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 4,
                                    ),
                                    child: pw.Column(
                                      crossAxisAlignment:
                                          pw.CrossAxisAlignment.start,
                                      children: [
                                        pw.Text('CONSIGNEE:', style: labelStyle),
                                        pw.SizedBox(height: 1),
                                        pw.Text(
                                          '${cnee['name'] ?? gc['consigneeName'] ?? '-'}'
                                              .toUpperCase(),
                                          style: valueStyle,
                                          maxLines: 1,
                                        ),
                                        if ((cnee['address'] ?? '')
                                            .toString()
                                            .trim()
                                            .isNotEmpty)
                                          pw.Text(
                                            '${cnee['address']}'.toUpperCase(),
                                            style: tinyStyle,
                                            maxLines: 1,
                                          ),
                                        pw.Text(
                                          '$destCity  |  GSTIN: ${cnee['gstin'] ?? 'URP'}',
                                          style: const pw.TextStyle(
                                            fontSize: 7.2,
                                            color: black,
                                          ),
                                          maxLines: 1,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // 2D. Main Body: Left Goods (58%) | Right Freight Summary (42%)
                          pw.Expanded(
                            child: pw.Row(
                              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                              children: [
                                // Left: Goods Table + Rupees in Words
                                pw.Expanded(
                                  flex: 58,
                                  child: pw.Column(
                                    crossAxisAlignment:
                                        pw.CrossAxisAlignment.stretch,
                                    children: [
                                      // Goods Table Header (no fill)
                                      pw.Container(
                                        decoration: const pw.BoxDecoration(
                                          border: pw.Border(
                                            bottom: pw.BorderSide(
                                              color: black,
                                              width: thinLine,
                                            ),
                                          ),
                                        ),
                                        padding: const pw.EdgeInsets.symmetric(
                                          vertical: 3,
                                          horizontal: 5,
                                        ),
                                        child: pw.Row(
                                          children: [
                                            pw.SizedBox(
                                              width: 42,
                                              child: pw.Text(
                                                'QTY',
                                                style: labelStyle,
                                                textAlign: pw.TextAlign.center,
                                              ),
                                            ),
                                            pw.Expanded(
                                              child: pw.Text(
                                                'PACKING & DESCRIPTION',
                                                style: labelStyle,
                                              ),
                                            ),
                                            pw.SizedBox(
                                              width: 46,
                                              child: pw.Text(
                                                'WEIGHT',
                                                style: labelStyle,
                                                textAlign: pw.TextAlign.right,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),

                                      // Goods Rows
                                      pw.Expanded(
                                        child: pw.Padding(
                                          padding: const pw.EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 3,
                                          ),
                                          child: pw.Column(
                                            crossAxisAlignment:
                                                pw.CrossAxisAlignment.stretch,
                                            children: goodsList.isEmpty
                                                ? [
                                                    pw.Text(
                                                      '-',
                                                      style: normStyle,
                                                    ),
                                                  ]
                                                : goodsList.map((g) {
                                                    final qty = g['articleCount']
                                                            ?.toString() ??
                                                        g['articles']
                                                            ?.toString() ??
                                                        '0';
                                                    final unitDesc = [
                                                      (g['units'] ?? '')
                                                          .toString()
                                                          .trim(),
                                                      (g['description'] ?? '')
                                                          .toString()
                                                          .trim(),
                                                    ]
                                                        .where(
                                                            (s) => s.isNotEmpty)
                                                        .join(' - ')
                                                        .toUpperCase();
                                                    final wt = (g['weight'] ??
                                                            gc['actualWeight'] ??
                                                            '-')
                                                        .toString();
                                                    return pw.Padding(
                                                      padding: const pw
                                                          .EdgeInsets.only(
                                                        bottom: 2.5,
                                                      ),
                                                      child: pw.Row(
                                                        children: [
                                                          pw.SizedBox(
                                                            width: 42,
                                                            child: pw.Text(
                                                              qty,
                                                              style: valueStyle,
                                                              textAlign: pw
                                                                  .TextAlign
                                                                  .center,
                                                            ),
                                                          ),
                                                          pw.Expanded(
                                                            child: pw.Text(
                                                              unitDesc.isNotEmpty
                                                                  ? unitDesc
                                                                  : '-',
                                                              style: normStyle,
                                                              maxLines: 1,
                                                            ),
                                                          ),
                                                          pw.SizedBox(
                                                            width: 46,
                                                            child: pw.Text(
                                                              wt,
                                                              style: normStyle,
                                                              textAlign: pw
                                                                  .TextAlign
                                                                  .right,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    );
                                                  }).toList(),
                                          ),
                                        ),
                                      ),

                                      // Vehicle + Rupees in Words strip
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
                                          vertical: 3.5,
                                        ),
                                        child: pw.Column(
                                          crossAxisAlignment:
                                              pw.CrossAxisAlignment.start,
                                          children: [
                                            if (vehicleNo.isNotEmpty)
                                              pw.Padding(
                                                padding: const pw.EdgeInsets.only(
                                                  bottom: 2,
                                                ),
                                                child: pw.Text(
                                                  'Vehicle No: $vehicleNo',
                                                  style: const pw.TextStyle(
                                                    fontSize: 7.5,
                                                    color: black,
                                                  ),
                                                ),
                                              ),
                                            pw.Text(
                                              'Rupees: ${isLorryCopy ? _numberToWords(balance > 0 ? balance : totalFreight) : "***"}',
                                              style: pw.TextStyle(
                                                fontSize: 7.5,
                                                fontWeight: pw.FontWeight.bold,
                                                color: black,
                                              ),
                                              maxLines: 1,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),

                                // Vertical divider
                                pw.Container(width: thinLine, color: black),

                                // Right: Freight Breakdown
                                pw.Expanded(
                                  flex: 42,
                                  child: pw.Column(
                                    crossAxisAlignment:
                                        pw.CrossAxisAlignment.stretch,
                                    children: [
                                      pw.Container(
                                        decoration: const pw.BoxDecoration(
                                          border: pw.Border(
                                            bottom: pw.BorderSide(
                                              color: black,
                                              width: thinLine,
                                            ),
                                          ),
                                        ),
                                        padding: const pw.EdgeInsets.symmetric(
                                          vertical: 3,
                                          horizontal: 6,
                                        ),
                                        child: pw.Row(
                                          mainAxisAlignment:
                                              pw.MainAxisAlignment.spaceBetween,
                                          children: [
                                            pw.Text(
                                              'FREIGHT DETAILS',
                                              style: labelStyle,
                                            ),
                                            pw.Text(
                                              'AMOUNT (Rs.)',
                                              style: labelStyle,
                                            ),
                                          ],
                                        ),
                                      ),
                                      _finSummaryCell(
                                        'Freight',
                                        isLorryCopy
                                            ? totalFreight.toStringAsFixed(2)
                                            : 'FIXED',
                                        black,
                                        hasBottomBorder: true,
                                      ),
                                      _finSummaryCell(
                                        'Statistical Chg.',
                                        isLorryCopy
                                            ? (statChg > 0
                                                ? statChg.toStringAsFixed(2)
                                                : '-')
                                            : 'FIXED',
                                        black,
                                        hasBottomBorder: true,
                                      ),
                                      _finSummaryCell(
                                        'Unloading Chg.',
                                        isLorryCopy
                                            ? (unloadChg > 0
                                                ? unloadChg.toStringAsFixed(2)
                                                : '-')
                                            : 'FIXED',
                                        black,
                                        hasBottomBorder: true,
                                      ),
                                      _finSummaryCell(
                                        'Less: Advance',
                                        isLorryCopy
                                            ? (advance > 0
                                                ? advance.toStringAsFixed(2)
                                                : '-')
                                            : '-',
                                        black,
                                        hasBottomBorder: true,
                                      ),
                                      _finSummaryCell(
                                        'Balance ($freightType)',
                                        isLorryCopy
                                            ? balance.toStringAsFixed(2)
                                            : 'FIXED',
                                        black,
                                        hasBottomBorder: false,
                                        bold: true,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // 2E. Footer & Signatures
                          pw.Container(
                            decoration: const pw.BoxDecoration(
                              border: pw.Border(
                                top: pw.BorderSide(
                                  color: black,
                                  width: thinLine,
                                ),
                              ),
                            ),
                            padding: const pw.EdgeInsets.fromLTRB(6, 4, 8, 4),
                            child: pw.Row(
                              crossAxisAlignment: pw.CrossAxisAlignment.end,
                              children: [
                                pw.Expanded(
                                  flex: 55,
                                  child: pw.Column(
                                    crossAxisAlignment:
                                        pw.CrossAxisAlignment.start,
                                    children: [
                                      pw.Text(
                                        'Note: Not responsible for fire, theft, leakage, damage or breakage. Unloading charges payable by party.',
                                        style: tinyStyle,
                                      ),
                                      pw.SizedBox(height: 2),
                                      pw.Text(
                                        'GST RCM PAYABLE BY CONSIGNEE / CONSIGNOR',
                                        style: pw.TextStyle(
                                          fontSize: 7.2,
                                          fontWeight: pw.FontWeight.bold,
                                          color: black,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                pw.SizedBox(width: 10),
                                pw.Expanded(
                                  flex: 45,
                                  child: pw.Padding(
                                    padding: const pw.EdgeInsets.only(top: 14),
                                    child: pw.Row(
                                      mainAxisAlignment:
                                          pw.MainAxisAlignment.spaceBetween,
                                      children: [
                                        pw.Text(
                                          'Receiver Sign',
                                          style: tinyStyle,
                                        ),
                                        pw.Text(
                                          'Driver Sign',
                                          style: tinyStyle,
                                        ),
                                        pw.Text(
                                          'For $companyName',
                                          style: pw.TextStyle(
                                            fontSize: 7.5,
                                            fontWeight: pw.FontWeight.bold,
                                            color: black,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      }
    }
    return pdf.save();
  }

  static pw.Widget _metaCell(
    String label,
    String value,
    pw.TextStyle labelStyle,
    pw.TextStyle valueStyle, {
    required bool hasRightBorder,
    int flex = 1,
  }) {
    return pw.Expanded(
      flex: flex,
      child: pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        decoration: hasRightBorder
            ? const pw.BoxDecoration(
                border: pw.Border(
                  right: pw.BorderSide(color: PdfColors.black, width: 0.4),
                ),
              )
            : null,
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(label, style: labelStyle),
            pw.SizedBox(height: 1),
            pw.Text(value, style: valueStyle, maxLines: 1),
          ],
        ),
      ),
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

  static pw.Widget _finSummaryCell(
    String label,
    String value,
    PdfColor borderColor, {
    required bool hasBottomBorder,
    bool bold = false,
  }) {
    return pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 6),
        decoration: hasBottomBorder
            ? pw.BoxDecoration(
                border: pw.Border(
                  bottom: pw.BorderSide(color: borderColor, width: 0.35),
                ),
              )
            : null,
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              label,
              style: pw.TextStyle(
                fontSize: bold ? 8 : 7.5,
                fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
                color: bold ? PdfColors.black : PdfColors.grey700,
              ),
            ),
            pw.Text(
              value,
              style: pw.TextStyle(
                fontSize: bold ? 9 : 8,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.black,
              ),
            ),
          ],
        ),
      ),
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
                    '$companyName  —  GDM $gdmNo (Cont.)',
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
                0: pw.FixedColumnWidth(26),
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
  /// 100% monochrome black, minimal-ink hairline design with fixed column widths for 12–15 digit EWBs.
  static void _addOfficialCewbPages(pw.Document pdf, Map<String, dynamic> gdm) {
    final gcs = gdm['gcs'] as List? ?? [];
    final List<List<dynamic>> chunks = [];
    if (gcs.isEmpty) {
      chunks.add([]);
    } else {
      for (int i = 0; i < gcs.length; i += 10) {
        chunks.add(gcs.sublist(i, (i + 10 > gcs.length) ? gcs.length : i + 10));
      }
    }

    final firstGc = gcs.isNotEmpty ? gcs.first as Map<String, dynamic> : {};
    final firstGcNo = (firstGc['gcNumber'] ?? '').toString().toUpperCase();
    final gdmNo = (gdm['gdmNumber'] ?? '').toString().toUpperCase();
    final isBell = firstGcNo.startsWith('BELL') || gdmNo.startsWith('BELL');
    final isBng = firstGcNo.startsWith('AP_BNG') ||
        firstGcNo.startsWith('APB') ||
        gdmNo.contains('BNG') ||
        (gdm['branch']?.toString().toUpperCase().contains('BNG') ?? false);
    final fromPlace = (gdm['fromPlace']?.toString().trim().isNotEmpty == true)
        ? gdm['fromPlace'].toString().trim().toUpperCase()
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
    const cellStyle = pw.TextStyle(fontSize: 7.5, color: black);
    const tinyStyle = pw.TextStyle(fontSize: 7.2, color: labelGrey);

    for (int chunkIdx = 0; chunkIdx < chunks.length; chunkIdx++) {
      final chunk = chunks[chunkIdx];
      final List<List<String>> itemRows = [];

      for (int i = 0; i < chunk.length; i++) {
        final gc = chunk[i] as Map<String, dynamic>;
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
        itemRows.add([
          '${chunkIdx * 10 + i + 1}',
          '$ewbNo\n$ewbDate',
          ewbBy,
          '$docNo\n$docDate',
          invVal != null ? invVal.toStringAsFixed(2) : '-',
          toCol,
          validTill,
        ]);
      }

      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.symmetric(horizontal: 20, vertical: 22),
          build: (pw.Context context) {
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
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
                    pw.Expanded(
                      flex: 3,
                      child: pw.Table(
                        border: pw.TableBorder.all(color: black, width: thinLine),
                        columnWidths: const {
                          0: pw.FlexColumnWidth(2),
                          1: pw.FlexColumnWidth(3),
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
                    pw.Expanded(
                      flex: 1,
                      child: pw.Container(
                        height: 108,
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
                    ),
                  ],
                ),
                pw.SizedBox(height: 14),
                pw.Text(
                  '2. Item Details',
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                    color: black,
                  ),
                ),
                pw.SizedBox(height: 5),
                pw.TableHelper.fromTextArray(
                  headers: [
                    'S.No.',
                    'E-WayBill No. & Date',
                    'E-WayBill By',
                    'Document No. & Date',
                    'Value',
                    'To',
                    'Valid Till',
                  ],
                  data: itemRows.isEmpty
                      ? [
                          ['-', 'No Consignments Attached', '-', '-', '-', '-', '-']
                        ]
                      : itemRows,
                  border: pw.TableBorder.all(color: black, width: thinLine),
                  columnWidths: const {
                    0: pw.FixedColumnWidth(26),
                    1: pw.FixedColumnWidth(92),
                    2: pw.FixedColumnWidth(84),
                    3: pw.FlexColumnWidth(1.5),
                    4: pw.FixedColumnWidth(58),
                    5: pw.FlexColumnWidth(1.8),
                    6: pw.FixedColumnWidth(56),
                  },
                  headerStyle: pw.TextStyle(
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 7.8,
                    color: black,
                  ),
                  headerDecoration: const pw.BoxDecoration(
                    border: pw.Border(
                      bottom: pw.BorderSide(color: black, width: outerLine),
                    ),
                  ),
                  cellStyle: cellStyle,
                  cellPadding: const pw.EdgeInsets.symmetric(
                    vertical: 4,
                    horizontal: 3.5,
                  ),
                  cellAlignments: {
                    0: pw.Alignment.center,
                    4: pw.Alignment.centerRight,
                    6: pw.Alignment.center,
                  },
                ),
                pw.Spacer(),
                pw.Container(
                  padding: const pw.EdgeInsets.only(top: 5),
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
                        'Page ${chunkIdx + 1} of ${chunks.length}',
                        style: tinyStyle,
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
    }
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
}
