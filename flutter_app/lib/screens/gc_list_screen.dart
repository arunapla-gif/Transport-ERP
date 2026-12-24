import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/gc.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/pdf_service.dart';
import '../services/print_helper.dart';
import '../widgets/desktop_scroll_widgets.dart';
import '../widgets/period_filter_bar.dart';
import 'gc_entry_screen.dart';

class GcListScreen extends StatefulWidget {
  const GcListScreen({super.key});

  @override
  State<GcListScreen> createState() => _GcListScreenState();
}

class _GcListScreenState extends State<GcListScreen> {
  // 0 = GC Register, 1 = GDM Register
  int _activeTab = 0;

  late Future<List<Gc>> _gcsFuture;
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;
  String _selectedFilter = 'ALL'; // 'ALL', 'TO_PAY', 'PAID', 'TBB'
  String _selectedCompany = 'ALL'; // 'ALL', 'AP', 'BELL'
  String _selectedDateFilter = 'ALL'; // 'ALL', 'TODAY', 'YESTERDAY', '7D', 'CUSTOM'
  DateTime? _customDate;
  PeriodFilterSelection _period = PeriodFilterSelection.allTime;
  String _selectedGodown = 'ALL';
  bool _onlyInGodown = false;
  List<String> _godownOptions = [];

  // Totals for all matching records. Null while loading, or if the server cannot send them.
  Map<String, dynamic>? _gcSummary;
  Map<String, dynamic>? _gdmSummary;
  bool _loadingGcSummary = false;
  bool _loadingGdmSummary = false;
  int _gcSummaryRequest = 0;
  int _gdmSummaryRequest = 0;
  String _sortColumn = 'date'; // 'date', 'gcNo', 'pkgs', 'freight'
  bool _sortAsc = false;
  final Set<String> _selectedGcNumbers = {};
  bool _isBulkPrinting = false;
  final ScrollController _gcListScrollController = ScrollController();
  final ScrollController _gdmListScrollController = ScrollController();

  // GDM Register state
  List<Map<String, dynamic>> _gdms = [];
  bool _isLoadingGdms = false;
  String? _gdmError;
  final TextEditingController _gdmSearchController = TextEditingController();
  Timer? _gdmSearchDebounce;
  String _gdmStatusFilter = 'ALL';
  String _gdmDateFilter = 'ALL'; // 'ALL', 'TODAY', '7D', '30D'
  bool _showMobileGcFilters = false;
  bool _showMobileGdmFilters = false;

  int get _activeGcFilterCount {
    int n = 0;
    if (_selectedCompany != 'ALL') n++;
    if (_selectedDateFilter != 'ALL') n++;
    if (_selectedFilter != 'ALL') n++;
    if (_selectedGodown != 'ALL') n++;
    if (_onlyInGodown) n++;
    return n;
  }

  int get _activeGdmFilterCount {
    int n = 0;
    if (_gdmStatusFilter != 'ALL') n++;
    if (_gdmDateFilter != 'ALL') n++;
    return n;
  }

  Widget _buildMobileKpiStrip(List<({String label, String value, Color color})> items) {
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, i) {
          final it = items[i];
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${it.label}: ',
                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                ),
                Text(
                  it.value,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: it.color),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _loadGcs();
    _loadGodowns();
  }

  Future<void> _loadGodowns() async {
    try {
      final list = await ApiService.getGodowns();
      if (!mounted) return;
      setState(() {
        _godownOptions = list
            .map((g) => (g['name'] ?? '').toString().trim())
            .where((n) => n.isNotEmpty)
            .toSet()
            .toList();
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _gdmSearchDebounce?.cancel();
    _gdmSearchController.dispose();
    _gcListScrollController.dispose();
    _gdmListScrollController.dispose();
    super.dispose();
  }

  void _onGdmSearchChanged(String val) {
    _gdmSearchDebounce?.cancel();
    _gdmSearchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      _loadGdms(query: val.trim());
    });
  }

  String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Same filters as [_applyGcFiltersAndSort] plus the period and search, for the server.
  Map<String, String> _gcSummaryFilters(String query) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    DateTime? from = _period.fromDate;
    DateTime? to = _period.toDate;
    void limitTo(DateTime? start, DateTime? end) {
      if (start != null && (from == null || start.isAfter(from!))) from = start;
      if (end != null && (to == null || end.isBefore(to!))) to = end;
    }

    if (_selectedDateFilter == 'TODAY') limitTo(today, today);
    if (_selectedDateFilter == 'YESTERDAY') {
      final yesterday = DateTime(now.year, now.month, now.day - 1);
      limitTo(yesterday, yesterday);
    }
    if (_selectedDateFilter == '7D') limitTo(DateTime(now.year, now.month, now.day - 7), null);
    if (_selectedDateFilter == 'CUSTOM' && _customDate != null) limitTo(_customDate, _customDate);

    return {
      if (query.isNotEmpty) 'searchQuery': query,
      if (from != null) 'fromDate': _ymd(from!),
      if (to != null) 'toDate': _ymd(to!),
      if (_selectedCompany != 'ALL') 'company': _selectedCompany,
      if (_selectedFilter != 'ALL') 'payment': _selectedFilter,
      if (_selectedGodown != 'ALL') 'godown': _selectedGodown,
      if (_onlyInGodown) 'unloaded': '1',
    };
  }

  Map<String, String> _gdmSummaryFilters(String query) {
    final now = DateTime.now();
    final days = const {'TODAY': 0, '7D': 7, '30D': 30}[_gdmDateFilter];
    return {
      if (query.isNotEmpty) 'searchQuery': query,
      if (_gdmStatusFilter != 'ALL') 'status': _gdmStatusFilter,
      if (days != null) 'fromDate': _ymd(DateTime(now.year, now.month, now.day - days)),
      if (_gdmDateFilter == 'TODAY') 'toDate': _ymd(now),
    };
  }

  Future<void> _loadGcSummary() async {
    final request = ++_gcSummaryRequest;
    setState(() => _loadingGcSummary = true);
    Map<String, dynamic>? summary;
    try {
      summary = await ApiService.getRegisterSummary('gcs', _gcSummaryFilters(_searchController.text.trim()));
    } catch (e) {
      debugPrint('GC totals failed: $e');
    }
    if (!mounted || request != _gcSummaryRequest) return; // a newer filter is already loading
    setState(() {
      _gcSummary = summary;
      _loadingGcSummary = false;
    });
  }

  Future<void> _loadGdmSummary() async {
    final request = ++_gdmSummaryRequest;
    setState(() => _loadingGdmSummary = true);
    Map<String, dynamic>? summary;
    try {
      summary = await ApiService.getRegisterSummary('gdms', _gdmSummaryFilters(_gdmSearchController.text.trim()));
    } catch (e) {
      debugPrint('GDM totals failed: $e');
    }
    if (!mounted || request != _gdmSummaryRequest) return;
    setState(() {
      _gdmSummary = summary;
      _loadingGdmSummary = false;
    });
  }

  void _setGcFilter(VoidCallback change) {
    setState(change);
    _loadGcSummary();
  }

  void _setGdmFilter(VoidCallback change) {
    setState(change);
    _loadGdmSummary();
  }

  /// Shown when the totals cover more records than the list has loaded, or could not be loaded.
  Widget _buildTotalsNote({required bool loading, required bool available, required int listed, required int total}) {
    if (loading || (available && total <= listed)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4, left: 2),
      child: Text(
        available
            ? 'Totals cover all $total matching records, but only $listed are loaded in this list. Search by number or party to find the others.'
            : 'Totals cover only the $listed records in this list.',
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
      ),
    );
  }

  Future<void> _loadGdms({String query = ''}) async {
    _loadGdmSummary();
    setState(() {
      _isLoadingGdms = true;
      _gdmError = null;
    });
    try {
      final list = await ApiService.getRecentGdms(page: 1, limit: 150, query: query);
      if (!mounted) return;
      setState(() {
        _gdms = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _gdmError = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _isLoadingGdms = false);
    }
  }

  Future<void> _printGdmFromRegister(Map<String, dynamic> gdm) async {
    final gdmNo = (gdm['gdmNumber'] ?? '').toString();
    if (gdmNo.isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Preparing GDM #$gdmNo PDF...'), duration: const Duration(seconds: 2)),
    );
    try {
      final full = await ApiService.getGdmDetails(gdmNo);
      final bytes = await PdfService.generateGdmsPdf([full], format: 'gdm');
      if (!mounted) return;
      await PrintHelper.printPdf(
        context,
        pdfBytes: bytes,
        fileName: 'GDM_$gdmNo.pdf',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Print failed: $e'), backgroundColor: Colors.red.shade700),
        );
      }
    }
  }

  void _showGdmDetailModal(Map<String, dynamic> gdm) async {
    final gdmNo = (gdm['gdmNumber'] ?? '-').toString();
    Map<String, dynamic> full = gdm;
    try {
      full = await ApiService.getGdmDetails(gdmNo);
    } catch (_) {}
    if (!mounted) return;

    if (MediaQuery.of(context).size.width < 750) {
      _showMobileGdmDetailSheet(full);
      return;
    }

    final gcs = (full['gcs'] is List) ? full['gcs'] as List : const [];
    final vehicleNo = full['vehicle']?['vehicleNumber']?.toString() ?? '-';
    final dest = (full['deliveryAt'] ?? full['toName'] ?? full['destination'] ?? '-').toString();
    final dateStr = full['date'] != null ? full['date'].toString().split('T').first : '-';

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Container(
          width: 680,
          constraints: const BoxConstraints(maxHeight: 620),
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.35)),
                    ),
                    child: Text(
                      'GDM #$gdmNo',
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: Color(0xFF047857)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '$vehicleNo  •  ${full['fromLocation'] ?? 'SIVAKASI'} → $dest',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Color(0xFF0F172A)),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  Text('Date: $dateStr', style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569))),
                  Text('Driver: ${full['driverName'] ?? '-'} (${full['driverPhone'] ?? '-'})', style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569))),
                  Text('Memo: Rs. ${(full['memoAmount'] ?? 0)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
                  Text('Advance: Rs. ${(full['advanceAmount'] ?? 0)}', style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569))),
                  Text('Balance: Rs. ${(full['balanceAmount'] ?? 0)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFFDC2626))),
                  if ((full['cewbNumber']?.toString() ?? '').isNotEmpty)
                    Text('CEWB: ${full['cewbNumber']}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF4338CA))),
                  if ((full['transportThrough']?.toString() ?? '').trim().isNotEmpty)
                    Text(
                      full['transportThrough'] == 'Lorry Supplier' && (full['supplierName']?.toString() ?? '').trim().isNotEmpty
                          ? 'Through: ${full['supplierName']}${(full['supplierPhone']?.toString() ?? '').trim().isNotEmpty ? ' (${full['supplierPhone']})' : ''}'
                          : 'Through: ${full['transportThrough']}',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F766E)),
                    ),
                ],
              ),
              const Divider(height: 20),
              Text(
                'LOADED CONSIGNMENTS (${gcs.length} GCs)',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: gcs.isEmpty
                    ? const Center(child: Text('No GCs attached to this GDM.', style: TextStyle(color: Color(0xFF94A3B8))))
                    : ListView.separated(
                        itemCount: gcs.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final g = gcs[i] as Map;
                          final goods = (g['goods'] is List) ? g['goods'] as List : const [];
                          final arts = goods.fold<int>(0, (s, it) => s + ((it['articleCount'] as num?)?.toInt() ?? 0));
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            title: Text(
                              'GC #${g['gcNumber']}  •  ${g['consignor']?['name'] ?? '-'} → ${g['consignee']?['name'] ?? '-'}',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                            subtitle: Text(
                              'To: ${g['consignee']?['city'] ?? '-'}  |  Art: $arts  |  Godown: ${g['godown'] ?? '-'}  |  ${g['freightType'] ?? ''}',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            trailing: Text(
                              'Rs. ${((g['freightTotal'] as num?) ?? 0).toStringAsFixed(0)}',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ElevatedButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _printGdmFromRegister(full);
                    },
                    icon: const Icon(Icons.print_rounded, size: 16),
                    label: const Text('Print GDM PDF'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0F172A),
                      foregroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _onSearchChanged(String val) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      _loadGcs(query: val.trim());
    });
  }

  void _loadGcs({String query = ''}) {
    setState(() {
      _gcsFuture = ApiService.getGcs(
        query: query,
        limit: 250,
        fromDate: _period.fromDate,
        toDate: _period.toDate,
      );
    });
    _loadGcSummary();
  }

  Color _getPaymentColor(String paymentType) {
    switch (paymentType.toUpperCase()) {
      case 'PAID':
        return const Color(0xFF10B981);
      case 'TO_PAY':
        return const Color(0xFFF59E0B);
      case 'ACCOUNT':
        return const Color(0xFF3B82F6);
      default:
        return const Color(0xFF64748B);
    }
  }

  void _showGcDetailModal(Gc item) {
    if (MediaQuery.of(context).size.width < 750) {
      _showMobileGcDetailSheet(item);
      return;
    }
    final paymentColor = _getPaymentColor(item.paymentType);
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: Container(
          width: 620,
          padding: const EdgeInsets.all(26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2563EB).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF2563EB).withValues(alpha: 0.2)),
                        ),
                        child: Text(
                          item.gcNumber,
                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: Color(0xFF1D4ED8)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: paymentColor.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: paymentColor.withValues(alpha: 0.3)),
                        ),
                        child: Text(
                          item.paymentType.replaceAll('_', ' '),
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: paymentColor),
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (AuthService.isAdmin)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: OutlinedButton.icon(
                            onPressed: () => _showGcLifelineSheet(item.gcNumber),
                            icon: const Icon(Icons.timeline_rounded, size: 15, color: Color(0xFF4F46E5)),
                            label: const Text('Lifeline', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF4F46E5))),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Color(0xFFC7D2FE)),
                              backgroundColor: const Color(0xFFEEF2FF),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              minimumSize: Size.zero,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // Route
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.route_rounded, size: 18, color: Color(0xFF2563EB)),
                    const SizedBox(width: 8),
                    Text(item.fromLocation, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF0F172A))),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8.0),
                      child: Icon(Icons.arrow_forward_rounded, size: 16, color: Color(0xFF94A3B8)),
                    ),
                    Text(
                      item.isTranshipment && (item.transhipmentHub?.isNotEmpty == true)
                          ? '${item.toLocation} (via ${item.transhipmentHub})'
                          : item.toLocation,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF0F172A)),
                    ),
                    const Spacer(),
                    Text(
                      'Date: ${item.date.split('T').first}',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              // Parties
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('CONSIGNOR (SENDER)', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF94A3B8), letterSpacing: 0.5)),
                          const SizedBox(height: 4),
                          Text(item.consignorName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Color(0xFF0F172A))),
                          if (item.senderPhone != null)
                            Text(item.senderPhone!, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('CONSIGNEE (RECEIVER)', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF94A3B8), letterSpacing: 0.5)),
                          const SizedBox(height: 4),
                          Text(item.consigneeName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Color(0xFF0F172A))),
                          if (item.receiverPhone != null)
                            Text(item.receiverPhone!, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // Goods Summary
              if (item.goods.isNotEmpty) ...[
                const Text('GOODS DETAILS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B), letterSpacing: 0.5)),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    children: item.goods.map((g) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3.0),
                      child: Row(
                        children: [
                          Text('${g.articleCount ?? 1}x', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF2563EB))),
                          const SizedBox(width: 8),
                          Expanded(child: Text(g.description, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF334155)))),
                          if (g.hsn != null)
                            Text('HSN: ${g.hsn}', style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8), fontFamily: 'monospace')),
                        ],
                      ),
                    )).toList(),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              // Freight Breakdown
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('TOTAL FREIGHT', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF1E40AF))),
                        Text('₹${item.freightTotal.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Color(0xFF1D4ED8))),
                      ],
                    ),
                    if (item.balanceFreight > 0)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text('BALANCE DUE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFFDC2626))),
                          Text('₹${item.balanceFreight.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Color(0xFFDC2626))),
                        ],
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFA7F3D0)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.check_circle_rounded, size: 14, color: Color(0xFF059669)),
                            SizedBox(width: 4),
                            Text('PAID IN FULL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF059669))),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              // Actions
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF64748B),
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatPill(String label, String value, IconData icon, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 16, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF64748B),
                      letterSpacing: 0.4,
                    ),
                  ),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _normalizePayment(String raw) {
    final s = raw.trim().toUpperCase().replaceAll('.', '').replaceAll(' ', '_');
    if (s.contains('PAID') && !s.contains('TO')) return 'PAID';
    if (s.contains('TO') && s.contains('PAY')) return 'TO_PAY';
    if (s.contains('TBB') || s.contains('ACCOUNT') || s.contains('BILLED')) return 'TBB';
    return s;
  }

  int _totalPkgsForGc(Gc gc) => gc.goods.fold<int>(0, (sum, g) => sum + (g.articleCount ?? 0));

  String? _gdmNumberForGc(Gc gc) {
    final gdm = gc.rawJson?['gdm'];
    if (gdm is Map && gdm['gdmNumber'] != null) {
      return gdm['gdmNumber'].toString();
    }
    return null;
  }

  List<Gc> _applyGcFiltersAndSort(List<Gc> source) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));

    final list = source.where((gc) {
      if (_selectedCompany == 'AP' && !gc.gcNumber.toUpperCase().startsWith('AP')) {
        return false;
      }
      if (_selectedCompany == 'BELL' && gc.gcNumber.toUpperCase().startsWith('AP')) {
        return false;
      }
      if (_selectedFilter != 'ALL' && _normalizePayment(gc.paymentType) != _selectedFilter) {
        return false;
      }
      if (_onlyInGodown && gc.gdmId != null) {
        return false;
      }
      if (_selectedGodown != 'ALL') {
        final bays = gc.godownNames.map((e) => e.toLowerCase()).toSet();
        if (!bays.contains(_selectedGodown.toLowerCase())) {
          return false;
        }
      }
      if (_selectedDateFilter != 'ALL') {
        final parsed = DateTime.tryParse(gc.date)?.toLocal();
        if (parsed == null) return false;
        final gcDay = DateTime(parsed.year, parsed.month, parsed.day);
        if (_selectedDateFilter == 'TODAY' && gcDay != today) return false;
        if (_selectedDateFilter == 'YESTERDAY' && gcDay != yesterday) return false;
        if (_selectedDateFilter == '7D' && today.difference(gcDay).inDays > 7) return false;
        if (_selectedDateFilter == 'CUSTOM' && _customDate != null) {
          final target = DateTime(_customDate!.year, _customDate!.month, _customDate!.day);
          if (gcDay != target) return false;
        }
      }
      return true;
    }).toList();

    list.sort((a, b) {
      int cmp = 0;
      switch (_sortColumn) {
        case 'gcNo':
          cmp = a.gcNumber.compareTo(b.gcNumber);
          break;
        case 'pkgs':
          cmp = _totalPkgsForGc(a).compareTo(_totalPkgsForGc(b));
          break;
        case 'freight':
          cmp = a.freightTotal.compareTo(b.freightTotal);
          break;
        case 'date':
        default:
          cmp = a.date.compareTo(b.date);
          if (cmp == 0) cmp = a.gcNumber.compareTo(b.gcNumber);
          break;
      }
      return _sortAsc ? cmp : -cmp;
    });
    return list;
  }

  void _toggleSort(String column) {
    setState(() {
      if (_sortColumn == column) {
        _sortAsc = !_sortAsc;
      } else {
        _sortColumn = column;
        _sortAsc = column == 'gcNo';
      }
    });
  }

  Map<String, dynamic> _gcToPdfMap(Gc gc) {
    return gc.rawJson ??
        {
          'gcNumber': gc.gcNumber,
          'date': gc.date,
          'consignorName': gc.consignorName,
          'consigneeName': gc.consigneeName,
          'freightTotal': gc.freightTotal,
          'advancePaid': gc.advancePaid,
          'balanceFreight': gc.balanceFreight,
          'freightType': gc.paymentType,
          'privateMark': gc.privateMark,
          'goods': gc.goods
              .map((g) => {
                    'articleCount': g.articleCount,
                    'units': g.units,
                    'description': g.description,
                    'weight': g.weight,
                  })
              .toList(),
        };
  }

  Future<void> _printGcsList(List<Gc> gcs) async {
    if (gcs.isEmpty || _isBulkPrinting) return;
    setState(() => _isBulkPrinting = true);
    try {
      final pdfBytes = await PdfService.generateGcPdf(
        gcs.map(_gcToPdfMap).toList(),
        ['CONSIGNOR COPY', 'CONSIGNEE COPY'],
        paperMode: 'a5',
      );
      if (!mounted) return;
      final fileName = gcs.length == 1 ? '${gcs.first.gcNumber}.pdf' : 'GC_Batch_${gcs.length}.pdf';
      await PrintHelper.printPdf(
        context,
        pdfBytes: pdfBytes,
        fileName: fileName,
        format: PdfPageFormat.a4,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Print failed: $e'), backgroundColor: Colors.red.shade700),
        );
      }
    } finally {
      if (mounted) setState(() => _isBulkPrinting = false);
    }
  }

  Future<void> _openEditGc(Gc gc) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: Text('Edit ${gc.gcNumber}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            backgroundColor: Colors.white,
            foregroundColor: const Color(0xFF0F172A),
            elevation: 0.5,
          ),
          body: GcEntryScreen(initialGc: _gcToPdfMap(gc)),
        ),
      ),
    );
    if (mounted) {
      _loadGcs(query: _searchController.text.trim());
    }
  }

  Future<void> _exportFilteredGcsCsv(List<Gc> gcs) async {
    if (gcs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No GCs to export for current filter.')),
      );
      return;
    }
    String esc(String v) => '"${v.replaceAll('"', '""')}"';
    final buf = StringBuffer();
    buf.writeln('GC No,Date,Company,Consignor,Consignee,Destination,Godown,Packages,Payment,Freight,Balance,Status,EWB No');
    for (final gc in gcs) {
      final comp = gc.gcNumber.toUpperCase().startsWith('AP') ? 'AP' : 'BELL';
      final gdmNo = _gdmNumberForGc(gc);
      final status = gc.gdmId != null ? (gdmNo != null ? 'Dispatched ($gdmNo)' : 'Dispatched') : 'In Godown';
      buf.writeln([
        esc(gc.gcNumber),
        esc(gc.date.split('T').first),
        esc(comp),
        esc(gc.consignorName),
        esc(gc.consigneeName),
        esc(gc.toLocation),
        esc(gc.godownNames.join(' / ')),
        _totalPkgsForGc(gc).toString(),
        esc(gc.paymentType.replaceAll('_', ' ')),
        gc.freightTotal.toStringAsFixed(2),
        gc.balanceFreight.toStringAsFixed(2),
        esc(status),
        esc(gc.ewbNumber ?? ''),
      ].join(','));
    }
    final bytes = Uint8List.fromList(utf8.encode(buf.toString()));
    final todayTag = DateTime.now().toIso8601String().split('T').first;
    await Printing.sharePdf(bytes: bytes, filename: 'GC_Register_$todayTag.csv');
  }

  Widget _sortableHeader(String title, String colKey, {TextAlign align = TextAlign.left}) {
    final active = _sortColumn == colKey;
    return InkWell(
      onTap: () => _toggleSort(colKey),
      child: Row(
        mainAxisAlignment: align == TextAlign.right ? MainAxisAlignment.end : MainAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: active ? const Color(0xFF1D4ED8) : const Color(0xFF475569),
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(width: 2),
          Icon(
            active
                ? (_sortAsc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded)
                : Icons.unfold_more_rounded,
            size: 13,
            color: active ? const Color(0xFF1D4ED8) : const Color(0xFF94A3B8),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isMobile = MediaQuery.of(context).size.width < 750;
    final Widget tabSwitcher = SegmentedButton<int>(
      segments: const [
        ButtonSegment(
          value: 0,
          icon: Icon(Icons.receipt_long_rounded, size: 15),
          label: Text('GC Register', style: TextStyle(fontSize: 12.5)),
        ),
        ButtonSegment(
          value: 1,
          icon: Icon(Icons.local_shipping_rounded, size: 15),
          label: Text('GDM Register', style: TextStyle(fontSize: 12.5)),
        ),
      ],
      selected: {_activeTab},
      onSelectionChanged: (s) {
        final next = s.first;
        setState(() => _activeTab = next);
        if (next == 1 && _gdms.isEmpty && !_isLoadingGdms) {
          _loadGdms(query: _gdmSearchController.text.trim());
        }
      },
    );
    final Widget refreshButton = Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: IconButton(
        visualDensity: isMobile ? VisualDensity.compact : VisualDensity.standard,
        icon: const Icon(Icons.refresh_rounded, color: Color(0xFF2563EB)),
        onPressed: () {
          if (_activeTab == 0) {
            _loadGcs(query: _searchController.text);
          } else {
            _loadGdms(query: _gdmSearchController.text.trim());
          }
        },
        tooltip: 'Refresh Register',
      ),
    );

    return Padding(
      padding: isMobile
          ? const EdgeInsets.fromLTRB(10, 8, 10, 8)
          : const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Bar: Ultra-slim 1-row R1 bar on mobile (AppBar already shows title), full header on desktop
          if (isMobile)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  if (AuthService.hasModule('gdm'))
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE2E8F0),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final tab in const [(0, 'GCs'), (1, 'GDMs')])
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                setState(() => _activeTab = tab.$1);
                                if (tab.$1 == 1 && _gdms.isEmpty && !_isLoadingGdms) {
                                  _loadGdms(query: _gdmSearchController.text.trim());
                                }
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 140),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                decoration: BoxDecoration(
                                  color: _activeTab == tab.$1 ? Colors.white : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                  boxShadow: _activeTab == tab.$1
                                      ? [BoxShadow(color: const Color(0xFF0F172A).withValues(alpha: 0.08), blurRadius: 4, offset: const Offset(0, 1))]
                                      : null,
                                ),
                                child: Text(
                                  tab.$2,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: _activeTab == tab.$1 ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    )
                  else
                    const Text(
                      'GC Register',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                    ),
                  const Spacer(),
                  if (_activeTab == 0)
                    InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () => setState(() => _showMobileGcFilters = !_showMobileGcFilters),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: (_showMobileGcFilters || _activeGcFilterCount > 0)
                              ? const Color(0xFFEEF2FF)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: (_showMobileGcFilters || _activeGcFilterCount > 0)
                                ? const Color(0xFF4F46E5)
                                : const Color(0xFFE2E8F0),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _showMobileGcFilters ? Icons.expand_less_rounded : Icons.tune_rounded,
                              size: 15,
                              color: (_showMobileGcFilters || _activeGcFilterCount > 0)
                                  ? const Color(0xFF4F46E5)
                                  : const Color(0xFF334155),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              _activeGcFilterCount > 0 ? 'Filter ($_activeGcFilterCount)' : 'Filter',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: (_showMobileGcFilters || _activeGcFilterCount > 0)
                                    ? const Color(0xFF4F46E5)
                                    : const Color(0xFF334155),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(width: 6),
                  InkWell(
                    borderRadius: BorderRadius.circular(9),
                    onTap: () {
                      if (_activeTab == 0) {
                        _loadGcs(query: _searchController.text);
                      } else {
                        _loadGdms(query: _gdmSearchController.text.trim());
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: const Icon(Icons.refresh_rounded, size: 17, color: Color(0xFF2563EB)),
                    ),
                  ),
                ],
              ),
            )
          else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF2563EB).withValues(alpha: 0.35),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Icon(
                    _activeTab == 0 ? Icons.receipt_long_rounded : Icons.local_shipping_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _activeTab == 0 ? 'Consignment Register (GC)' : 'Dispatch Manifest Register (GDM)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                          letterSpacing: -0.4,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _activeTab == 0
                            ? 'Live ledger of goods receipt notes, payment states & route consignments'
                            : 'Live ledger of lorry manifests, loaded GCs, memo freight & dispatch status',
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.blueGrey.shade600,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                if (AuthService.hasModule('gdm')) ...[
                  tabSwitcher,
                  const SizedBox(width: 12),
                ],
                refreshButton,
              ],
            ),
          ),

          if (_activeTab == 1 && AuthService.hasModule('gdm'))
            Expanded(child: _buildGdmRegisterBody())
          else ...[
          // Live Stats KPI Row (4 slim pills: GCs, Packages, Freight, Balance)
          FutureBuilder<List<Gc>>(
            future: _gcsFuture,
            builder: (context, snapshot) {
              if (!snapshot.hasData || snapshot.data!.isEmpty) {
                return const SizedBox.shrink();
              }
              final gcs = _applyGcFiltersAndSort(snapshot.data!);
              final sum = _gcSummary;
              final totalCount = (sum?['totalGcs'] as num?)?.toInt() ?? gcs.length;
              final totalPkgs = (sum?['totalPackages'] as num?)?.toInt() ??
                  gcs.fold<int>(0, (acc, item) => acc + _totalPkgsForGc(item));
              final totalFreight = (sum?['totalFreight'] as num?)?.toDouble() ??
                  gcs.fold<double>(0, (acc, item) => acc + item.freightTotal);
              final totalBalance = (sum?['totalBalance'] as num?)?.toDouble() ??
                  gcs.fold<double>(0, (acc, item) => acc + item.balanceFreight);
              String show(String value) => _loadingGcSummary ? '…' : value;

              return Container(
                margin: EdgeInsets.only(bottom: isMobile ? 6 : 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    isMobile
                    ? Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              show('$totalCount GCs  ·  $totalPkgs Pkgs'),
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF64748B),
                              ),
                            ),
                            Text(
                              show('₹${totalFreight.toStringAsFixed(0)}${totalBalance > 0 ? '  ·  Bal ₹${totalBalance.toStringAsFixed(0)}' : ''}'),
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ],
                        ),
                      )
                    : Row(
                        children: [
                          _buildStatPill('TOTAL GCs', show('$totalCount'), Icons.receipt_long_rounded, const Color(0xFF2563EB)),
                          const SizedBox(width: 10),
                          _buildStatPill('TOTAL PKGS', show('$totalPkgs'), Icons.inventory_2_rounded, const Color(0xFF7C3AED)),
                          const SizedBox(width: 10),
                          _buildStatPill('TOTAL FREIGHT', show('₹${totalFreight.toStringAsFixed(0)}'), Icons.currency_rupee_rounded, const Color(0xFF059669)),
                          const SizedBox(width: 10),
                          _buildStatPill('BALANCE DUE', show('₹${totalBalance.toStringAsFixed(0)}'), Icons.pending_actions_rounded, const Color(0xFFE11D48)),
                        ],
                      ),
                    _buildTotalsNote(
                      loading: _loadingGcSummary || snapshot.connectionState == ConnectionState.waiting,
                      available: sum != null,
                      listed: gcs.length,
                      total: totalCount,
                    ),
                  ],
                ),
              );
            },
          ),

          // Compact Search & Filter Toolbar (Borderless clean stack on mobile, card on desktop)
          Container(
            padding: isMobile ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: isMobile
                ? null
                : BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isMobile)
                  SizedBox(
                    height: 38,
                    child: TextField(
                      controller: _searchController,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      decoration: InputDecoration(
                        hintText: 'Search GC #, Party, EWB…',
                        hintStyle: TextStyle(color: Colors.blueGrey.shade400, fontWeight: FontWeight.normal, fontSize: 12.5),
                        prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF4F46E5), size: 18),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                icon: const Icon(Icons.close_rounded, size: 16, color: Color(0xFF64748B)),
                                onPressed: () {
                                  _searchController.clear();
                                  _loadGcs(query: '');
                                  setState(() {});
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.5),
                        ),
                      ),
                      onChanged: (v) {
                        setState(() {});
                        _onSearchChanged(v);
                      },
                    ),
                  ),
                if (isMobile) ...[
                  const SizedBox(height: 7),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _buildR1QuickChip(
                          label: 'All',
                          selected: _selectedFilter == 'ALL' && _selectedCompany == 'ALL' && _selectedDateFilter == 'ALL',
                          onTap: () => _setGcFilter(() {
                            _selectedFilter = 'ALL';
                            _selectedCompany = 'ALL';
                            _selectedDateFilter = 'ALL';
                          }),
                        ),
                        const SizedBox(width: 6),
                        _buildR1QuickChip(
                          label: 'Today',
                          selected: _selectedDateFilter == 'TODAY',
                          onTap: () => _setGcFilter(() => _selectedDateFilter = _selectedDateFilter == 'TODAY' ? 'ALL' : 'TODAY'),
                        ),
                        const SizedBox(width: 6),
                        _buildR1QuickChip(
                          label: 'AP',
                          selected: _selectedCompany == 'AP',
                          onTap: () => _setGcFilter(() => _selectedCompany = _selectedCompany == 'AP' ? 'ALL' : 'AP'),
                        ),
                        const SizedBox(width: 6),
                        _buildR1QuickChip(
                          label: 'BELL',
                          selected: _selectedCompany == 'BELL',
                          onTap: () => _setGcFilter(() => _selectedCompany = _selectedCompany == 'BELL' ? 'ALL' : 'BELL'),
                        ),
                        const SizedBox(width: 6),
                        _buildR1QuickChip(
                          label: 'To Pay',
                          selected: _selectedFilter == 'TO_PAY',
                          onTap: () => _setGcFilter(() => _selectedFilter = _selectedFilter == 'TO_PAY' ? 'ALL' : 'TO_PAY'),
                        ),
                        const SizedBox(width: 6),
                        _buildR1QuickChip(
                          label: 'Paid',
                          selected: _selectedFilter == 'PAID',
                          onTap: () => _setGcFilter(() => _selectedFilter = _selectedFilter == 'PAID' ? 'ALL' : 'PAID'),
                        ),
                        const SizedBox(width: 6),
                        _buildR1QuickChip(
                          label: 'TBB',
                          selected: _selectedFilter == 'TBB',
                          onTap: () => _setGcFilter(() => _selectedFilter = _selectedFilter == 'TBB' ? 'ALL' : 'TBB'),
                        ),
                      ],
                    ),
                  ),
                ],
                if (!isMobile || _showMobileGcFilters) ...[
                  if (isMobile) const SizedBox(height: 8),
                  // Row 1: Search (desktop) + Company Toggle + Date Filter + Export CSV
                  PeriodFilterBar(
                    selection: _period,
                    accentColor: const Color(0xFF2563EB),
                    onChanged: (next) {
                      setState(() => _period = next);
                      _loadGcs(query: _searchController.text.trim());
                    },
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (!isMobile)
                        SizedBox(
                          width: 310,
                          height: 36,
                          child: TextField(
                            controller: _searchController,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            decoration: InputDecoration(
                              hintText: 'Search GC #, Consignor, Consignee, EWB...',
                              hintStyle: TextStyle(color: Colors.blueGrey.shade400, fontWeight: FontWeight.normal, fontSize: 12.5),
                              prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF2563EB), size: 18),
                              suffixIcon: _searchController.text.isNotEmpty
                                  ? IconButton(
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      icon: const Icon(Icons.close_rounded, size: 16, color: Color(0xFF64748B)),
                                      onPressed: () {
                                        _searchController.clear();
                                        _loadGcs(query: '');
                                        setState(() {});
                                      },
                                    )
                                  : null,
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
                              ),
                            ),
                            onChanged: (v) {
                              setState(() {});
                              _onSearchChanged(v);
                            },
                          ),
                        ),
                    // Company Segmented Pills (ALL | AP | BELL)
                    Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: ['ALL', 'AP', 'BELL'].map((c) {
                          final active = _selectedCompany == c;
                          return InkWell(
                            onTap: () => _setGcFilter(() => _selectedCompany = c),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: active ? const Color(0xFF1D4ED8) : Colors.transparent,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                c,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: active ? Colors.white : const Color(0xFF475569),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    // Date Filter Pills
                    Wrap(
                      spacing: 4,
                      children: [
                        for (final entry in const [
                          ['ALL', 'All Dates'],
                          ['TODAY', 'Today'],
                          ['YESTERDAY', 'Yesterday'],
                          ['7D', '7 Days'],
                        ])
                          ChoiceChip(
                            label: Text(
                              entry[1],
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: _selectedDateFilter == entry[0] ? FontWeight.w800 : FontWeight.w600,
                                color: _selectedDateFilter == entry[0] ? Colors.white : const Color(0xFF475569),
                              ),
                            ),
                            selected: _selectedDateFilter == entry[0],
                            selectedColor: const Color(0xFF0F172A),
                            backgroundColor: const Color(0xFFF1F5F9),
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => _setGcFilter(() {
                              _selectedDateFilter = entry[0];
                              _customDate = null;
                            }),
                          ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _customDate ?? DateTime.now(),
                              firstDate: DateTime(2024),
                              lastDate: DateTime.now(),
                            );
                            if (picked != null) {
                              _setGcFilter(() {
                                _customDate = picked;
                                _selectedDateFilter = 'CUSTOM';
                              });
                            }
                          },
                          icon: const Icon(Icons.calendar_today_rounded, size: 13),
                          label: Text(
                            _selectedDateFilter == 'CUSTOM' && _customDate != null
                                ? '${_customDate!.day.toString().padLeft(2, '0')}/${_customDate!.month.toString().padLeft(2, '0')}/${_customDate!.year}'
                                : 'Pick Date',
                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                          ),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: _selectedDateFilter == 'CUSTOM' ? const Color(0xFFEEF2FF) : Colors.white,
                            foregroundColor: _selectedDateFilter == 'CUSTOM' ? const Color(0xFF1D4ED8) : const Color(0xFF475569),
                            side: BorderSide(color: _selectedDateFilter == 'CUSTOM' ? const Color(0xFF2563EB) : const Color(0xFFCBD5E1)),
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ],
                    ),
                    // Export Filtered CSV
                    FutureBuilder<List<Gc>>(
                      future: _gcsFuture,
                      builder: (context, snap) {
                        final list = snap.hasData ? _applyGcFiltersAndSort(snap.data!) : <Gc>[];
                        return OutlinedButton.icon(
                          onPressed: list.isEmpty ? null : () => _exportFilteredGcsCsv(list),
                          icon: const Icon(Icons.download_rounded, size: 14),
                          label: const Text('Export CSV', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF047857),
                            backgroundColor: const Color(0xFFECFDF5),
                            side: const BorderSide(color: Color(0xFFA7F3D0)),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // Row 2: Payment + Godown + In Godown Only + Bulk Print Selected
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final entry in const [
                      ['ALL', 'All Pay'],
                      ['TO_PAY', 'To Pay'],
                      ['PAID', 'Paid'],
                      ['TBB', 'T.B.B.'],
                    ])
                      ChoiceChip(
                        label: Text(
                          entry[1],
                          style: TextStyle(
                            fontWeight: _selectedFilter == entry[0] ? FontWeight.w800 : FontWeight.w600,
                            fontSize: 11.5,
                            color: _selectedFilter == entry[0] ? Colors.white : const Color(0xFF475569),
                          ),
                        ),
                        selected: _selectedFilter == entry[0],
                        selectedColor: const Color(0xFF2563EB),
                        backgroundColor: const Color(0xFFF1F5F9),
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => _setGcFilter(() => _selectedFilter = entry[0]),
                      ),
                    const SizedBox(width: 4),
                    ...['ALL', ..._godownOptions].map((g) {
                      final isSelected = _selectedGodown == g;
                      return ChoiceChip(
                        label: Text(
                          g == 'ALL' ? 'All Godowns' : g,
                          style: TextStyle(
                            fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                            fontSize: 11.5,
                            color: isSelected ? Colors.white : const Color(0xFF0F766E),
                          ),
                        ),
                        selected: isSelected,
                        selectedColor: const Color(0xFF0D9488),
                        backgroundColor: const Color(0xFFF0FDFA),
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => _setGcFilter(() => _selectedGodown = g),
                      );
                    }),
                    FilterChip(
                      label: Text(
                        'In Godown Only',
                        style: TextStyle(
                          fontWeight: _onlyInGodown ? FontWeight.w800 : FontWeight.w600,
                          fontSize: 11.5,
                          color: _onlyInGodown ? Colors.white : const Color(0xFF9A3412),
                        ),
                      ),
                      selected: _onlyInGodown,
                      selectedColor: const Color(0xFFEA580C),
                      backgroundColor: const Color(0xFFFFF7ED),
                      checkmarkColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                      onSelected: (v) => _setGcFilter(() => _onlyInGodown = v),
                    ),
                    if (_selectedGcNumbers.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      FutureBuilder<List<Gc>>(
                        future: _gcsFuture,
                        builder: (context, snap) {
                          final selectedGcs = (snap.data ?? [])
                              .where((g) => _selectedGcNumbers.contains(g.gcNumber))
                              .toList();
                          return ElevatedButton.icon(
                            onPressed: _isBulkPrinting || selectedGcs.isEmpty
                                ? null
                                : () => _printGcsList(selectedGcs),
                            icon: _isBulkPrinting
                                ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                : const Icon(Icons.print_rounded, size: 14),
                            label: Text('Print Selected (${_selectedGcNumbers.length})', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF4F46E5),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          );
                        },
                      ),
                      TextButton(
                        onPressed: () => setState(() => _selectedGcNumbers.clear()),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('Clear', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ],
                ),
                ],
              ],
            ),
          ),

          // List View
          Expanded(
            child: FutureBuilder<List<Gc>>(
              future: _gcsFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator(color: Color(0xFF2563EB)));
                } else if (snapshot.hasError) {
                  return Container(
                    padding: const EdgeInsets.all(24.0),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Center(
                      child: Text(
                        'Error loading GCs: ${snapshot.error}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold),
                      ),
                    ),
                  );
                } else if (!snapshot.hasData || snapshot.data!.isEmpty) {
                  return Container(
                    padding: const EdgeInsets.all(32.0),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: const Center(
                      child: Text('No Goods Consignments found in register',
                          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 15, fontWeight: FontWeight.w600)),
                    ),
                  );
                }

                final filteredList = _applyGcFiltersAndSort(snapshot.data!);

                if (filteredList.isEmpty) {
                  return Container(
                    padding: const EdgeInsets.all(32.0),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: const Center(
                      child: Text('No matching GCs for selected filter', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.w600)),
                    ),
                  );
                }

                return LayoutBuilder(
                  builder: (context, tableConstraints) {
                    final isDesktopTable = tableConstraints.maxWidth >= 780;
                    if (!isDesktopTable) {
                      return RefreshIndicator(
                        onRefresh: () async {
                          _loadGcs(query: _searchController.text.trim());
                          await _gcsFuture;
                        },
                        child: ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          itemCount: filteredList.length,
                        itemBuilder: (context, index) {
                          final item = filteredList[index];
                          return _buildR1MobileGcCard(item);
                        },
                      ),
                      );
                    }

                    // Polished Desktop Ledger Table (Sticky Sortable Header + Checkboxes + Status + 1-Click Actions)
                    final allVisibleSelected = filteredList.isNotEmpty &&
                        filteredList.every((g) => _selectedGcNumbers.contains(g.gcNumber));
                    return Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          // Sticky Table Header
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: const BoxDecoration(
                              color: Color(0xFFF8FAFC),
                              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                            ),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 28,
                                  child: Checkbox(
                                    value: allVisibleSelected,
                                    visualDensity: VisualDensity.compact,
                                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    onChanged: (checked) {
                                      setState(() {
                                        if (checked == true) {
                                          for (final g in filteredList) {
                                            _selectedGcNumbers.add(g.gcNumber);
                                          }
                                        } else {
                                          for (final g in filteredList) {
                                            _selectedGcNumbers.remove(g.gcNumber);
                                          }
                                        }
                                      });
                                    },
                                  ),
                                ),
                                const SizedBox(width: 6),
                                SizedBox(
                                  width: 118,
                                  child: _sortableHeader('GC NO / DATE', 'gcNo'),
                                ),
                                const SizedBox(width: 8),
                                const Expanded(
                                  flex: 3,
                                  child: Text('CONSIGNOR', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                                const SizedBox(width: 8),
                                const Expanded(
                                  flex: 3,
                                  child: Text('CONSIGNEE / DEST', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                                const SizedBox(width: 8),
                                const SizedBox(
                                  width: 84,
                                  child: Text('GODOWN', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                                const SizedBox(width: 8),
                                const SizedBox(
                                  width: 102,
                                  child: Text('STATUS / GDM', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 52,
                                  child: _sortableHeader('PKGS', 'pkgs', align: TextAlign.right),
                                ),
                                const SizedBox(width: 8),
                                const SizedBox(
                                  width: 78,
                                  child: Text('PAYMENT', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 102,
                                  child: _sortableHeader('FREIGHT', 'freight', align: TextAlign.right),
                                ),
                                const SizedBox(width: 8),
                                const SizedBox(
                                  width: 68,
                                  child: Text('ACTIONS', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                              ],
                            ),
                          ),
                          // Scrollable Table Rows (Smooth Mouse-Wheel + Always-Visible Scrollbar)
                          Expanded(
                            child: SmoothMouseScroll(
                              controller: _gcListScrollController,
                              child: ListView.separated(
                                controller: _gcListScrollController,
                                itemCount: filteredList.length,
                              separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                              itemBuilder: (context, index) {
                                final item = filteredList[index];
                                final paymentColor = _getPaymentColor(item.paymentType);
                                final totalPkgs = _totalPkgsForGc(item);
                                final dateShort = item.date.split('T').first;
                                final isEven = index.isEven;
                                final isChecked = _selectedGcNumbers.contains(item.gcNumber);
                                final gdmNo = _gdmNumberForGc(item);
                                final isDispatched = item.gdmId != null;

                                return Material(
                                  color: isChecked
                                      ? const Color(0xFFEEF2FF)
                                      : (isEven ? Colors.white : const Color(0xFFFAFBFC)),
                                  child: InkWell(
                                    onTap: () => _showGcDetailModal(item),
                                    hoverColor: const Color(0xFFEEF2FF).withValues(alpha: 0.6),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                      child: Row(
                                        children: [
                                          SizedBox(
                                            width: 28,
                                            child: Checkbox(
                                              value: isChecked,
                                              visualDensity: VisualDensity.compact,
                                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              onChanged: (v) {
                                                setState(() {
                                                  if (v == true) {
                                                    _selectedGcNumbers.add(item.gcNumber);
                                                  } else {
                                                    _selectedGcNumbers.remove(item.gcNumber);
                                                  }
                                                });
                                              },
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          SizedBox(
                                            width: 118,
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  item.gcNumber,
                                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF1D4ED8), fontFamily: 'monospace'),
                                                ),
                                                Text(
                                                  dateShort,
                                                  style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            flex: 3,
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  item.consignorName,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: Color(0xFF0F172A)),
                                                ),
                                                if (item.ewbNumber != null && item.ewbNumber!.trim().isNotEmpty)
                                                  Text(
                                                    'EWB: ${item.ewbNumber}',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontFamily: 'monospace'),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            flex: 3,
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  item.consigneeName,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: Color(0xFF0F172A)),
                                                ),
                                                Row(
                                                  children: [
                                                    Flexible(
                                                      child: Text(
                                                        item.toLocation,
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                                                      ),
                                                    ),
                                                    if (item.isTranshipment && (item.transhipmentHub?.isNotEmpty == true)) ...[
                                                      const SizedBox(width: 5),
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                        decoration: BoxDecoration(
                                                          color: const Color(0xFFFEF3C7),
                                                          borderRadius: BorderRadius.circular(4),
                                                          border: Border.all(color: const Color(0xFFFDE68A)),
                                                        ),
                                                        child: Text(
                                                          'VIA ${item.transhipmentHub}',
                                                          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF92400E)),
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          SizedBox(
                                            width: 84,
                                            child: item.godownNames.isNotEmpty
                                                ? Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: const Color(0xFFF0FDFA),
                                                      borderRadius: BorderRadius.circular(5),
                                                      border: Border.all(color: const Color(0xFF99F6E4)),
                                                    ),
                                                    child: Text(
                                                      item.godownNames.join(', '),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF0F766E)),
                                                    ),
                                                  )
                                                : const Text('-', style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8))),
                                          ),
                                          const SizedBox(width: 8),
                                          SizedBox(
                                            width: 102,
                                            child: Center(
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                                                decoration: BoxDecoration(
                                                  color: isDispatched ? const Color(0xFFECFDF5) : const Color(0xFFFFF7ED),
                                                  borderRadius: BorderRadius.circular(5),
                                                  border: Border.all(
                                                    color: isDispatched ? const Color(0xFFA7F3D0) : const Color(0xFFFED7AA),
                                                  ),
                                                ),
                                                child: Text(
                                                  isDispatched ? (gdmNo ?? 'DISPATCHED') : 'IN GODOWN',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w800,
                                                    color: isDispatched ? const Color(0xFF047857) : const Color(0xFFC2410C),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          SizedBox(
                                            width: 52,
                                            child: Text(
                                              totalPkgs > 0 ? '$totalPkgs' : '-',
                                              textAlign: TextAlign.right,
                                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: Color(0xFF1E293B)),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          SizedBox(
                                            width: 78,
                                            child: Center(
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                                                decoration: BoxDecoration(
                                                  color: paymentColor.withValues(alpha: 0.1),
                                                  borderRadius: BorderRadius.circular(5),
                                                  border: Border.all(color: paymentColor.withValues(alpha: 0.3)),
                                                ),
                                                child: Text(
                                                  item.paymentType.replaceAll('_', ' '),
                                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: paymentColor),
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          SizedBox(
                                            width: 102,
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.end,
                                              children: [
                                                Text(
                                                  '₹${item.freightTotal.toStringAsFixed(0)}',
                                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF0F172A)),
                                                ),
                                                if (item.balanceFreight > 0)
                                                  Text(
                                                    'Bal ₹${item.balanceFreight.toStringAsFixed(0)}',
                                                    style: const TextStyle(color: Color(0xFFDC2626), fontSize: 10, fontWeight: FontWeight.w800),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          SizedBox(
                                            width: 68,
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                IconButton(
                                                  padding: EdgeInsets.zero,
                                                  constraints: const BoxConstraints(),
                                                  tooltip: 'Print GC (Consignor + Consignee)',
                                                  icon: const Icon(Icons.print_rounded, size: 17, color: Color(0xFF0F172A)),
                                                  onPressed: () => _printGcsList([item]),
                                                ),
                                                const SizedBox(width: 10),
                                                IconButton(
                                                  padding: EdgeInsets.zero,
                                                  constraints: const BoxConstraints(),
                                                  tooltip: 'Edit GC',
                                                  icon: const Icon(Icons.edit_outlined, size: 17, color: Color(0xFF4F46E5)),
                                                  onPressed: () => _openEditGc(item),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
          ],
        ],
      ),
    );
  }

  Widget _buildGdmRegisterBody() {
    final now = DateTime.now();
    final filtered = _gdms.where((g) {
      final st = (g['status'] ?? 'Created').toString();
      if (_gdmStatusFilter != 'ALL' && st.toLowerCase() != _gdmStatusFilter.toLowerCase()) {
        return false;
      }
      if (_gdmDateFilter != 'ALL' && g['date'] != null) {
        final dt = DateTime.tryParse(g['date'].toString())?.toLocal();
        if (dt != null) {
          final diffDays = DateTime(now.year, now.month, now.day)
              .difference(DateTime(dt.year, dt.month, dt.day))
              .inDays;
          if (_gdmDateFilter == 'TODAY' && diffDays != 0) return false;
          if (_gdmDateFilter == '7D' && diffDays > 7) return false;
          if (_gdmDateFilter == '30D' && diffDays > 30) return false;
        }
      }
      return true;
    }).toList();

    int totalGcs = 0;
    double totalMemo = 0;
    double totalBalance = 0;
    for (final g in filtered) {
      final gcs = g['gcs'] is List ? g['gcs'] as List : const [];
      totalGcs += gcs.length;
      totalMemo += ((g['memoAmount'] as num?) ?? 0).toDouble();
      totalBalance += ((g['balanceAmount'] as num?) ?? 0).toDouble();
    }

    final sum = _gdmSummary;
    final int totalGdms = (sum?['totalGdms'] as num?)?.toInt() ?? filtered.length;
    totalGcs = (sum?['totalGcs'] as num?)?.toInt() ?? totalGcs;
    totalMemo = (sum?['totalMemo'] as num?)?.toDouble() ?? totalMemo;
    totalBalance = (sum?['totalBalance'] as num?)?.toDouble() ?? totalBalance;
    String show(String value) => _loadingGdmSummary ? '…' : value;

    final bool isMobile = MediaQuery.of(context).size.width < 750;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Live Filtered KPI Row (Slim 1-line strip on mobile, 4-col on desktop)
        Padding(
          padding: EdgeInsets.only(bottom: isMobile ? 8 : 16),
          child: isMobile
              ? _buildMobileKpiStrip([
                  (label: 'GDMs', value: show('$totalGdms'), color: const Color(0xFF059669)),
                  (label: 'GCs', value: show('$totalGcs'), color: const Color(0xFF2563EB)),
                  (label: 'MEMO', value: show('₹${totalMemo.toStringAsFixed(0)}'), color: const Color(0xFF0F172A)),
                  (label: 'BAL', value: show('₹${totalBalance.toStringAsFixed(0)}'), color: const Color(0xFFD97706)),
                ])
              : Row(
                  children: [
                    _buildStatPill('TOTAL GDMS', show('$totalGdms'), Icons.local_shipping_rounded, const Color(0xFF059669)),
                    const SizedBox(width: 14),
                    _buildStatPill('LOADED GCS', show('$totalGcs'), Icons.inventory_2_rounded, const Color(0xFF2563EB)),
                    const SizedBox(width: 14),
                    _buildStatPill('MEMO FREIGHT', show('₹${totalMemo.toStringAsFixed(0)}'), Icons.payments_rounded, const Color(0xFF0F172A)),
                    const SizedBox(width: 14),
                    _buildStatPill('BALANCE', show('₹${totalBalance.toStringAsFixed(0)}'), Icons.account_balance_wallet_rounded, const Color(0xFFD97706)),
                  ],
                ),
        ),

        _buildTotalsNote(
          loading: _loadingGdmSummary || _isLoadingGdms,
          available: sum != null,
          listed: filtered.length,
          total: totalGdms,
        ),

        // Search & Filter Bar (Collapsible on mobile)
        Container(
          padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 14, vertical: isMobile ? 8 : 14),
          margin: EdgeInsets.only(bottom: isMobile ? 8 : 16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isMobile)
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 36,
                        child: TextField(
                          controller: _gdmSearchController,
                          onChanged: (v) {
                            setState(() {});
                            _onGdmSearchChanged(v);
                          },
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          decoration: InputDecoration(
                            hintText: 'Search GDM #, Vehicle, Driver...',
                            prefixIcon: const Icon(Icons.search_rounded, size: 18),
                            suffixIcon: _gdmSearchController.text.isNotEmpty
                                ? IconButton(
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                    icon: const Icon(Icons.close_rounded, size: 16, color: Color(0xFF64748B)),
                                    onPressed: () {
                                      _gdmSearchController.clear();
                                      _loadGdms(query: '');
                                      setState(() {});
                                    },
                                  )
                                : null,
                            isDense: true,
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _showMobileGdmFilters = !_showMobileGdmFilters),
                      icon: Icon(
                        _showMobileGdmFilters ? Icons.expand_less_rounded : Icons.tune_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _activeGdmFilterCount > 0 ? 'Filters ($_activeGdmFilterCount)' : 'Filters',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: (_showMobileGdmFilters || _activeGdmFilterCount > 0)
                            ? const Color(0xFF047857)
                            : const Color(0xFF334155),
                        backgroundColor: (_showMobileGdmFilters || _activeGdmFilterCount > 0)
                            ? const Color(0xFFECFDF5)
                            : const Color(0xFFF8FAFC),
                        side: BorderSide(
                          color: (_showMobileGdmFilters || _activeGdmFilterCount > 0)
                              ? const Color(0xFF059669)
                              : const Color(0xFFCBD5E1),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ],
                ),
              if (!isMobile || _showMobileGdmFilters) ...[
                if (isMobile) const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (!isMobile)
                      SizedBox(
                        width: 320,
                        child: TextField(
                          controller: _gdmSearchController,
                          onChanged: (v) {
                            setState(() {});
                            _onGdmSearchChanged(v);
                          },
                          decoration: InputDecoration(
                            hintText: 'Search GDM #, Vehicle, Driver, Destination...',
                            prefixIcon: const Icon(Icons.search_rounded, size: 19),
                            suffixIcon: _gdmSearchController.text.isNotEmpty
                                ? IconButton(
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                    icon: const Icon(Icons.close_rounded, size: 16, color: Color(0xFF64748B)),
                                    onPressed: () {
                                      _gdmSearchController.clear();
                                      _loadGdms(query: '');
                                      setState(() {});
                                    },
                                  )
                                : null,
                            isDense: true,
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                            ),
                          ),
                        ),
                      ),
                    DropdownButton<String>(
                      value: _gdmStatusFilter,
                      isDense: isMobile,
                      items: const [
                        DropdownMenuItem(value: 'ALL', child: Text('All Status')),
                        DropdownMenuItem(value: 'Created', child: Text('Created')),
                        DropdownMenuItem(value: 'In Transit', child: Text('In Transit')),
                        DropdownMenuItem(value: 'Delivered', child: Text('Delivered')),
                      ],
                      onChanged: (v) {
                        if (v != null) _setGdmFilter(() => _gdmStatusFilter = v);
                      },
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final opt in const [
                          ('ALL', 'All Dates'),
                          ('TODAY', 'Today'),
                          ('7D', '7 Days'),
                          ('30D', '30 Days'),
                        ])
                          ChoiceChip(
                            label: Text(opt.$2, style: TextStyle(fontSize: isMobile ? 11.5 : 12.5)),
                            visualDensity: isMobile ? VisualDensity.compact : VisualDensity.standard,
                            selected: _gdmDateFilter == opt.$1,
                            onSelected: (_) => _setGdmFilter(() => _gdmDateFilter = opt.$1),
                          ),
                      ],
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),

        // GDM List (Mobile Cards with Pull-to-Refresh vs Desktop 6-Column Table)
        Expanded(
          child: _isLoadingGdms
              ? const Center(child: CircularProgressIndicator())
              : _gdmError != null
                  ? Center(child: Text('Error: $_gdmError', style: const TextStyle(color: Colors.red)))
                  : filtered.isEmpty
                      ? const Center(
                          child: Text(
                            'No GDMs found matching your filters.',
                            style: TextStyle(fontSize: 15, color: Color(0xFF64748B)),
                          ),
                        )
                      : isMobile
                          ? RefreshIndicator(
                              onRefresh: () => _loadGdms(query: _gdmSearchController.text.trim()),
                              child: ListView.separated(
                                physics: const AlwaysScrollableScrollPhysics(),
                                controller: _gdmListScrollController,
                                itemCount: filtered.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (_, idx) {
                                final g = filtered[idx];
                                final gdmNo = (g['gdmNumber'] ?? '-').toString();
                                final vehicleNo = g['vehicle']?['vehicleNumber']?.toString() ?? '-';
                                final driver = (g['driverName'] ?? '-').toString();
                                final fromLoc = (g['fromLocation'] ?? 'SIVAKASI').toString();
                                final dest = (g['deliveryAt'] ?? g['toName'] ?? g['destination'] ?? '-').toString();
                                final status = (g['status'] ?? 'Created').toString();
                                final dateStr = g['date'] != null ? g['date'].toString().split('T').first : '-';
                                final gcCount = (g['gcs'] is List) ? (g['gcs'] as List).length : 0;
                                final memo = ((g['memoAmount'] as num?) ?? 0).toDouble();
                                final bal = ((g['balanceAmount'] as num?) ?? 0).toDouble();
                                final cewb = (g['cewbNumber'] ?? '').toString().trim();

                                final statusColor = status == 'Delivered'
                                    ? const Color(0xFF059669)
                                    : status == 'In Transit'
                                        ? const Color(0xFF2563EB)
                                        : const Color(0xFFD97706);

                                return InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () => _showGdmDetailModal(g),
                                  child: Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: const Color(0xFFE2E8F0)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              gdmNo,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w900,
                                                fontSize: 14.5,
                                                color: Color(0xFF047857),
                                                fontFamily: 'monospace',
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              dateStr,
                                              style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                            ),
                                            const Spacer(),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                              decoration: BoxDecoration(
                                                color: statusColor.withValues(alpha: 0.1),
                                                borderRadius: BorderRadius.circular(6),
                                                border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                                              ),
                                              child: Text(
                                                status,
                                                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: statusColor),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Row(
                                          children: [
                                            const Icon(Icons.local_shipping_outlined, size: 15, color: Color(0xFF475569)),
                                            const SizedBox(width: 5),
                                            Text(
                                              vehicleNo,
                                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF0F172A)),
                                            ),
                                            if (driver != '-' && driver.trim().isNotEmpty) ...[
                                              const Text('  •  ', style: TextStyle(color: Color(0xFF94A3B8))),
                                              Expanded(
                                                child: Text(
                                                  driver,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '$fromLoc  →  $dest',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: Color(0xFF1E293B)),
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFEFF6FF),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                '$gcCount GC(s)',
                                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF2563EB)),
                                              ),
                                            ),
                                            if (cewb.isNotEmpty) ...[
                                              const SizedBox(width: 6),
                                              Flexible(
                                                child: Text(
                                                  'CEWB $cewb',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: Color(0xFF4338CA),
                                                    fontFamily: 'monospace',
                                                  ),
                                                ),
                                              ),
                                            ],
                                            const Spacer(),
                                            Column(
                                              crossAxisAlignment: CrossAxisAlignment.end,
                                              children: [
                                                Text(
                                                  '₹${memo.toStringAsFixed(0)}',
                                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: Color(0xFF0F172A)),
                                                ),
                                                if (bal > 0)
                                                  Text(
                                                    'Bal ₹${bal.toStringAsFixed(0)}',
                                                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFFDC2626)),
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(width: 8),
                                            IconButton(
                                              visualDensity: VisualDensity.compact,
                                              tooltip: 'View Loaded GCs',
                                              icon: const Icon(Icons.visibility_rounded, size: 19, color: Color(0xFF2563EB)),
                                              onPressed: () => _showGdmDetailModal(g),
                                            ),
                                            IconButton(
                                              visualDensity: VisualDensity.compact,
                                              tooltip: 'Print GDM PDF',
                                              icon: const Icon(Icons.print_rounded, size: 19, color: Color(0xFF0F172A)),
                                              onPressed: () => _printGdmFromRegister(g),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                            )
                          : Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              // Sticky GDM Table Header
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                decoration: const BoxDecoration(
                                  color: Color(0xFFF8FAFC),
                                  border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                                ),
                                child: const Row(
                                  children: [
                                    SizedBox(
                                      width: 135,
                                      child: Text('GDM NO / DATE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                    ),
                                    SizedBox(width: 10),
                                    Expanded(
                                      flex: 2,
                                      child: Text('VEHICLE / DRIVER', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                    ),
                                    SizedBox(width: 10),
                                    Expanded(
                                      flex: 2,
                                      child: Text('ROUTE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                    ),
                                    SizedBox(width: 10),
                                    Expanded(
                                      flex: 2,
                                      child: Text('GCs / CEWB', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                    ),
                                    SizedBox(width: 10),
                                    SizedBox(
                                      width: 96,
                                      child: Text('STATUS', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                    ),
                                    SizedBox(width: 10),
                                    SizedBox(
                                      width: 105,
                                      child: Text('MEMO / BAL', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                    ),
                                    SizedBox(width: 8),
                                    SizedBox(
                                      width: 78,
                                      child: Text('ACTIONS', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                    ),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: SmoothMouseScroll(
                                  controller: _gdmListScrollController,
                                  child: ListView.separated(
                                    controller: _gdmListScrollController,
                                    itemCount: filtered.length,
                                  separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                                  itemBuilder: (_, idx) {
                                    final g = filtered[idx];
                                    final gdmNo = (g['gdmNumber'] ?? '-').toString();
                                    final vehicleNo = g['vehicle']?['vehicleNumber']?.toString() ?? '-';
                                    final driver = (g['driverName'] ?? '-').toString();
                                    final fromLoc = (g['fromLocation'] ?? 'SIVAKASI').toString();
                                    final dest = (g['deliveryAt'] ?? g['toName'] ?? g['destination'] ?? '-').toString();
                                    final status = (g['status'] ?? 'Created').toString();
                                    final dateStr = g['date'] != null ? g['date'].toString().split('T').first : '-';
                                    final gcCount = (g['gcs'] is List) ? (g['gcs'] as List).length : 0;
                                    final memo = ((g['memoAmount'] as num?) ?? 0).toDouble();
                                    final bal = ((g['balanceAmount'] as num?) ?? 0).toDouble();
                                    final cewb = (g['cewbNumber'] ?? '').toString().trim();

                                    final statusColor = status == 'Delivered'
                                        ? const Color(0xFF059669)
                                        : status == 'In Transit'
                                            ? const Color(0xFF2563EB)
                                            : const Color(0xFFD97706);

                                    return Material(
                                      color: idx.isEven ? Colors.white : const Color(0xFFFAFBFC),
                                      child: InkWell(
                                        onTap: () => _showGdmDetailModal(g),
                                        hoverColor: const Color(0xFFECFDF5).withValues(alpha: 0.7),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                                          child: Row(
                                            children: [
                                              SizedBox(
                                                width: 135,
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      gdmNo,
                                                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: Color(0xFF047857), fontFamily: 'monospace'),
                                                    ),
                                                    Text(dateStr, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                flex: 2,
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      vehicleNo,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF0F172A)),
                                                    ),
                                                    Text(
                                                      driver,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                flex: 2,
                                                child: Text(
                                                  '$fromLoc → $dest',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: Color(0xFF1E293B)),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                flex: 2,
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      '$gcCount GC(s)',
                                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF2563EB)),
                                                    ),
                                                    if (cewb.isNotEmpty)
                                                      Text(
                                                        'CEWB $cewb',
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF4338CA), fontFamily: 'monospace'),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              SizedBox(
                                                width: 96,
                                                child: Center(
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                    decoration: BoxDecoration(
                                                      color: statusColor.withValues(alpha: 0.1),
                                                      borderRadius: BorderRadius.circular(6),
                                                      border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                                                    ),
                                                    child: Text(
                                                      status,
                                                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: statusColor),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              SizedBox(
                                                width: 105,
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.end,
                                                  children: [
                                                    Text(
                                                      '₹${memo.toStringAsFixed(0)}',
                                                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: Color(0xFF0F172A)),
                                                    ),
                                                    if (bal > 0)
                                                      Text(
                                                        'Bal ₹${bal.toStringAsFixed(0)}',
                                                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFFDC2626)),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              SizedBox(
                                                width: 78,
                                                child: Row(
                                                  mainAxisAlignment: MainAxisAlignment.center,
                                                  children: [
                                                    IconButton(
                                                      padding: EdgeInsets.zero,
                                                      constraints: const BoxConstraints(),
                                                      tooltip: 'View Loaded GCs',
                                                      icon: const Icon(Icons.visibility_rounded, size: 17, color: Color(0xFF2563EB)),
                                                      onPressed: () => _showGdmDetailModal(g),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    IconButton(
                                                      padding: EdgeInsets.zero,
                                                      constraints: const BoxConstraints(),
                                                      tooltip: 'Print GDM PDF',
                                                      icon: const Icon(Icons.print_rounded, size: 17, color: Color(0xFF0F172A)),
                                                      onPressed: () => _printGdmFromRegister(g),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                ),
                              ),
                            ],
                          ),
                        ),
        ),
      ],
    );
  }

  // ===========================================================================
  // MOBILE R1: LEDGER CARDS + QUICK FILTER CHIPS + 1-TAP ACTION STRIP
  // ===========================================================================
  Widget _buildR1QuickChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF0F172A) : Colors.white,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? const Color(0xFF0F172A) : const Color(0xFFE2E8F0),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: selected ? Colors.white : const Color(0xFF475569),
          ),
        ),
      ),
    );
  }

  Widget _buildR1MobileGcCard(Gc item) {
    final bool isAp = item.gcNumber.toUpperCase().startsWith('AP-');
    final bool isRet = item.gcNumber.toUpperCase().startsWith('RET-');
    final Color accentColor = isAp
        ? const Color(0xFF10B981)
        : isRet
            ? const Color(0xFFEA580C)
            : const Color(0xFF2563EB);
    final Color gcNumColor = isAp
        ? const Color(0xFF047857)
        : isRet
            ? const Color(0xFFC2410C)
            : const Color(0xFF1D4ED8);

    final bool isDispatched = item.gdmId != null;
    final String gdmNo = _gdmNumberForGc(item) ?? '';
    final int totalPkgs = _totalPkgsForGc(item);
    final String dateShort = item.date.split('T').first;
    final Color paymentColor = _getPaymentColor(item.paymentType);
    final String payShort = item.paymentType.toUpperCase().contains('TO')
        ? 'TP'
        : item.paymentType.toUpperCase().contains('PAID')
            ? 'PAID'
            : 'TBB';
    final String destDisplay = item.isTranshipment && (item.transhipmentHub?.isNotEmpty == true)
        ? '${item.toLocation} (via ${item.transhipmentHub})'
        : item.toLocation;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 4px Company Color Accent Bar
            Container(width: 4, color: accentColor),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    onTap: () => _showGcDetailModal(item),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 9),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Row 1: GC No + Date | VIA HUB + Status Pill
                          Row(
                            children: [
                              Text(
                                item.gcNumber,
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13.5,
                                  color: gcNumColor,
                                  fontFamily: 'monospace',
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                dateShort,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                              const Spacer(),
                              if (item.isTranshipment && (item.transhipmentHub?.isNotEmpty == true)) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFEF3C7),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: const Text(
                                    'VIA HUB',
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFFB45309),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 5),
                              ],
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: isDispatched
                                      ? const Color(0xFFD1FAE5)
                                      : const Color(0xFFDBEAFE),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  isDispatched
                                      ? (gdmNo.isNotEmpty ? gdmNo : 'DISPATCHED')
                                      : 'BOOKED',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    color: isDispatched
                                        ? const Color(0xFF047857)
                                        : const Color(0xFF1D4ED8),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          // Row 2: Consignor → Consignee
                          Text(
                            '${item.consignorName} → ${item.consigneeName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 4),
                          // Row 3: Pkgs · Destination | Freight + Payment Tag
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '$totalPkgs Pkgs · $destDisplay',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '₹${item.freightTotal.toStringAsFixed(0)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 14,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                payShort,
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w900,
                                  color: paymentColor,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Bottom 3-Button Quick Action Bar (Print | Details | Edit)
                  Container(
                    decoration: const BoxDecoration(
                      color: Color(0xFFFAFBFF),
                      border: Border(top: BorderSide(color: Color(0xFFF1F5F9))),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () => _printGcsList([item]),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.print_rounded, size: 14, color: Color(0xFF334155)),
                                  SizedBox(width: 5),
                                  Text('Print', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF334155))),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Container(width: 1, height: 22, color: const Color(0xFFF1F5F9)),
                        Expanded(
                          child: InkWell(
                            onTap: () => _showGcDetailModal(item),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.visibility_outlined, size: 14, color: Color(0xFF059669)),
                                  SizedBox(width: 5),
                                  Text('Details', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF059669))),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Container(width: 1, height: 22, color: const Color(0xFFF1F5F9)),
                        Expanded(
                          child: InkWell(
                            onTap: () => _openEditGc(item),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.edit_outlined, size: 14, color: Color(0xFF4F46E5)),
                                  SizedBox(width: 5),
                                  Text('Edit', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF4F46E5))),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // MOBILE V1: NATIVE SLIDE-UP BOTTOM SHEET (GC DETAILS + CALL / COPY / SHARE)
  // ===========================================================================
  Future<void> _callPhone(String phone) async {
    final cleaned = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (cleaned.isEmpty) return;
    final uri = Uri(scheme: 'tel', path: cleaned);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> _shareGcPdf(Gc item) async {
    try {
      final pdfBytes = await PdfService.generateGcPdf(
        [_gcToPdfMap(item)],
        ['CONSIGNOR COPY', 'CONSIGNEE COPY'],
        paperMode: 'a5',
      );
      ApiService.logPrintEvent('${item.gcNumber}.pdf', mode: 'SHARE');
      await Printing.sharePdf(
        bytes: pdfBytes,
        filename: '${item.gcNumber}.pdf',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Share failed: $e'), backgroundColor: Colors.red.shade700),
        );
      }
    }
  }

  void _showMobileGcDetailSheet(Gc item) {
    final bool isAp = item.gcNumber.toUpperCase().startsWith('AP-');
    final bool isRet = item.gcNumber.toUpperCase().startsWith('RET-');
    final Color gcColor = isAp
        ? const Color(0xFF047857)
        : isRet
            ? const Color(0xFFC2410C)
            : const Color(0xFF1D4ED8);
    final bool isDispatched = item.gdmId != null;
    final String gdmNo = _gdmNumberForGc(item) ?? '';
    final String dateShort = item.date.split('T').first;
    final String godownText = item.godownNames.isNotEmpty
        ? item.godownNames.join(', ')
        : (item.godown?.trim().isNotEmpty == true ? item.godown!.trim() : 'Main Godown');
    final String gcType = (item.rawJson?['type'] ?? 'Regular').toString();
    final String invNo = (item.rawJson?['invoiceNumber'] ?? '').toString().trim();
    final String invValRaw = (item.rawJson?['invoiceValue'] ?? '').toString().trim();
    final double invVal = double.tryParse(invValRaw) ?? 0;
    final String ewb = (item.ewbNumber ?? '').trim();
    final String remarks = (item.rawJson?['remarks'] ?? '').toString().trim();
    final bool hasHub = item.isTranshipment && (item.transhipmentHub?.trim().isNotEmpty == true);
    final String hubName = hasHub ? item.transhipmentHub!.trim().toUpperCase() : '';
    final String onwardThru = (item.transhipmentTransport ?? '').trim();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.86,
          minChildSize: 0.55,
          maxChildSize: 0.95,
          expand: false,
          builder: (_, scrollController) {
            return Container(
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                children: [
                  // Drag Handle + Sticky White Header
                  Container(
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                      border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 40,
                          height: 4,
                          margin: const EdgeInsets.only(top: 10, bottom: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFCBD5E1),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 12, 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          item.gcNumber,
                                          style: TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w900,
                                            color: gcColor,
                                            fontFamily: 'monospace',
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                          decoration: BoxDecoration(
                                            color: isDispatched
                                                ? const Color(0xFFD1FAE5)
                                                : const Color(0xFFDBEAFE),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            isDispatched
                                                ? (gdmNo.isNotEmpty ? 'GDM $gdmNo' : 'DISPATCHED')
                                                : 'BOOKED',
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w800,
                                              color: isDispatched
                                                  ? const Color(0xFF047857)
                                                  : const Color(0xFF1D4ED8),
                                            ),
                                          ),
                                        ),
                                        if (hasHub)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFEF3C7),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: const Text(
                                              'VIA HUB',
                                              style: TextStyle(
                                                fontSize: 9.5,
                                                fontWeight: FontWeight.w800,
                                                color: Color(0xFFB45309),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      '$dateShort  ·  $godownText  ·  $gcType',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (AuthService.isAdmin)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () => _showGcLifelineSheet(item.gcNumber),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFEEF2FF),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: const Color(0xFFC7D2FE)),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.timeline_rounded, size: 14, color: Color(0xFF4F46E5)),
                                          SizedBox(width: 4),
                                          Text('Lifeline', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF4F46E5))),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              IconButton(
                                onPressed: () => Navigator.pop(ctx),
                                style: IconButton.styleFrom(
                                  backgroundColor: const Color(0xFFF1F5F9),
                                  minimumSize: const Size(32, 32),
                                  padding: EdgeInsets.zero,
                                ),
                                icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Scrollable Detail Cards
                  Expanded(
                    child: ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                      children: [
                        // 1. Visual Route & Hub Card
                        Container(
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      item.fromLocation.toUpperCase(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Container(
                                      height: 2,
                                      color: const Color(0xFF4F46E5),
                                    ),
                                  ),
                                  if (hasHub) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFEF3C7),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: const Color(0xFFFDE68A)),
                                      ),
                                      child: Text(
                                        hubName,
                                        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFFB45309)),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Container(
                                        height: 2,
                                        color: const Color(0xFFF59E0B),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      item.toLocation.toUpperCase(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                                    ),
                                  ),
                                ],
                              ),
                              if (hasHub) ...[
                                const SizedBox(height: 6),
                                Text(
                                  'Freight Upto: $hubName${onwardThru.isNotEmpty ? '  ·  Thru: $onwardThru' : ''}',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFFB45309)),
                                ),
                              ],
                            ],
                          ),
                        ),

                        // 2. Stacked Consignor & Consignee with 1-Tap Call
                        Container(
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            children: [
                              _buildV1PartyRow(
                                label: 'CONSIGNOR (SENDER)',
                                name: item.consignorName,
                                phone: item.senderPhone,
                              ),
                              const Divider(height: 18, color: Color(0xFFF1F5F9)),
                              _buildV1PartyRow(
                                label: 'CONSIGNEE (RECEIVER)',
                                name: item.consigneeName,
                                phone: item.receiverPhone,
                              ),
                            ],
                          ),
                        ),

                        // 3. E-Way Bill (with 1-Tap Copy) & Invoice
                        if (ewb.isNotEmpty || invNo.isNotEmpty || invVal > 0)
                          Container(
                            padding: const EdgeInsets.all(12),
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Row(
                              children: [
                                if (ewb.isNotEmpty)
                                  Expanded(
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: () {
                                        Clipboard.setData(ClipboardData(text: ewb));
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(
                                            content: Text('Copied EWB: $ewb'),
                                            duration: const Duration(seconds: 2),
                                            backgroundColor: const Color(0xFF0F172A),
                                          ),
                                        );
                                      },
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('E-WAY BILL (TAP TO COPY)', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                                          const SizedBox(height: 3),
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  ewb,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: Color(0xFF4F46E5), fontFamily: 'monospace'),
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              const Icon(Icons.copy_rounded, size: 13, color: Color(0xFF4F46E5)),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                if (ewb.isNotEmpty && (invNo.isNotEmpty || invVal > 0))
                                  Container(width: 1, height: 32, margin: const EdgeInsets.symmetric(horizontal: 10), color: const Color(0xFFE2E8F0)),
                                if (invNo.isNotEmpty || invVal > 0)
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text('INVOICE / VALUE', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                                        const SizedBox(height: 3),
                                        Text(
                                          '${invNo.isNotEmpty ? invNo : '-'}${invVal > 0 ? ' · ₹${invVal.toStringAsFixed(0)}' : ''}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),

                        // 4. Goods Items + Freight Summary Card
                        Container(
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'GOODS (${_totalPkgsForGc(item)} PKGS)',
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF64748B), letterSpacing: 0.5),
                              ),
                              const SizedBox(height: 8),
                              if (item.goods.isEmpty)
                                const Text('No item rows recorded', style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)))
                              else
                                ...item.goods.map((g) => Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFEEF2FF),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              '${g.articleCount ?? 1}x',
                                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: Color(0xFF4F46E5)),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              g.description,
                                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                                            ),
                                          ),
                                          if (g.hsn != null && g.hsn!.trim().isNotEmpty)
                                            Text(
                                              'HSN ${g.hsn}',
                                              style: const TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8), fontFamily: 'monospace'),
                                            ),
                                        ],
                                      ),
                                    )),
                              const Divider(height: 18, color: Color(0xFFF1F5F9)),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'TOTAL FREIGHT (${item.paymentType.replaceAll('_', ' ')})',
                                        style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B)),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '₹${item.freightTotal.toStringAsFixed(2)}',
                                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                                      ),
                                    ],
                                  ),
                                  if (item.balanceFreight > 0)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFFE4E6),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        'BAL ₹${item.balanceFreight.toStringAsFixed(0)}',
                                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: Color(0xFFBE123C)),
                                      ),
                                    )
                                  else
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFD1FAE5),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Text(
                                        '✓ PAID IN FULL',
                                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF047857)),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),

                        if (remarks.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFFBEB),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFFDE68A)),
                            ),
                            child: Text(
                              'Note: $remarks',
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF92400E)),
                            ),
                          ),
                      ],
                    ),
                  ),

                  // Sticky Bottom Action Bar: Edit | Share | Print PDF
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                    ),
                    child: Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _openEditGc(item);
                          },
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          label: const Text('Edit', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF334155),
                            backgroundColor: const Color(0xFFF8FAFC),
                            side: const BorderSide(color: Color(0xFFCBD5E1)),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _shareGcPdf(item),
                            icon: const Icon(Icons.share_rounded, size: 16),
                            label: const Text('Share', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF047857),
                              backgroundColor: const Color(0xFFECFDF5),
                              side: const BorderSide(color: Color(0xFFA7F3D0)),
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: ElevatedButton.icon(
                            onPressed: () => _printGcsList([item]),
                            icon: const Icon(Icons.print_rounded, size: 16),
                            label: const Text('Print PDF', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF4F46E5),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildV1PartyRow({
    required String label,
    required String name,
    String? phone,
  }) {
    final cleanPhone = (phone ?? '').trim();
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B), letterSpacing: 0.4)),
              const SizedBox(height: 2),
              Text(name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
              if (cleanPhone.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(cleanPhone, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
              ],
            ],
          ),
        ),
        if (cleanPhone.isNotEmpty) ...[
          const SizedBox(width: 8),
          InkWell(
            onTap: () => _callPhone(cleanPhone),
            borderRadius: BorderRadius.circular(9),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: const Color(0xFFA7F3D0)),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.call_rounded, size: 14, color: Color(0xFF059669)),
                  SizedBox(width: 4),
                  Text('Call', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF059669))),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  // ===========================================================================
  // MOBILE M2: 2-TAB NATIVE MANIFEST BOTTOM SHEET (TRIP & HIRE | LOADED GCs)
  // ===========================================================================
  Future<void> _shareGdmPdf(Map<String, dynamic> full) async {
    final gdmNo = (full['gdmNumber'] ?? 'Manifest').toString();
    try {
      final bytes = await PdfService.generateGdmsPdf([full], format: 'gdm');
      ApiService.logPrintEvent('GDM_$gdmNo.pdf', mode: 'SHARE');
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'GDM_$gdmNo.pdf',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Share failed: $e'), backgroundColor: Colors.red.shade700),
        );
      }
    }
  }

  void _showMobileGdmDetailSheet(Map<String, dynamic> full) {
    final String gdmNo = (full['gdmNumber'] ?? '-').toString();
    final List<dynamic> gcs = (full['gcs'] is List) ? full['gcs'] as List : const [];
    final String vehicleNo = full['vehicle']?['vehicleNumber']?.toString() ?? '-';
    final String fromLoc = (full['fromLocation'] ?? 'SIVAKASI').toString().toUpperCase();
    final String dest = (full['deliveryAt'] ?? full['toName'] ?? full['destination'] ?? '-').toString().toUpperCase();
    final String dateStr = full['date'] != null ? full['date'].toString().split('T').first : '-';
    final String driverName = (full['driverName'] ?? '-').toString().trim();
    final String driverPhone = (full['driverPhone'] ?? '').toString().trim();
    final String transportThrough = (full['transportThrough'] ?? '').toString().trim();
    final String supplierName = (full['supplierName'] ?? '').toString().trim();
    final String supplierPhone = (full['supplierPhone'] ?? '').toString().trim();
    final String cewbNo = (full['cewbNumber'] ?? '').toString().trim();
    final double memoAmt = double.tryParse((full['memoAmount'] ?? 0).toString()) ?? 0;
    final double advAmt = double.tryParse((full['advanceAmount'] ?? 0).toString()) ?? 0;
    final double balAmt = double.tryParse((full['balanceAmount'] ?? 0).toString()) ?? 0;

    int totalPkgs = 0;
    double totalGcFreight = 0;
    for (final raw in gcs) {
      if (raw is Map) {
        final goods = (raw['goods'] is List) ? raw['goods'] as List : const [];
        for (final it in goods) {
          if (it is Map) {
            totalPkgs += ((it['articleCount'] as num?)?.toInt() ?? 0);
          }
        }
        totalGcFreight += ((raw['freightTotal'] as num?)?.toDouble() ?? 0);
      }
    }

    int sheetTab = 0; // 0 = Trip & Lorry Hire, 1 = Loaded GCs

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return DraggableScrollableSheet(
              initialChildSize: 0.88,
              minChildSize: 0.55,
              maxChildSize: 0.96,
              expand: false,
              builder: (_, scrollController) {
                return Container(
                  decoration: const BoxDecoration(
                    color: Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                  ),
                  child: Column(
                    children: [
                      // Drag Handle + Header + 2-Tab Segmented Switcher
                      Container(
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                          border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                        ),
                        child: Column(
                          children: [
                            Container(
                              width: 40,
                              height: 4,
                              margin: const EdgeInsets.only(top: 10, bottom: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFCBD5E1),
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 12, 10),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              'GDM #$gdmNo',
                                              style: const TextStyle(
                                                fontSize: 16.5,
                                                fontWeight: FontWeight.w900,
                                                color: Color(0xFF047857),
                                                fontFamily: 'monospace',
                                              ),
                                            ),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFDBEAFE),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                vehicleNo,
                                                style: const TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w900,
                                                  color: Color(0xFF1D4ED8),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '$dateStr  ·  ${gcs.length} GCs  ·  $totalPkgs Pkgs',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF64748B),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    style: IconButton.styleFrom(
                                      backgroundColor: const Color(0xFFF1F5F9),
                                      minimumSize: const Size(32, 32),
                                      padding: EdgeInsets.zero,
                                    ),
                                    icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF64748B)),
                                  ),
                                ],
                              ),
                            ),
                            // 2-Tab Segmented Bar
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                              child: Container(
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE2E8F0),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  children: [
                                    for (final tab in [
                                      (0, 'Trip & Lorry Hire'),
                                      (1, 'Loaded GCs (${gcs.length})'),
                                    ])
                                      Expanded(
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(8),
                                          onTap: () => setSheetState(() => sheetTab = tab.$1),
                                          child: AnimatedContainer(
                                            duration: const Duration(milliseconds: 140),
                                            padding: const EdgeInsets.symmetric(vertical: 7),
                                            decoration: BoxDecoration(
                                              color: sheetTab == tab.$1 ? Colors.white : Colors.transparent,
                                              borderRadius: BorderRadius.circular(8),
                                              boxShadow: sheetTab == tab.$1
                                                  ? [BoxShadow(color: const Color(0xFF0F172A).withValues(alpha: 0.08), blurRadius: 4, offset: const Offset(0, 1))]
                                                  : null,
                                            ),
                                            alignment: Alignment.center,
                                            child: Text(
                                              tab.$2,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                                color: sheetTab == tab.$1 ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                                              ),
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
                      ),

                      // Tab Body
                      Expanded(
                        child: sheetTab == 0
                            ? ListView(
                                controller: scrollController,
                                padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                                children: [
                                  // Route Card
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    margin: const EdgeInsets.only(bottom: 10),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: const Color(0xFFE2E8F0)),
                                    ),
                                    child: Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            fromLoc,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(child: Container(height: 2, color: const Color(0xFF10B981))),
                                        const Padding(
                                          padding: EdgeInsets.symmetric(horizontal: 6),
                                          child: Icon(Icons.local_shipping_rounded, size: 16, color: Color(0xFF059669)),
                                        ),
                                        Expanded(child: Container(height: 2, color: const Color(0xFF10B981))),
                                        const SizedBox(width: 10),
                                        Flexible(
                                          child: Text(
                                            dest,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.right,
                                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),

                                  // 3-Column Lorry Hire Strip (Memo | Advance | Balance)
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    margin: const EdgeInsets.only(bottom: 10),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: const Color(0xFFE2E8F0)),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF8FAFC),
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Column(
                                              children: [
                                                const Text('MEMO HIRE', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                                                const SizedBox(height: 3),
                                                Text('₹${memoAmt.toStringAsFixed(0)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
                                              ],
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFECFDF5),
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Column(
                                              children: [
                                                const Text('ADVANCE', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Color(0xFF047857))),
                                                const SizedBox(height: 3),
                                                Text('₹${advAmt.toStringAsFixed(0)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Color(0xFF047857))),
                                              ],
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFFF1F2),
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Column(
                                              children: [
                                                const Text('BALANCE', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Color(0xFFBE123C))),
                                                const SizedBox(height: 3),
                                                Text('₹${balAmt.toStringAsFixed(0)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Color(0xFFBE123C))),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),

                                  // Driver, Transport Through / Supplier & CEWB Card
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    margin: const EdgeInsets.only(bottom: 10),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: const Color(0xFFE2E8F0)),
                                    ),
                                    child: Column(
                                      children: [
                                        _buildV1PartyRow(
                                          label: 'DRIVER',
                                          name: driverName.isNotEmpty ? driverName : '-',
                                          phone: driverPhone,
                                        ),
                                        if (transportThrough.isNotEmpty || supplierName.isNotEmpty) ...[
                                          const Divider(height: 18, color: Color(0xFFF1F5F9)),
                                          _buildV1PartyRow(
                                            label: transportThrough == 'Lorry Supplier' ? 'THROUGH (LORRY SUPPLIER)' : 'TRANSPORT THROUGH',
                                            name: transportThrough == 'Lorry Supplier' && supplierName.isNotEmpty
                                                ? supplierName
                                                : transportThrough,
                                            phone: supplierPhone,
                                          ),
                                        ],
                                        if (cewbNo.isNotEmpty) ...[
                                          const Divider(height: 18, color: Color(0xFFF1F5F9)),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    const Text('CONSOLIDATED EWB (CEWB)', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      cewbNo,
                                                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: Color(0xFF4F46E5), fontFamily: 'monospace'),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              InkWell(
                                                borderRadius: BorderRadius.circular(8),
                                                onTap: () {
                                                  Clipboard.setData(ClipboardData(text: cewbNo));
                                                  ScaffoldMessenger.of(this.context).showSnackBar(
                                                    SnackBar(
                                                      content: Text('Copied CEWB: $cewbNo'),
                                                      duration: const Duration(seconds: 2),
                                                      backgroundColor: const Color(0xFF0F172A),
                                                    ),
                                                  );
                                                },
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFEEF2FF),
                                                    borderRadius: BorderRadius.circular(8),
                                                  ),
                                                  child: const Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Icon(Icons.copy_rounded, size: 13, color: Color(0xFF4F46E5)),
                                                      SizedBox(width: 4),
                                                      Text('Copy', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF4F46E5))),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),

                                  // Quick Jump to Loaded GCs Card
                                  Material(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(14),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(14),
                                      onTap: () => setSheetState(() => sheetTab = 1),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(14),
                                          border: Border.all(color: const Color(0xFFE2E8F0)),
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(Icons.inventory_2_outlined, size: 18, color: Color(0xFF4F46E5)),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Text(
                                                'View ${gcs.length} Loaded GCs · $totalPkgs Pkgs · ₹${totalGcFreight.toStringAsFixed(0)}',
                                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                              ),
                                            ),
                                            const Icon(Icons.chevron_right_rounded, size: 19, color: Color(0xFF94A3B8)),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          '${gcs.length} GCs  ·  $totalPkgs PKGS',
                                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B)),
                                        ),
                                        Text(
                                          'GC FREIGHT ₹${totalGcFreight.toStringAsFixed(0)}',
                                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    child: gcs.isEmpty
                                        ? const Center(
                                            child: Text('No GCs attached to this GDM.', style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.w600)),
                                          )
                                        : ListView.builder(
                                            controller: scrollController,
                                            padding: const EdgeInsets.fromLTRB(14, 2, 14, 16),
                                            itemCount: gcs.length,
                                            itemBuilder: (_, i) {
                                              final g = gcs[i] as Map;
                                              final gcNo = (g['gcNumber'] ?? '-').toString();
                                              final isApGc = gcNo.toUpperCase().startsWith('AP-');
                                              final goods = (g['goods'] is List) ? g['goods'] as List : const [];
                                              final arts = goods.fold<int>(0, (s, it) => s + ((it['articleCount'] as num?)?.toInt() ?? 0));
                                              final cnor = g['consignor']?['name']?.toString() ?? '-';
                                              final cnee = g['consignee']?['name']?.toString() ?? '-';
                                              final city = g['consignee']?['city']?.toString() ?? '-';
                                              final isTrans = g['isTranshipment'] == true && (g['transhipmentHub']?.toString().trim().isNotEmpty == true);
                                              final hub = isTrans ? g['transhipmentHub'].toString().trim() : '';
                                              final frt = ((g['freightTotal'] as num?) ?? 0).toStringAsFixed(0);
                                              final fType = (g['freightType'] ?? '').toString();

                                              return Container(
                                                margin: const EdgeInsets.only(bottom: 8),
                                                decoration: BoxDecoration(
                                                  color: Colors.white,
                                                  borderRadius: BorderRadius.circular(12),
                                                  border: Border.all(color: const Color(0xFFE2E8F0)),
                                                ),
                                                clipBehavior: Clip.antiAlias,
                                                child: IntrinsicHeight(
                                                  child: Row(
                                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                                    children: [
                                                      Container(
                                                        width: 4,
                                                        color: isApGc ? const Color(0xFF10B981) : const Color(0xFF2563EB),
                                                      ),
                                                      Expanded(
                                                        child: Padding(
                                                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                                                          child: Column(
                                                            crossAxisAlignment: CrossAxisAlignment.start,
                                                            children: [
                                                              Row(
                                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                                children: [
                                                                  Row(
                                                                    children: [
                                                                      Text(
                                                                        gcNo,
                                                                        style: TextStyle(
                                                                          fontSize: 12.5,
                                                                          fontWeight: FontWeight.w900,
                                                                          color: isApGc ? const Color(0xFF047857) : const Color(0xFF1D4ED8),
                                                                          fontFamily: 'monospace',
                                                                        ),
                                                                      ),
                                                                      if (isTrans) ...[
                                                                        const SizedBox(width: 6),
                                                                        Container(
                                                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                                          decoration: BoxDecoration(
                                                                            color: const Color(0xFFFEF3C7),
                                                                            borderRadius: BorderRadius.circular(4),
                                                                          ),
                                                                          child: Text(
                                                                            'VIA $hub',
                                                                            style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: Color(0xFFB45309)),
                                                                          ),
                                                                        ),
                                                                      ],
                                                                    ],
                                                                  ),
                                                                  Text(
                                                                    '₹$frt',
                                                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                                                                  ),
                                                                ],
                                                              ),
                                                              const SizedBox(height: 3),
                                                              Text(
                                                                '$cnor → $cnee',
                                                                maxLines: 1,
                                                                overflow: TextOverflow.ellipsis,
                                                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                                                              ),
                                                              const SizedBox(height: 2),
                                                              Text(
                                                                '$arts Pkgs · $city${fType.isNotEmpty ? ' · $fType' : ''}',
                                                                maxLines: 1,
                                                                overflow: TextOverflow.ellipsis,
                                                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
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

                      // Sticky Bottom Action Bar: Share PDF | Print GDM PDF
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => _shareGdmPdf(full),
                                icon: const Icon(Icons.share_rounded, size: 16),
                                label: const Text('Share PDF', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF047857),
                                  backgroundColor: const Color(0xFFECFDF5),
                                  side: const BorderSide(color: Color(0xFFA7F3D0)),
                                  padding: const EdgeInsets.symmetric(vertical: 11),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: ElevatedButton.icon(
                                onPressed: () {
                                  Navigator.pop(ctx);
                                  _printGdmFromRegister(full);
                                },
                                icon: const Icon(Icons.print_rounded, size: 16),
                                label: const Text('Print GDM PDF', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF0F172A),
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(vertical: 11),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  void _showGcLifelineSheet(String gcNumber) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.78,
          minChildSize: 0.5,
          maxChildSize: 0.94,
          expand: false,
          builder: (_, scrollCtrl) {
            return Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
              ),
              child: FutureBuilder<Map<String, dynamic>>(
                future: ApiService.getGcLifeline(gcNumber),
                builder: (context, snap) {
                  final data = snap.data;
                  final timeline = (data?['timeline'] as List?) ?? [];
                  final printCount = data?['printCount'] ?? 0;
                  final shareCount = data?['shareCount'] ?? 0;

                  return Column(
                    children: [
                      const SizedBox(height: 10),
                      Container(width: 40, height: 4, decoration: BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(2))),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
                        child: Row(
                          children: [
                            const Icon(Icons.timeline_rounded, color: Color(0xFF4F46E5), size: 22),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'GC Lifeline • $gcNumber',
                                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                                  ),
                                  if (data != null)
                                    Text(
                                      'Printed: ${printCount}x  •  Shared: ${shareCount}x  •  ${timeline.length} events',
                                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                                    ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                              onPressed: () => Navigator.pop(ctx),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: Color(0xFFE2E8F0)),
                      Expanded(
                        child: snap.connectionState == ConnectionState.waiting
                            ? const Center(child: CircularProgressIndicator(color: Color(0xFF4F46E5)))
                            : snap.hasError
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(20),
                                      child: Text(
                                        'Could not load lifeline: ${snap.error}',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                  )
                                : ListView.builder(
                                    controller: scrollCtrl,
                                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                                    itemCount: timeline.length,
                                    itemBuilder: (_, i) {
                                      final ev = timeline[i] as Map;
                                      final stage = (ev['stage'] ?? '').toString().toUpperCase();
                                      final isRed = stage.contains('REDUCED') || stage.contains('FAILED') || stage.contains('BLOCKED') || stage.contains('DELETE');
                                      final isGreen = stage.contains('BOOKED') || stage.contains('DISPATCHED') || stage.contains('CEWB_GENERATED') || stage.contains('REASSIGNED');
                                      final dotCol = isRed
                                          ? const Color(0xFFEF4444)
                                          : isGreen
                                              ? const Color(0xFF10B981)
                                              : const Color(0xFF4F46E5);
                                      final tsRaw = (ev['timestamp'] ?? '').toString();
                                      final tsParsed = DateTime.tryParse(tsRaw)?.toLocal();
                                      final tsLabel = tsParsed != null
                                          ? '${tsParsed.year}-${tsParsed.month.toString().padLeft(2, '0')}-${tsParsed.day.toString().padLeft(2, '0')} ${tsParsed.hour.toString().padLeft(2, '0')}:${tsParsed.minute.toString().padLeft(2, '0')}'
                                          : tsRaw;

                                      return IntrinsicHeight(
                                        child: Row(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            SizedBox(
                                              width: 22,
                                              child: Column(
                                                children: [
                                                  Container(
                                                    width: 11,
                                                    height: 11,
                                                    margin: const EdgeInsets.only(top: 4),
                                                    decoration: BoxDecoration(color: dotCol, shape: BoxShape.circle),
                                                  ),
                                                  if (i < timeline.length - 1)
                                                    Expanded(
                                                      child: Container(width: 2, color: const Color(0xFFE2E8F0)),
                                                    ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Container(
                                                margin: const EdgeInsets.only(bottom: 12),
                                                padding: const EdgeInsets.all(11),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFF8FAFC),
                                                  borderRadius: BorderRadius.circular(11),
                                                  border: Border.all(color: isRed ? const Color(0xFFFECACA) : const Color(0xFFE2E8F0)),
                                                ),
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Expanded(
                                                          child: Text(
                                                            (ev['title'] ?? '').toString(),
                                                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: isRed ? const Color(0xFFB91C1C) : const Color(0xFF0F172A)),
                                                          ),
                                                        ),
                                                        Text(
                                                          tsLabel,
                                                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                                                        ),
                                                      ],
                                                    ),
                                                    if ((ev['details'] ?? '').toString().isNotEmpty) ...[
                                                      const SizedBox(height: 3),
                                                      Text(
                                                        (ev['details'] ?? '').toString(),
                                                        style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569), height: 1.35),
                                                      ),
                                                    ],
                                                    const SizedBox(height: 4),
                                                    Text(
                                                      'By: ${ev['actor'] ?? 'System'}',
                                                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF6366F1)),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                      ),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }
}
