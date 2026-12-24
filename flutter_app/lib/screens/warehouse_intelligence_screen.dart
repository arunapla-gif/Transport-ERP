import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../services/api_service.dart';
import '../services/print_helper.dart';
import '../utils/fiscal_calendar.dart';

class WarehouseIntelligenceScreen extends StatefulWidget {
  const WarehouseIntelligenceScreen({super.key});

  @override
  State<WarehouseIntelligenceScreen> createState() => _WarehouseIntelligenceScreenState();
}

class _WarehouseIntelligenceScreenState extends State<WarehouseIntelligenceScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  String? _error;
  String _selectedFy = 'ALL';
  String _partyType = 'consignor';
  String? _selectedBayName;
  String _selectedAgingKey = 'ALL';
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  final TextEditingController _customerSearchController = TextEditingController();
  String _customerSearchQuery = '';

  Map<String, dynamic> _data = {};

  static const _slate900 = Color(0xFF0F172A);
  static const _slate700 = Color(0xFF334155);
  static const _slate500 = Color(0xFF64748B);
  static const _slate200 = Color(0xFFE2E8F0);
  static const _indigo600 = Color(0xFF4F46E5);
  static const _teal600 = Color(0xFF0D9488);
  static const _amber600 = Color(0xFFD97706);
  static const _rose600 = Color(0xFFE11D48);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    _customerSearchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final res = await ApiService.getWarehouseIntelligence(
        fy: _selectedFy,
        partyType: _partyType,
      );
      if (!mounted) return;
      setState(() {
        _data = res;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceAll('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  String _formatDate(dynamic raw) {
    if (raw == null) return '-';
    final dt = DateTime.tryParse(raw.toString());
    if (dt == null) return raw.toString().split('T').first;
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
  }

  Color _ageColor(int days) {
    if (days >= 10) return _rose600;
    if (days >= 6) return const Color(0xFFEA580C);
    if (days >= 3) return _amber600;
    return const Color(0xFF059669);
  }

  Future<void> _printLiveFloorPdf() async {
    final bays = (_data['bays'] as List? ?? [])
        .where((b) => (b['totalArticles'] ?? 0) > 0)
        .toList();
    final summary = _data['summary'] as Map<String, dynamic>? ?? {};
    final now = DateTime.now();
    final dateStr =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';

    final pdf = pw.Document();
    const black = PdfColors.black;
    const grey = PdfColors.grey700;
    final bold = pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8.5, color: black);
    const norm = pw.TextStyle(fontSize: 8, color: black);
    const tiny = pw.TextStyle(fontSize: 7.2, color: grey);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(20),
        footer: (ctx) => pw.Container(
          margin: const pw.EdgeInsets.only(top: 6),
          padding: const pw.EdgeInsets.only(top: 4),
          decoration: const pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: black, width: 0.4)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('LIVE GODOWN FLOOR STOCK  |  Generated: $dateStr', style: tiny),
              pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: tiny),
            ],
          ),
        ),
        build: (ctx) {
          final widgets = <pw.Widget>[
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 7, horizontal: 10),
              decoration: pw.BoxDecoration(border: pw.Border.all(color: black, width: 0.8)),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'LIVE GODOWN FLOOR STOCK REPORT',
                        style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: black),
                      ),
                      pw.Text(
                        'Unloaded Consignments by Godown Bay (Minimal-Ink Supervisor Sheet)',
                        style: tiny,
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text('Date: $dateStr', style: bold),
                      pw.Text(
                        'Total: ${summary['livePackages'] ?? 0} Pkgs  |  ${summary['liveGcs'] ?? 0} GCs',
                        style: bold,
                      ),
                      if ((summary['draftPackages'] ?? 0) > 0)
                        pw.Text(
                          'Also on draft GDM (not listed): ${summary['draftPackages']} Pkgs  |  ${summary['draftGcs']} GCs',
                          style: bold,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 10),
          ];

          if (bays.isEmpty) {
            widgets.add(pw.Text('No unloaded stock currently sitting in any godown.', style: norm));
            return widgets;
          }

          for (final bay in bays) {
            final items = (bay['items'] as List? ?? []);
            widgets.add(
              pw.Container(
                margin: const pw.EdgeInsets.only(top: 8, bottom: 3),
                padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: pw.BoxDecoration(border: pw.Border.all(color: black, width: 0.6)),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      'GODOWN / BAY: ${bay['godown']}'.toUpperCase(),
                      style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: black),
                    ),
                    pw.Text(
                      '${bay['totalArticles']} Pkgs (C/S:${bay['cases']} C/N:${bay['cartons']} BDL:${bay['bundles']})  |  ${bay['totalGCs']} GCs  |  Oldest: ${bay['oldestDays']}d',
                      style: bold,
                    ),
                  ],
                ),
              ),
            );
            widgets.add(
              pw.Table(
                border: pw.TableBorder.all(color: black, width: 0.4),
                columnWidths: const {
                  0: pw.FixedColumnWidth(62),
                  1: pw.FlexColumnWidth(2.2),
                  2: pw.FlexColumnWidth(2.2),
                  3: pw.FixedColumnWidth(62),
                  4: pw.FixedColumnWidth(46),
                  5: pw.FixedColumnWidth(50),
                  6: pw.FixedColumnWidth(36),
                },
                children: [
                  pw.TableRow(
                    repeat: true,
                    decoration: const pw.BoxDecoration(
                      border: pw.Border(bottom: pw.BorderSide(color: black, width: 0.7)),
                    ),
                    children: [
                      _pdfCell('GC NO', bold),
                      _pdfCell('CONSIGNOR', bold),
                      _pdfCell('CONSIGNEE', bold),
                      _pdfCell('DEST', bold),
                      _pdfCell('PKGS', bold, align: pw.TextAlign.center),
                      _pdfCell('DATE', bold, align: pw.TextAlign.center),
                      _pdfCell('AGE', bold, align: pw.TextAlign.center),
                    ],
                  ),
                  ...items.map((it) => pw.TableRow(
                        children: [
                          _pdfCell('${it['gcNumber'] ?? '-'}', bold),
                          _pdfCell('${it['consignorName'] ?? '-'}', norm),
                          _pdfCell('${it['consigneeName'] ?? '-'}', norm),
                          _pdfCell('${it['destination'] ?? '-'}', norm),
                          _pdfCell('${it['articles'] ?? 0} ${it['units'] ?? ''}'.trim(), bold,
                              align: pw.TextAlign.center),
                          _pdfCell(_formatDate(it['date']), norm, align: pw.TextAlign.center),
                          _pdfCell('${it['dwellDays'] ?? 0}d', bold, align: pw.TextAlign.center),
                        ],
                      )),
                ],
              ),
            );
          }

          return widgets;
        },
      ),
    );

    final bytes = await pdf.save();
    if (!mounted) return;
    await PrintHelper.printPdf(
      context,
      pdfBytes: bytes,
      fileName: 'Live_Godown_Floor_Stock.pdf',
    );
  }

  static pw.Widget _pdfCell(String text, pw.TextStyle style, {pw.TextAlign align = pw.TextAlign.left}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3.5),
      child: pw.Text(text, style: style, textAlign: align),
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = _data['summary'] as Map<String, dynamic>? ?? {};

    return Container(
      color: const Color(0xFFF8FAFC),
      child: Column(
        children: [
          // Top Header Bar
          Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: _slate200)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: [_teal600, _indigo600]),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.analytics_rounded, color: Colors.white, size: 22),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Warehouse Intelligence & Godown Analytics',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: _slate900),
                          ),
                          Text(
                            'Live bay floor stock, dwell-time aging, annual customer storage & peak season demand',
                            style: TextStyle(fontSize: 12, color: _slate500),
                          ),
                        ],
                      ),
                    ),
                    // Financial Year Selector
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _slate200),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _selectedFy,
                          isDense: true,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _slate900),
                          items: [
                            const DropdownMenuItem(value: 'ALL', child: Text('All Time')),
                            ...FiscalCalendar.recentFinancialYears(count: 3).map(
                              (fy) => DropdownMenuItem(value: fy, child: Text('FY $fy')),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null && v != _selectedFy) {
                              setState(() => _selectedFy = v);
                              _loadData();
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      onPressed: _isLoading ? null : _printLiveFloorPdf,
                      icon: const Icon(Icons.print_rounded, size: 16),
                      label: const Text('Floor Stock PDF', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _slate900,
                        side: const BorderSide(color: _slate200),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      onPressed: _isLoading ? null : _loadData,
                      icon: const Icon(Icons.refresh_rounded, color: _indigo600),
                      tooltip: 'Refresh Analytics',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // 4 Executive KPI Cards
                if (!_isLoading && _error == null)
                  Row(
                    children: [
                      _kpiCard(
                        'LIVE STOCK ON FLOOR',
                        '${summary['livePackages'] ?? 0} Pkgs',
                        (summary['draftPackages'] ?? 0) > 0
                            ? '${summary['liveGcs'] ?? 0} GCs  +  ${summary['draftPackages']} pkgs on draft GDM'
                            : '${summary['liveGcs'] ?? 0} GCs across ${summary['activeBays'] ?? 0} bays',
                        Icons.warehouse_rounded,
                        _teal600,
                      ),
                      const SizedBox(width: 12),
                      _kpiCard(
                        'AVG / OLDEST DWELL TIME',
                        '${summary['avgLiveDwellDays'] ?? 0}d avg',
                        'Oldest item: ${summary['oldestDwellDays'] ?? 0} days in bay',
                        Icons.schedule_rounded,
                        _indigo600,
                      ),
                      const SizedBox(width: 12),
                      _kpiCard(
                        'OVERDUE (>7 DAYS)',
                        '${summary['overdueCount'] ?? 0} GCs',
                        (summary['overdueCount'] ?? 0) > 0 ? 'Needs priority dispatch' : 'All stock moving well',
                        Icons.warning_amber_rounded,
                        (summary['overdueCount'] ?? 0) > 0 ? _rose600 : const Color(0xFF059669),
                      ),
                      const SizedBox(width: 12),
                      _kpiCard(
                        'PEAK STORAGE MONTH',
                        '${summary['peakMonthLabel'] ?? '-'}',
                        '${summary['peakMonthPackages'] ?? 0} pkgs (${summary['yearTotalPackages'] ?? 0} in period)',
                        Icons.trending_up_rounded,
                        _amber600,
                      ),
                    ],
                  ),
                const SizedBox(height: 10),
                TabBar(
                  controller: _tabController,
                  labelColor: _indigo600,
                  unselectedLabelColor: _slate500,
                  indicatorColor: _indigo600,
                  labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                  tabs: const [
                    Tab(icon: Icon(Icons.grid_view_rounded, size: 17), text: 'Live Godown Floor'),
                    Tab(icon: Icon(Icons.hourglass_bottom_rounded, size: 17), text: 'Aging & Hold Time'),
                    Tab(icon: Icon(Icons.people_alt_rounded, size: 17), text: 'Customer Storage'),
                    Tab(icon: Icon(Icons.bar_chart_rounded, size: 17), text: 'Peak & Utilization'),
                  ],
                ),
              ],
            ),
          ),

          // Body
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: _indigo600))
                : _error != null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('Failed to load analytics: $_error', style: const TextStyle(color: _rose600)),
                            const SizedBox(height: 12),
                            ElevatedButton(onPressed: _loadData, child: const Text('Retry')),
                          ],
                        ),
                      )
                    : TabBarView(
                        controller: _tabController,
                        children: [
                          _buildLiveFloorTab(),
                          _buildAgingTab(),
                          _buildCustomerStorageTab(),
                          _buildPeakAndUtilizationTab(),
                        ],
                      ),
          ),
        ],
      ),
    );
  }

  Widget _kpiCard(String label, String value, String sub, IconData icon, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _slate200),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: _slate500)),
                  Text(value, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: color)),
                  Text(sub, style: const TextStyle(fontSize: 11, color: _slate500), overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // TAB 1: LIVE GODOWN FLOOR MAP
  Widget _buildLiveFloorTab() {
    final bays = (_data['bays'] as List? ?? []).cast<Map<String, dynamic>>();
    final q = _searchQuery.trim().toLowerCase();

    final matchingBays = bays.where((b) {
      if (q.isEmpty) return true;
      if ((b['godown'] ?? '').toString().toLowerCase().contains(q)) return true;
      final items = (b['items'] as List? ?? []);
      return items.any((it) =>
          (it['gcNumber'] ?? '').toString().toLowerCase().contains(q) ||
          (it['consignorName'] ?? '').toString().toLowerCase().contains(q) ||
          (it['consigneeName'] ?? '').toString().toLowerCase().contains(q) ||
          (it['destination'] ?? '').toString().toLowerCase().contains(q));
    }).toList();

    final activeBay = _selectedBayName != null
        ? matchingBays.cast<Map<String, dynamic>?>().firstWhere(
              (b) => b?['godown'] == _selectedBayName,
              orElse: () => matchingBays.isNotEmpty ? matchingBays.first : null,
            )
        : (matchingBays.isNotEmpty ? matchingBays.first : null);

    final activeItems = (activeBay?['items'] as List? ?? []).where((it) {
      if (q.isEmpty) return true;
      if ((activeBay?['godown'] ?? '').toString().toLowerCase().contains(q)) return true;
      return (it['gcNumber'] ?? '').toString().toLowerCase().contains(q) ||
          (it['consignorName'] ?? '').toString().toLowerCase().contains(q) ||
          (it['consigneeName'] ?? '').toString().toLowerCase().contains(q) ||
          (it['destination'] ?? '').toString().toLowerCase().contains(q);
    }).toList();

    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Search Bar
          TextField(
            controller: _searchController,
            onChanged: (v) => setState(() => _searchQuery = v),
            decoration: InputDecoration(
              hintText: 'Locate any goods by GC #, Consignor, Consignee, Destination or Bay...',
              prefixIcon: const Icon(Icons.search_rounded, color: _teal600),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
              filled: true,
              fillColor: Colors.white,
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _slate200)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _slate200)),
            ),
          ),
          const SizedBox(height: 14),

          // Bay Floor Cards
          SizedBox(
            height: 122,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: matchingBays.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, idx) {
                final b = matchingBays[idx];
                final isSelected = activeBay?['godown'] == b['godown'];
                final oldest = (b['oldestDays'] as num?)?.toInt() ?? 0;
                final arts = (b['totalArticles'] as num?)?.toInt() ?? 0;
                final badgeColor = arts == 0 ? _slate500 : _ageColor(oldest);

                return InkWell(
                  onTap: () => setState(() => _selectedBayName = b['godown']?.toString()),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    width: 185,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isSelected ? const Color(0xFFF0FDFA) : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isSelected ? _teal600 : _slate200,
                        width: isSelected ? 2 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '${b['godown']}',
                                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: _slate900),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: badgeColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                arts == 0 ? 'Empty' : 'Max ${oldest}d',
                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: badgeColor),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          '$arts Pkgs  (${b['totalGCs']} GCs)',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            color: arts > 0 ? _teal600 : _slate500,
                          ),
                        ),
                        Text(
                          'C/S: ${b['cases']}  •  C/N: ${b['cartons']}  •  BDL: ${b['bundles']}',
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: _slate500),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),

          // Selected Bay Inventory Table
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _slate200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: const BoxDecoration(
                      color: Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
                      border: Border(bottom: BorderSide(color: _slate200)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          activeBay != null
                              ? 'Godown "${activeBay['godown']}" — Live Inventory (${activeItems.length} rows)'
                              : 'Select a Godown Bay',
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: _slate900),
                        ),
                        if (activeBay != null)
                          Text(
                            'Avg Dwell: ${activeBay['avgDays']}d  |  Total Weight: ${activeBay['totalWeight']} kg',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _slate500),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: activeItems.isEmpty
                        ? const Center(
                            child: Text('No unloaded consignments in this bay.',
                                style: TextStyle(color: _slate500, fontWeight: FontWeight.w600)),
                          )
                        : SingleChildScrollView(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: DataTable(
                                headingRowHeight: 38,
                                dataRowMinHeight: 40,
                                dataRowMaxHeight: 48,
                                columns: const [
                                  DataColumn(label: Text('GC NO', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                                  DataColumn(label: Text('CONSIGNOR', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                                  DataColumn(label: Text('CONSIGNEE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                                  DataColumn(label: Text('DEST', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                                  DataColumn(label: Text('PKGS / UNITS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                                  DataColumn(label: Text('STORED SINCE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                                  DataColumn(label: Text('TIME IN BAY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                                ],
                                rows: activeItems.map((it) {
                                  final days = (it['dwellDays'] as num?)?.toInt() ?? 0;
                                  final c = _ageColor(days);
                                  return DataRow(cells: [
                                    DataCell(Text('${it['gcNumber']}', style: const TextStyle(fontWeight: FontWeight.w800, color: _indigo600))),
                                    DataCell(Text('${it['consignorName']}', style: const TextStyle(fontSize: 12))),
                                    DataCell(Text('${it['consigneeName']}', style: const TextStyle(fontSize: 12))),
                                    DataCell(Text('${it['destination']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                                    DataCell(Text('${it['articles']} ${it['units'] ?? ''}'.trim(), style: const TextStyle(fontWeight: FontWeight.w700))),
                                    DataCell(Text(_formatDate(it['date']), style: const TextStyle(fontSize: 12))),
                                    DataCell(
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: c.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: Text(
                                          days == 0 ? 'Today' : '$days days',
                                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: c),
                                        ),
                                      ),
                                    ),
                                  ]);
                                }).toList(),
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // TAB 2: AGING & HOLD TIME MONITOR
  Widget _buildAgingTab() {
    final buckets = (_data['agingBuckets'] as List? ?? []).cast<Map<String, dynamic>>();
    final bucketColors = [const Color(0xFF059669), _amber600, const Color(0xFFEA580C), _rose600];

    final allItems = <Map<String, dynamic>>[];
    for (final bk in buckets) {
      if (_selectedAgingKey == 'ALL' || bk['key'] == _selectedAgingKey) {
        allItems.addAll((bk['items'] as List? ?? []).cast<Map<String, dynamic>>());
      }
    }
    allItems.sort((a, b) => ((b['dwellDays'] as num?) ?? 0).compareTo((a['dwellDays'] as num?) ?? 0));

    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              for (int i = 0; i < buckets.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() {
                      final k = buckets[i]['key'].toString();
                      _selectedAgingKey = _selectedAgingKey == k ? 'ALL' : k;
                    }),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _selectedAgingKey == buckets[i]['key']
                            ? bucketColors[i % bucketColors.length].withValues(alpha: 0.1)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _selectedAgingKey == buckets[i]['key'] ? bucketColors[i % bucketColors.length] : _slate200,
                          width: _selectedAgingKey == buckets[i]['key'] ? 2 : 1,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${buckets[i]['label']}',
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: bucketColors[i % bucketColors.length]),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${buckets[i]['articles']} Pkgs',
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: _slate900),
                          ),
                          Text(
                            '${buckets[i]['gcCount']} GCs  •  ${buckets[i]['weight']} kg',
                            style: const TextStyle(fontSize: 11, color: _slate500),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _slate200),
              ),
              child: allItems.isEmpty
                  ? const Center(child: Text('No consignments in this aging bucket.', style: TextStyle(color: _slate500)))
                  : SingleChildScrollView(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          headingRowHeight: 38,
                          columns: const [
                            DataColumn(label: Text('AGE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('GC NO', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('GODOWN(S)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('CONSIGNOR', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('CONSIGNEE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('DEST', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('PKGS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('BOOKED ON', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                          ],
                          rows: allItems.map((it) {
                            final days = (it['dwellDays'] as num?)?.toInt() ?? 0;
                            final c = _ageColor(days);
                            return DataRow(cells: [
                              DataCell(
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                                  child: Text('${days}d', style: TextStyle(fontWeight: FontWeight.w900, color: c, fontSize: 11.5)),
                                ),
                              ),
                              DataCell(Text('${it['gcNumber']}', style: const TextStyle(fontWeight: FontWeight.w800, color: _indigo600))),
                              DataCell(Text('${it['godowns']}', style: const TextStyle(fontWeight: FontWeight.w700, color: _teal600))),
                              DataCell(Text('${it['consignorName']}', style: const TextStyle(fontSize: 12))),
                              DataCell(Text('${it['consigneeName']}', style: const TextStyle(fontSize: 12))),
                              DataCell(Text('${it['destination']}', style: const TextStyle(fontSize: 12))),
                              DataCell(Text('${it['articles']}', style: const TextStyle(fontWeight: FontWeight.w800))),
                              DataCell(Text(_formatDate(it['date']), style: const TextStyle(fontSize: 12))),
                            ]);
                          }).toList(),
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  // TAB 3: ANNUAL CUSTOMER STORAGE PROFILE
  Widget _buildCustomerStorageTab() {
    final customers = (_data['customers'] as List? ?? []).cast<Map<String, dynamic>>();
    final q = _customerSearchQuery.trim().toLowerCase();
    final filtered = customers.where((c) {
      if (q.isEmpty) return true;
      return (c['name'] ?? '').toString().toLowerCase().contains(q) ||
          (c['city'] ?? '').toString().toLowerCase().contains(q);
    }).toList();

    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'consignor', label: Text('By Consignor (Sender)')),
                  ButtonSegment(value: 'consignee', label: Text('By Consignee (Receiver)')),
                ],
                selected: {_partyType},
                onSelectionChanged: (s) {
                  setState(() => _partyType = s.first);
                  _loadData();
                },
              ),
              const SizedBox(width: 14),
              Expanded(
                child: TextField(
                  controller: _customerSearchController,
                  onChanged: (v) => setState(() => _customerSearchQuery = v),
                  decoration: InputDecoration(
                    hintText: 'Filter customer by name or city...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _customerSearchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () {
                              _customerSearchController.clear();
                              setState(() => _customerSearchQuery = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: Colors.white,
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: _slate200)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: _slate200)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _slate200),
              ),
              child: filtered.isEmpty
                  ? const Center(child: Text('No customer storage records for this period.', style: TextStyle(color: _slate500)))
                  : SingleChildScrollView(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          showCheckboxColumn: false,
                          headingRowHeight: 40,
                          columns: const [
                            DataColumn(label: Text('CUSTOMER', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('CITY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('TOTAL PKGS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('GCs', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('AVG DWELL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('MAX HOLD', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('PKG-DAYS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('LIVE NOW', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                            DataColumn(label: Text('TOP BAYS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
                          ],
                          rows: filtered.map((c) {
                            final topBays = (c['topBays'] as List? ?? []).join(', ');
                            final liveNow = (c['livePackages'] as num?)?.toInt() ?? 0;
                            return DataRow(
                              onSelectChanged: (_) => _showCustomerMonthlyModal(c),
                              cells: [
                                DataCell(Text('${c['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: _slate900))),
                                DataCell(Text('${c['city']}', style: const TextStyle(fontSize: 12))),
                                DataCell(Text('${c['totalPackages']}', style: const TextStyle(fontWeight: FontWeight.w900, color: _indigo600))),
                                DataCell(Text('${c['totalGcs']}', style: const TextStyle(fontSize: 12))),
                                DataCell(Text('${c['avgDwellDays']}d', style: const TextStyle(fontWeight: FontWeight.w700))),
                                DataCell(Text('${c['maxDwellDays']}d', style: TextStyle(fontWeight: FontWeight.w700, color: _ageColor((c['maxDwellDays'] as num?)?.toInt() ?? 0)))),
                                DataCell(Text('${c['packageDays']}', style: const TextStyle(fontWeight: FontWeight.w700, color: _slate700))),
                                DataCell(Text(liveNow > 0 ? '$liveNow Pkgs' : '-', style: TextStyle(fontWeight: FontWeight.w800, color: liveNow > 0 ? _teal600 : _slate500))),
                                DataCell(Text(topBays.isEmpty ? '-' : topBays, style: const TextStyle(fontSize: 11.5, color: _teal600, fontWeight: FontWeight.w700))),
                              ],
                            );
                          }).toList(),
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  void _showCustomerMonthlyModal(Map<String, dynamic> customer) {
    final months = ['Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec', 'Jan', 'Feb', 'Mar'];
    final vals = (customer['monthlyPackages'] as List? ?? List.filled(12, 0))
        .map((e) => (e as num?)?.toInt() ?? 0)
        .toList();
    final maxVal = vals.fold<int>(1, (m, v) => v > m ? v : m);

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Container(
          width: 560,
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${customer['name']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: _slate900)),
                        Text(
                          '${customer['city']}  •  ${customer['totalPackages']} Pkgs  •  Avg Dwell: ${customer['avgDwellDays']}d  •  Pkg-Days: ${customer['packageDays']}',
                          style: const TextStyle(fontSize: 12, color: _slate500),
                        ),
                      ],
                    ),
                  ),
                  IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
                ],
              ),
              const SizedBox(height: 18),
              const Text('Monthly Storage Volume (Apr – Mar)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _slate700)),
              const SizedBox(height: 12),
              SizedBox(
                height: 160,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: List.generate(12, (i) {
                    final v = vals[i];
                    final isPeak = v > 0 && v == maxVal;
                    final h = (v / maxVal) * 115;
                    return Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(v > 0 ? '$v' : '', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: isPeak ? _amber600 : _slate500)),
                          const SizedBox(height: 3),
                          Container(
                            height: v > 0 ? (h < 6 ? 6 : h) : 2,
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            decoration: BoxDecoration(
                              color: isPeak ? _amber600 : _indigo600,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(months[i], style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: _slate500)),
                        ],
                      ),
                    );
                  }),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // TAB 4: PEAK SEASON & BAY UTILIZATION
  Widget _buildPeakAndUtilizationTab() {
    final monthly = (_data['monthlyTrend'] as List? ?? []).cast<Map<String, dynamic>>();
    final weekdays = (_data['weekdayTrend'] as List? ?? []).cast<Map<String, dynamic>>();
    final bayUtil = (_data['bayUtilization'] as List? ?? []).cast<Map<String, dynamic>>();

    final maxMonthPkgs = monthly.fold<int>(1, (m, e) {
      final v = (e['packages'] as num?)?.toInt() ?? 0;
      return v > m ? v : m;
    });
    final maxWeekPkgs = weekdays.fold<int>(1, (m, e) {
      final v = (e['packages'] as num?)?.toInt() ?? 0;
      return v > m ? v : m;
    });

    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 12-Month Peak Season Bar Chart
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _slate200),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '12-Month Storage & Peak Season Trend (Apr – Mar)',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: _slate900),
                ),
                const Text(
                  'Amber bar marks the peak inward/storage month for the selected period',
                  style: TextStyle(fontSize: 11.5, color: _slate500),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  height: 190,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: monthly.map((m) {
                      final pkgs = (m['packages'] as num?)?.toInt() ?? 0;
                      final isPeak = m['isPeak'] == true;
                      final barH = (pkgs / maxMonthPkgs) * 135;
                      return Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text(
                              pkgs > 0 ? '$pkgs' : '',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: isPeak ? _amber600 : _slate700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Container(
                              height: pkgs > 0 ? (barH < 8 ? 8 : barH) : 2,
                              margin: const EdgeInsets.symmetric(horizontal: 6),
                              decoration: BoxDecoration(
                                color: isPeak ? _amber600 : _indigo600,
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text('${m['label']}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _slate700)),
                            Text('${m['avgDwellDays']}d', style: const TextStyle(fontSize: 9.5, color: _slate500)),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Weekday Rush + Bay Utilization Side-by-Side
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Day-of-Week Rush
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _slate200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Day-of-Week Inward Rush', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _slate900)),
                      const SizedBox(height: 14),
                      ...weekdays.map((w) {
                        final pkgs = (w['packages'] as num?)?.toInt() ?? 0;
                        final ratio = pkgs / maxWeekPkgs;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            children: [
                              SizedBox(width: 38, child: Text('${w['day']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _slate700))),
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: LinearProgressIndicator(
                                    value: ratio.clamp(0.0, 1.0),
                                    minHeight: 12,
                                    backgroundColor: const Color(0xFFF1F5F9),
                                    valueColor: AlwaysStoppedAnimation(pkgs == maxWeekPkgs && pkgs > 0 ? _amber600 : _teal600),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              SizedBox(
                                width: 88,
                                child: Text(
                                  '$pkgs pkgs (${w['gcs']})',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _slate700),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 16),

              // Annual Bay Utilization
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _slate200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Godown Bay Utilization Share', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _slate900)),
                      const SizedBox(height: 14),
                      if (bayUtil.isEmpty)
                        const Text('No bay utilization data for this period.', style: TextStyle(color: _slate500))
                      else
                        ...bayUtil.map((b) {
                          final pct = (b['sharePct'] as num?)?.toDouble() ?? 0;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 82,
                                  child: Text('${b['godown']}',
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _slate900),
                                      overflow: TextOverflow.ellipsis),
                                ),
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: LinearProgressIndicator(
                                      value: (pct / 100).clamp(0.0, 1.0),
                                      minHeight: 12,
                                      backgroundColor: const Color(0xFFF1F5F9),
                                      valueColor: const AlwaysStoppedAnimation(_indigo600),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                SizedBox(
                                  width: 100,
                                  child: Text(
                                    '${b['packages']} (${pct.toStringAsFixed(1)}%)',
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _slate700),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

