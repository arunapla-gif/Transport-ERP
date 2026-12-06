import 'dart:async';
import 'package:flutter/material.dart';
import '../models/gc.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/pdf_service.dart';
import '../services/print_helper.dart';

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
  String _selectedFilter = 'ALL';
  String _selectedGodown = 'ALL';
  bool _onlyInGodown = false;
  List<String> _godownOptions = [];

  // GDM Register state
  List<Map<String, dynamic>> _gdms = [];
  bool _isLoadingGdms = false;
  String? _gdmError;
  final TextEditingController _gdmSearchController = TextEditingController();
  Timer? _gdmSearchDebounce;
  String _gdmStatusFilter = 'ALL';
  String _gdmDateFilter = 'ALL'; // 'ALL', 'TODAY', '7D', '30D'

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
    super.dispose();
  }

  void _onGdmSearchChanged(String val) {
    _gdmSearchDebounce?.cancel();
    _gdmSearchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      _loadGdms(query: val.trim());
    });
  }

  Future<void> _loadGdms({String query = ''}) async {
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
      _gcsFuture = ApiService.getGcs(query: query);
    });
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
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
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
                    Text(item.toLocation, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF0F172A))),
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
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF0F172A).withValues(alpha: 0.03),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 20, color: color),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF64748B),
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    style: const TextStyle(
                      fontSize: 17,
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

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Card
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
            margin: const EdgeInsets.only(bottom: 20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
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
                  child: const Icon(Icons.receipt_long_rounded, color: Colors.white, size: 24),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _activeTab == 0 ? 'Consignment Register (GC)' : 'Dispatch Manifest Register (GDM)',
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                          letterSpacing: -0.5,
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
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(
                        value: 0,
                        icon: Icon(Icons.receipt_long_rounded, size: 16),
                        label: Text('GC Register'),
                      ),
                      ButtonSegment(
                        value: 1,
                        icon: Icon(Icons.local_shipping_rounded, size: 16),
                        label: Text('GDM Register'),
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
                  ),
                  const SizedBox(width: 12),
                ],
                Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: IconButton(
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
                ),
              ],
            ),
          ),

          if (_activeTab == 1 && AuthService.hasModule('gdm'))
            Expanded(child: _buildGdmRegisterBody())
          else ...[
          // Live Stats KPI Row
          FutureBuilder<List<Gc>>(
            future: _gcsFuture,
            builder: (context, snapshot) {
              if (!snapshot.hasData || snapshot.data!.isEmpty) {
                return const SizedBox.shrink();
              }
              final gcs = snapshot.data!.where((gc) {
                if (_selectedFilter != 'ALL' && gc.paymentType.toUpperCase() != _selectedFilter) {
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
                return true;
              }).toList();
              final totalCount = gcs.length;
              final totalFreight = gcs.fold<double>(0, (sum, item) => sum + item.freightTotal);
              final totalBalance = gcs.fold<double>(0, (sum, item) => sum + item.balanceFreight);

              return Container(
                margin: const EdgeInsets.only(bottom: 20),
                child: Row(
                  children: [
                    _buildStatPill('TOTAL BILTY / GCs', '$totalCount', Icons.receipt_long_rounded, const Color(0xFF2563EB)),
                    const SizedBox(width: 14),
                    _buildStatPill('TOTAL FREIGHT', '₹${totalFreight.toStringAsFixed(0)}', Icons.currency_rupee_rounded, const Color(0xFF059669)),
                    const SizedBox(width: 14),
                    _buildStatPill('BALANCE DUE', '₹${totalBalance.toStringAsFixed(0)}', Icons.pending_actions_rounded, const Color(0xFFE11D48)),
                  ],
                ),
              );
            },
          ),

          // Search & Filter Card
          Container(
            padding: const EdgeInsets.all(20.0),
            margin: const EdgeInsets.only(bottom: 20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _searchController,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  decoration: InputDecoration(
                    hintText: 'Search GCs by Receipt #, Consignor, Consignee or Vehicle...',
                    hintStyle: TextStyle(color: Colors.blueGrey.shade400, fontWeight: FontWeight.normal),
                    prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF2563EB)),
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.8),
                    ),
                  ),
                  onChanged: _onSearchChanged,
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Text('Filter Payment:', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Color(0xFF64748B), letterSpacing: 0.5)),
                    const SizedBox(width: 12),
                    Wrap(
                      spacing: 8,
                      children: ['ALL', 'TO_PAY', 'PAID', 'ACCOUNT'].map((filter) {
                        final isSelected = _selectedFilter == filter;
                        return ChoiceChip(
                          label: Text(
                            filter == 'ALL' ? 'All Consignments' : filter.replaceAll('_', ' '),
                            style: TextStyle(
                              fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                              fontSize: 12,
                              color: isSelected ? Colors.white : const Color(0xFF475569),
                            ),
                          ),
                          selected: isSelected,
                          selectedColor: const Color(0xFF2563EB),
                          backgroundColor: const Color(0xFFF1F5F9),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: isSelected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0))),
                          onSelected: (selected) {
                            if (selected) setState(() => _selectedFilter = filter);
                          },
                        );
                      }).toList(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Text('Filter Godown:', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Color(0xFF64748B), letterSpacing: 0.5)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          ...['ALL', ..._godownOptions].map((g) {
                            final isSelected = _selectedGodown == g;
                            return ChoiceChip(
                              label: Text(
                                g == 'ALL' ? 'All Godowns' : g,
                                style: TextStyle(
                                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                                  fontSize: 12,
                                  color: isSelected ? Colors.white : const Color(0xFF0F766E),
                                ),
                              ),
                              selected: isSelected,
                              selectedColor: const Color(0xFF0D9488),
                              backgroundColor: const Color(0xFFF0FDFA),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                                side: BorderSide(color: isSelected ? const Color(0xFF0D9488) : const Color(0xFFCCFBF1)),
                              ),
                              onSelected: (selected) {
                                if (selected) setState(() => _selectedGodown = g);
                              },
                            );
                          }),
                          FilterChip(
                            label: Text(
                              'In Godown Only (Unloaded)',
                              style: TextStyle(
                                fontWeight: _onlyInGodown ? FontWeight.w800 : FontWeight.w600,
                                fontSize: 12,
                                color: _onlyInGodown ? Colors.white : const Color(0xFF9A3412),
                              ),
                            ),
                            selected: _onlyInGodown,
                            selectedColor: const Color(0xFFEA580C),
                            backgroundColor: const Color(0xFFFFF7ED),
                            checkmarkColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                              side: BorderSide(color: _onlyInGodown ? const Color(0xFFEA580C) : const Color(0xFFFED7AA)),
                            ),
                            onSelected: (v) => setState(() => _onlyInGodown = v),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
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

                final filteredList = snapshot.data!.where((gc) {
                  if (_selectedFilter != 'ALL' && gc.paymentType.toUpperCase() != _selectedFilter) {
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
                  return true;
                }).toList();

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
                      return ListView.builder(
                        itemCount: filteredList.length,
                        itemBuilder: (context, index) {
                          final item = filteredList[index];
                          final paymentColor = _getPaymentColor(item.paymentType);

                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => _showGcDetailModal(item),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          '${item.gcNumber}  •  ${item.date.split('T').first}',
                                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: Color(0xFF1D4ED8)),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: paymentColor.withValues(alpha: 0.1),
                                            borderRadius: BorderRadius.circular(12),
                                          ),
                                          child: Text(
                                            item.paymentType.replaceAll('_', ' '),
                                            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: paymentColor),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      '${item.consignorName} → ${item.consigneeName} (${item.toLocation})',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)),
                                    ),
                                    const SizedBox(height: 4),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          item.godownNames.isNotEmpty ? 'Godown: ${item.godownNames.join(', ')}' : '',
                                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF0F766E), fontWeight: FontWeight.w700),
                                        ),
                                        Text(
                                          '₹${item.freightTotal.toStringAsFixed(0)}',
                                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF0F172A)),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    }

                    // Polished Desktop Ledger Table (Sticky Header + Zebra Rows)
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
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: const BoxDecoration(
                              color: Color(0xFFF8FAFC),
                              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                            ),
                            child: const Row(
                              children: [
                                SizedBox(
                                  width: 125,
                                  child: Text('GC NO / DATE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                                SizedBox(width: 10),
                                Expanded(
                                  flex: 3,
                                  child: Text('CONSIGNOR', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                                SizedBox(width: 10),
                                Expanded(
                                  flex: 3,
                                  child: Text('CONSIGNEE / DEST', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                                SizedBox(width: 10),
                                SizedBox(
                                  width: 96,
                                  child: Text('GODOWN', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                                SizedBox(width: 8),
                                SizedBox(
                                  width: 52,
                                  child: Text('PKGS', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                                SizedBox(width: 10),
                                SizedBox(
                                  width: 88,
                                  child: Text('PAYMENT', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                                SizedBox(width: 10),
                                SizedBox(
                                  width: 112,
                                  child: Text('FREIGHT / BAL', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.4)),
                                ),
                                SizedBox(width: 8),
                                SizedBox(
                                  width: 38,
                                  child: Text('', textAlign: TextAlign.center),
                                ),
                              ],
                            ),
                          ),
                          // Scrollable Table Rows
                          Expanded(
                            child: ListView.separated(
                              itemCount: filteredList.length,
                              separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                              itemBuilder: (context, index) {
                                final item = filteredList[index];
                                final paymentColor = _getPaymentColor(item.paymentType);
                                final totalPkgs = item.goods.fold<int>(0, (sum, g) => sum + (g.articleCount ?? 0));
                                final dateShort = item.date.split('T').first;
                                final isEven = index.isEven;

                                return Material(
                                  color: isEven ? Colors.white : const Color(0xFFFAFBFC),
                                  child: InkWell(
                                    onTap: () => _showGcDetailModal(item),
                                    hoverColor: const Color(0xFFEEF2FF).withValues(alpha: 0.6),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                                      child: Row(
                                        children: [
                                          SizedBox(
                                            width: 125,
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  item.gcNumber,
                                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: Color(0xFF1D4ED8), fontFamily: 'monospace'),
                                                ),
                                                Text(
                                                  dateShort,
                                                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            flex: 3,
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  item.consignorName,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Color(0xFF0F172A)),
                                                ),
                                                if (item.ewbNumber != null && item.ewbNumber!.trim().isNotEmpty)
                                                  Text(
                                                    'EWB: ${item.ewbNumber}',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B), fontFamily: 'monospace'),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            flex: 3,
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  item.consigneeName,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Color(0xFF0F172A)),
                                                ),
                                                Text(
                                                  item.toLocation,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          SizedBox(
                                            width: 96,
                                            child: item.godownNames.isNotEmpty
                                                ? Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                                    decoration: BoxDecoration(
                                                      color: const Color(0xFFF0FDFA),
                                                      borderRadius: BorderRadius.circular(6),
                                                      border: Border.all(color: const Color(0xFF99F6E4)),
                                                    ),
                                                    child: Text(
                                                      item.godownNames.join(', '),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF0F766E)),
                                                    ),
                                                  )
                                                : const Text('-', style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8))),
                                          ),
                                          const SizedBox(width: 8),
                                          SizedBox(
                                            width: 52,
                                            child: Text(
                                              totalPkgs > 0 ? '$totalPkgs' : '-',
                                              textAlign: TextAlign.right,
                                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF1E293B)),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          SizedBox(
                                            width: 88,
                                            child: Center(
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                decoration: BoxDecoration(
                                                  color: paymentColor.withValues(alpha: 0.1),
                                                  borderRadius: BorderRadius.circular(6),
                                                  border: Border.all(color: paymentColor.withValues(alpha: 0.3)),
                                                ),
                                                child: Text(
                                                  item.paymentType.replaceAll('_', ' '),
                                                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: paymentColor),
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          SizedBox(
                                            width: 112,
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.end,
                                              children: [
                                                Text(
                                                  '₹${item.freightTotal.toStringAsFixed(0)}',
                                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: Color(0xFF0F172A)),
                                                ),
                                                if (item.balanceFreight > 0)
                                                  Text(
                                                    'Bal ₹${item.balanceFreight.toStringAsFixed(0)}',
                                                    style: const TextStyle(color: Color(0xFFDC2626), fontSize: 10.5, fontWeight: FontWeight.w800),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          SizedBox(
                                            width: 38,
                                            child: IconButton(
                                              padding: EdgeInsets.zero,
                                              constraints: const BoxConstraints(),
                                              tooltip: 'View / Print GC',
                                              icon: const Icon(Icons.open_in_new_rounded, size: 17, color: Color(0xFF4F46E5)),
                                              onPressed: () => _showGcDetailModal(item),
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Live Filtered KPI Row
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Row(
            children: [
              _buildStatPill('TOTAL GDMS', '${filtered.length}', Icons.local_shipping_rounded, const Color(0xFF059669)),
              const SizedBox(width: 14),
              _buildStatPill('LOADED GCS', '$totalGcs', Icons.inventory_2_rounded, const Color(0xFF2563EB)),
              const SizedBox(width: 14),
              _buildStatPill('MEMO FREIGHT', '₹${totalMemo.toStringAsFixed(0)}', Icons.payments_rounded, const Color(0xFF0F172A)),
              const SizedBox(width: 14),
              _buildStatPill('BALANCE', '₹${totalBalance.toStringAsFixed(0)}', Icons.account_balance_wallet_rounded, const Color(0xFFD97706)),
            ],
          ),
        ),

        // Search & Filter Bar
        Container(
          padding: const EdgeInsets.all(14),
          margin: const EdgeInsets.only(bottom: 16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 320,
                child: TextField(
                  controller: _gdmSearchController,
                  onChanged: _onGdmSearchChanged,
                  decoration: InputDecoration(
                    hintText: 'Search GDM #, Vehicle, Driver, Destination...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 19),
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
                items: const [
                  DropdownMenuItem(value: 'ALL', child: Text('All Status')),
                  DropdownMenuItem(value: 'Created', child: Text('Created')),
                  DropdownMenuItem(value: 'In Transit', child: Text('In Transit')),
                  DropdownMenuItem(value: 'Delivered', child: Text('Delivered')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _gdmStatusFilter = v);
                },
              ),
              Wrap(
                spacing: 6,
                children: [
                  for (final opt in const [
                    ('ALL', 'All Dates'),
                    ('TODAY', 'Today'),
                    ('7D', '7 Days'),
                    ('30D', '30 Days'),
                  ])
                    ChoiceChip(
                      label: Text(opt.$2),
                      selected: _gdmDateFilter == opt.$1,
                      onSelected: (_) => setState(() => _gdmDateFilter = opt.$1),
                    ),
                ],
              ),
            ],
          ),
        ),

        // GDM List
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
                                child: ListView.separated(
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
                            ],
                          ),
                        ),
        ),
      ],
    );
  }
}
