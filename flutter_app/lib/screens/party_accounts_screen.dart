import 'package:flutter/material.dart';
import '../widgets/desktop_scroll_widgets.dart';
import '../services/api_service.dart';
import '../widgets/period_filter_bar.dart';

class Party {
  final String id;
  final String name;

  Party({required this.id, required this.name});

  factory Party.fromJson(Map<String, dynamic> json) {
    return Party(
      id: json['id'].toString(),
      name: json['name']?.toString() ?? 'Unknown',
    );
  }
}

class LedgerEntry {
  final String id;
  final DateTime date;
  final String reference;
  final String remarks;
  final String type; // 'DEBIT' or 'CREDIT'
  final double amount;
  final double balance;

  LedgerEntry({
    required this.id,
    required this.date,
    required this.reference,
    required this.remarks,
    required this.type,
    required this.amount,
    required this.balance,
  });

  factory LedgerEntry.fromJson(Map<String, dynamic> json) {
    return LedgerEntry(
      id: json['id'].toString(),
      date: DateTime.parse(json['date']),
      reference: json['reference']?.toString() ?? '',
      remarks: json['remarks']?.toString() ?? '',
      type: json['type']?.toString() ?? '',
      amount: double.tryParse(json['amount']?.toString() ?? '0') ?? 0,
      balance: double.tryParse(json['balance']?.toString() ?? '0') ?? 0,
    );
  }
}

class PartyAccountsScreen extends StatefulWidget {
  const PartyAccountsScreen({super.key});

  @override
  State<PartyAccountsScreen> createState() => _PartyAccountsScreenState();
}

class _PartyAccountsScreenState extends State<PartyAccountsScreen> {
  String _partyType = 'Consignee'; // 'Consignee' or 'Consignor'
  List<Party> _parties = [];
  Party? _selectedParty;

  List<LedgerEntry> _ledgerData = [];
  double _currentBalance = 0;
  double _openingBalance = 0;
  PeriodFilterSelection _period = PeriodFilterSelection.allTime;
  bool _isLoadingLedger = false;
  int _page = 1;
  bool _hasMore = true;

  bool _isSavingPayment = false;
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _referenceController = TextEditingController();
  final TextEditingController _remarksController = TextEditingController();
  String _paymentMode = 'Bank Transfer';
  String _dateText = DateTime.now().toIso8601String().split('T')[0];

  final ScrollController _scrollController = ScrollController();

  static const List<Color> _themeGradient = [Color(0xFF4F46E5), Color(0xFF3730A3)];
  static const Color _themePrimary = Color(0xFF4F46E5);

  @override
  void initState() {
    super.initState();
    _fetchParties();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _amountController.dispose();
    _referenceController.dispose();
    _remarksController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >= _scrollController.position.maxScrollExtent - 200 &&
        !_isLoadingLedger && _hasMore) {
      _fetchLedger(_page + 1);
    }
  }

  void _onPartyTypeChanged(String type) {
    setState(() {
      _partyType = type;
      _selectedParty = null;
      _ledgerData = [];
      _currentBalance = 0;
      _page = 1;
      _hasMore = true;
    });
    _fetchParties();
  }

  Future<void> _fetchParties() async {
    try {
      final endpoint = _partyType == 'Consignee' ? 'consignees' : 'consignors';
      final res = await ApiService.getParties(endpoint, limit: 5000);
      if (mounted) {
        setState(() {
          _parties = res.map((e) => Party.fromJson(e)).toList();
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to load $_partyType profiles: $e'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  Future<void> _fetchLedger(int pageNum) async {
    if (_selectedParty == null) return;
    setState(() => _isLoadingLedger = true);

    try {
      final endpoint = _partyType == 'Consignee' ? 'consignees' : 'consignors';
      final res = await ApiService.getPartyLedger(
        endpoint,
        _selectedParty!.id,
        page: pageNum,
        limit: 20,
        fromDate: _period.fromDate,
        toDate: _period.toDate,
      );
      final List data = res['ledger'] ?? [];
      final newEntries = data.map((e) => LedgerEntry.fromJson(e)).toList();

      if (mounted) {
        setState(() {
          if (pageNum == 1) {
            _ledgerData = newEntries;
          } else {
            _ledgerData.addAll(newEntries);
          }
          _openingBalance = double.tryParse(res['openingBalance']?.toString() ?? '0') ?? 0;
          _currentBalance = double.tryParse(res['currentBalance']?.toString() ?? '0') ?? 0;
          _page = pageNum;
          final totalPages = int.tryParse(res['totalPages']?.toString() ?? '1') ?? 1;
          _hasMore = (res['hasMore'] == true) || (pageNum < totalPages);
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to load ledger: $e'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoadingLedger = false);
    }
  }

  Future<bool> _handleRecordPayment() async {
    final amt = double.tryParse(_amountController.text);
    if (amt == null || amt <= 0 || _selectedParty == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a party and enter a valid positive payment amount'),
          backgroundColor: Color(0xFFDC2626),
        ),
      );
      return false;
    }
    final parsedDate = DateTime.tryParse(_dateText.trim());
    if (parsedDate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Invalid date format. Please use YYYY-MM-DD (e.g. 2026-12-24).'),
          backgroundColor: Color(0xFFDC2626),
        ),
      );
      return false;
    }

    setState(() => _isSavingPayment = true);
    bool success = false;
    try {
      final payload = {
        'partyType': _partyType.toLowerCase(),
        'partyId': _selectedParty!.id,
        'amount': amt,
        'paymentMode': _paymentMode,
        'reference': _referenceController.text.trim(),
        'remarks': _remarksController.text.trim(),
        'date': parsedDate.toIso8601String().split('T').first,
      };

      await ApiService.savePartyPayment(payload);
      _amountController.clear();
      _referenceController.clear();
      _remarksController.clear();
      await _fetchLedger(1);
      success = true;

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 10),
                Text('Payment of ₹ ${amt.toStringAsFixed(2)} reconciled successfully!'),
              ],
            ),
            backgroundColor: const Color(0xFF10B981),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to record payment: $e'),
            backgroundColor: const Color(0xFFDC2626),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSavingPayment = false);
    }
    return success;
  }

  Widget _buildGlassCard({required Widget child, Color? bgColor, Color? borderColor, EdgeInsetsGeometry? padding}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      padding: padding ?? const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: bgColor ?? Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor ?? const Color(0xFFE2E8F0), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.04),
            blurRadius: 16,
            offset: const Offset(0, 4),
          )
        ],
      ),
      child: child,
    );
  }

  InputDecoration _inputDeco({
    String? hintText,
    String? prefixText,
    IconData? prefixIcon,
  }) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
      prefixText: prefixText,
      prefixStyle: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
      prefixIcon: prefixIcon != null ? Icon(prefixIcon, size: 18, color: const Color(0xFF64748B)) : null,
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _themePrimary, width: 1.8),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 750;
    if (isMobile) return _buildMobileLayout(context);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: AutoSmoothScroll(
        padding: const EdgeInsets.all(24),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1240),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top Executive Header
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                  margin: const EdgeInsets.only(bottom: 24),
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
                            colors: _themeGradient,
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: [
                            BoxShadow(
                              color: _themePrimary.withValues(alpha: 0.35),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: const Icon(Icons.account_balance_wallet_rounded, color: Colors.white, size: 26),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Party Accounts & Statement Ledger',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A),
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Receivables & payables tracking, real-time running ledger statements & payment reconciliation',
                              style: TextStyle(
                                fontSize: 13,
                                color: Colors.blueGrey.shade600,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Party Type Toggle Pills
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          children: [
                            _buildToggleBtn('Consignee', Icons.storefront_rounded),
                            _buildToggleBtn('Consignor', Icons.domain_rounded),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Left Column: Selection & Payment Form
                    Expanded(
                      flex: 4,
                      child: Column(
                        children: [
                          // Party Selector Card
                          _buildGlassCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: _themePrimary.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        _partyType.toUpperCase(),
                                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 10, color: _themePrimary, letterSpacing: 1),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    const Text('SELECT PARTY ACCOUNT', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Color(0xFF0F172A), letterSpacing: 0.5)),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                DropdownButtonFormField<Party>(
                                  value: _selectedParty,
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                    filled: true,
                                    fillColor: const Color(0xFFF8FAFC),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _themePrimary, width: 1.8)),
                                    hintText: 'Choose ${_partyType.toLowerCase()} profile...',
                                    hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
                                  ),
                                  items: _parties.map((p) => DropdownMenuItem(value: p, child: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)))).toList(),
                                  onChanged: (p) {
                                    setState(() {
                                      _selectedParty = p;
                                    });
                                    _fetchLedger(1);
                                  },
                                ),
                                
                                // Hero Balance Tile
                                if (_selectedParty != null) ...[
                                  const SizedBox(height: 18),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(20),
                                    decoration: BoxDecoration(
                                      color: _currentBalance > 0
                                          ? const Color(0xFFFEF2F2)
                                          : (_currentBalance < 0 ? const Color(0xFFF0FDF4) : const Color(0xFFF8FAFC)),
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(
                                        color: _currentBalance > 0
                                            ? const Color(0xFFFECACA)
                                            : (_currentBalance < 0 ? const Color(0xFFBBF7D0) : const Color(0xFFE2E8F0)),
                                      ),
                                    ),
                                    child: Column(
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              _currentBalance > 0 ? Icons.arrow_upward_rounded : (_currentBalance < 0 ? Icons.arrow_downward_rounded : Icons.check_circle_rounded),
                                              size: 14,
                                              color: _currentBalance > 0 ? const Color(0xFFDC2626) : (_currentBalance < 0 ? const Color(0xFF16A34A) : const Color(0xFF64748B)),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              _currentBalance > 0 ? 'RECEIVABLE DUE (THEY OWE)' : (_currentBalance < 0 ? 'ADVANCE CREDIT (WE OWE)' : 'ACCOUNT SETTLED EVEN'),
                                              style: TextStyle(
                                                fontWeight: FontWeight.w900,
                                                fontSize: 10,
                                                letterSpacing: 0.8,
                                                color: _currentBalance > 0 ? const Color(0xFFDC2626) : (_currentBalance < 0 ? const Color(0xFF15803D) : const Color(0xFF64748B)),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          '₹ ${_currentBalance.abs().toStringAsFixed(2)}',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w900,
                                            fontSize: 32,
                                            color: _currentBalance > 0 ? const Color(0xFFDC2626) : (_currentBalance < 0 ? const Color(0xFF15803D) : const Color(0xFF0F172A)),
                                            letterSpacing: -0.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),

                          // Direct Payment Receipt Form
                          if (_selectedParty != null)
                            _buildGlassCard(
                              bgColor: const Color(0xFFF0FDF4),
                              borderColor: const Color(0xFFBBF7D0),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFDCFCE7),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: const Text(
                                          'PAYMENT',
                                          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 10, color: Color(0xFF15803D), letterSpacing: 1),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      const Text('RECORD PAYMENT RECEIVED', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Color(0xFF0F172A), letterSpacing: 0.5)),
                                    ],
                                  ),
                                  const SizedBox(height: 16),
                                  
                                  const Text('COLLECTION AMOUNT (₹) *', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.5)),
                                  const SizedBox(height: 6),
                                  TextFormField(
                                    controller: _amountController,
                                    decoration: InputDecoration(
                                      prefixText: '₹ ',
                                      prefixStyle: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF0F172A), fontSize: 18),
                                      filled: true,
                                      fillColor: Colors.white,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF10B981), width: 1.8)),
                                    ),
                                    keyboardType: TextInputType.number,
                                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                                    onChanged: (v) => setState(() {}),
                                  ),
                                  const SizedBox(height: 14),
                                  
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            const Text('PAYMENT DATE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.5)),
                                            const SizedBox(height: 6),
                                            TextFormField(
                                              initialValue: _dateText,
                                              decoration: _inputDeco(prefixIcon: Icons.calendar_today_rounded),
                                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                                              onChanged: (v) => _dateText = v,
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            const Text('PAYMENT MODE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.5)),
                                            const SizedBox(height: 6),
                                            DropdownButtonFormField<String>(
                                              value: _paymentMode,
                                              decoration: InputDecoration(
                                                filled: true,
                                                fillColor: Colors.white,
                                                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                                                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                                                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF10B981), width: 1.8)),
                                              ),
                                              items: ['Bank Transfer', 'Cash', 'Cheque', 'UPI'].map((s) => DropdownMenuItem(value: s, child: Text(s, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)))).toList(),
                                              onChanged: (v) => setState(() => _paymentMode = v!),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 14),
                                  
                                  const Text('REFERENCE / UTR / CHEQUE NUMBER', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.5)),
                                  const SizedBox(height: 6),
                                  TextFormField(
                                    controller: _referenceController,
                                    decoration: _inputDeco(hintText: 'e.g. NEFT-12345678 or CHQ-0012', prefixIcon: Icons.receipt_long_rounded),
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                  ),
                                  const SizedBox(height: 14),

                                  const Text('REMARKS / NARRATION', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.5)),
                                  const SizedBox(height: 6),
                                  TextFormField(
                                    controller: _remarksController,
                                    decoration: _inputDeco(hintText: 'Optional settlement notes'),
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  const SizedBox(height: 20),
                                  
                                  Container(
                                    width: double.infinity,
                                    height: 48,
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        colors: [Color(0xFF059669), Color(0xFF10B981)],
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                      boxShadow: [
                                        BoxShadow(
                                          color: const Color(0xFF10B981).withValues(alpha: 0.35),
                                          blurRadius: 10,
                                          offset: const Offset(0, 4),
                                        ),
                                      ],
                                    ),
                                    child: ElevatedButton.icon(
                                      onPressed: (_isSavingPayment || _amountController.text.isEmpty) ? null : _handleRecordPayment,
                                      icon: _isSavingPayment
                                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                                          : const Icon(Icons.check_circle_outline_rounded, size: 20),
                                      label: Text(_isSavingPayment ? 'RECONCILING...' : 'RECONCILE & RECORD RECEIPT'),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        foregroundColor: Colors.white,
                                        shadowColor: Colors.transparent,
                                        textStyle: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 0.5),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    
                    const SizedBox(width: 24),
                    
                    // Right Column: Running Statement Ledger
                    Expanded(
                      flex: 8,
                      child: _buildGlassCard(
                        padding: EdgeInsets.zero,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Ledger Title Header
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                                decoration: const BoxDecoration(
                                  color: Color(0xFFF8FAFC),
                                  border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: _themePrimary.withValues(alpha: 0.1),
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                          child: const Icon(Icons.receipt_long_rounded, color: _themePrimary, size: 20),
                                        ),
                                        const SizedBox(width: 12),
                                        Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              _selectedParty != null ? '${_selectedParty!.name} Statement' : 'Running Statement Ledger',
                                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: Color(0xFF0F172A)),
                                            ),
                                            Text(
                                              _selectedParty != null
                                                  ? 'Complete chronological debit & credit transaction history'
                                                  : 'Select a party on the left to inspect transactions',
                                              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        border: Border.all(color: const Color(0xFFE2E8F0)),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        '${_ledgerData.length} Transactions',
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF334155)),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    PeriodFilterBar(
                                      selection: _period,
                                      accentColor: _themePrimary,
                                      onChanged: (next) {
                                        setState(() => _period = next);
                                        if (_selectedParty != null) _fetchLedger(1);
                                      },
                                    ),
                                    if (_selectedParty != null && _period.fromDate != null) ...[
                                      const SizedBox(height: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFFFBEB),
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: const Color(0xFFFDE68A)),
                                        ),
                                        child: Text(
                                          'Opening Balance (B/F): ₹${_openingBalance.abs().toStringAsFixed(2)} ${_openingBalance >= 0 ? 'DR' : 'CR'}',
                                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF92400E)),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              
                              if (_selectedParty == null)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 80, horizontal: 24),
                                  child: Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(20),
                                          decoration: const BoxDecoration(
                                            color: Color(0xFFF1F5F9),
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(Icons.person_search_rounded, size: 48, color: Color(0xFF94A3B8)),
                                        ),
                                        const SizedBox(height: 16),
                                        const Text(
                                          'No Party Account Selected',
                                          style: TextStyle(color: Color(0xFF1E293B), fontWeight: FontWeight.w800, fontSize: 16),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          'Select a ${_partyType.toLowerCase()} on the left to view their live running ledger and record payments.',
                                          style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                                          textAlign: TextAlign.center,
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              else if (_ledgerData.isEmpty && !_isLoadingLedger)
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 80, horizontal: 24),
                                  child: Center(
                                    child: Text(
                                      'No transactions found for this party.\nPost new GC bilties or record advance receipts to populate.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.w600, height: 1.5),
                                    ),
                                  ),
                                )
                              else ...[
                                // Table Header
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFF8FAFC),
                                    border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                                  ),
                                  child: const Row(
                                    children: [
                                      SizedBox(width: 100, child: Text('DATE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.5))),
                                      Expanded(child: Text('VOUCHER / REFERENCE & REMARKS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.5))),
                                      SizedBox(width: 110, child: Text('DEBIT (₹)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFFDC2626), letterSpacing: 0.5), textAlign: TextAlign.right)),
                                      SizedBox(width: 110, child: Text('CREDIT (₹)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF15803D), letterSpacing: 0.5), textAlign: TextAlign.right)),
                                      SizedBox(width: 130, child: Text('BALANCE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF475569), letterSpacing: 0.5), textAlign: TextAlign.right)),
                                    ],
                                  ),
                                ),

                                // Transaction List
                                SizedBox(
                                  height: 520,
                                  child: ListView.separated(
                                    controller: _scrollController,
                                    itemCount: _ledgerData.length + (_hasMore ? 1 : 0),
                                    separatorBuilder: (context, index) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                                    itemBuilder: (context, index) {
                                      if (index == _ledgerData.length) {
                                        return Padding(
                                          padding: const EdgeInsets.all(24.0),
                                          child: Center(
                                            child: _isLoadingLedger
                                                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(color: _themePrimary, strokeWidth: 2))
                                                : const Text('Scroll for more transactions', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                                          ),
                                        );
                                      }
                                      
                                      final entry = _ledgerData[index];
                                      return Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                                        child: Row(
                                          children: [
                                            // Date
                                            SizedBox(
                                              width: 100,
                                              child: Text(
                                                entry.date.toIso8601String().split('T')[0],
                                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, fontFamily: 'monospace', color: Color(0xFF64748B)),
                                              ),
                                            ),

                                            // Reference & Remarks
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    entry.reference,
                                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF0F172A)),
                                                  ),
                                                  if (entry.remarks.isNotEmpty)
                                                    Padding(
                                                      padding: const EdgeInsets.only(top: 2),
                                                      child: Text(
                                                        entry.remarks,
                                                        style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade500, fontWeight: FontWeight.w500),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),

                                            // Debit
                                            SizedBox(
                                              width: 110,
                                              child: Text(
                                                entry.type == 'DEBIT' ? entry.amount.toStringAsFixed(2) : '-',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 13,
                                                  color: entry.type == 'DEBIT' ? const Color(0xFFDC2626) : const Color(0xFFCBD5E1),
                                                ),
                                                textAlign: TextAlign.right,
                                              ),
                                            ),

                                            // Credit
                                            SizedBox(
                                              width: 110,
                                              child: Text(
                                                entry.type == 'CREDIT' ? entry.amount.toStringAsFixed(2) : '-',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 13,
                                                  color: entry.type == 'CREDIT' ? const Color(0xFF15803D) : const Color(0xFFCBD5E1),
                                                ),
                                                textAlign: TextAlign.right,
                                              ),
                                            ),

                                            // Running Balance
                                            SizedBox(
                                              width: 130,
                                              child: Row(
                                                mainAxisAlignment: MainAxisAlignment.end,
                                                children: [
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                    decoration: BoxDecoration(
                                                      color: entry.balance > 0
                                                          ? const Color(0xFFFEF2F2)
                                                          : (entry.balance < 0 ? const Color(0xFFF0FDF4) : const Color(0xFFF1F5F9)),
                                                      borderRadius: BorderRadius.circular(6),
                                                    ),
                                                    child: Text(
                                                      '₹ ${entry.balance.abs().toStringAsFixed(2)} ${entry.balance > 0 ? 'Dr' : (entry.balance < 0 ? 'Cr' : '')}', 
                                                      style: TextStyle(
                                                        fontWeight: FontWeight.w900,
                                                        fontSize: 12,
                                                        color: entry.balance > 0
                                                            ? const Color(0xFFDC2626)
                                                            : (entry.balance < 0 ? const Color(0xFF15803D) : const Color(0xFF64748B)),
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
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildToggleBtn(String title, IconData icon) {
    final isActive = _partyType == title;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _onPartyTypeChanged(title),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isActive ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: isActive
              ? [
                  BoxShadow(
                    color: const Color(0xFF0F172A).withValues(alpha: 0.08),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  )
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: isActive ? _themePrimary : const Color(0xFF64748B)),
            const SizedBox(width: 6),
            Text(
              title,
              style: TextStyle(
                fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                fontSize: 12,
                color: isActive ? _themePrimary : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // MOBILE LAYOUT (< 750px) — Party Ledger
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildMobileLayout(BuildContext context) {
    final isReceivable = _currentBalance > 0;
    final isSettled = _currentBalance.abs() < 0.01;

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: Column(
        children: [
          // Slim 1-Row Top Bar
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          children: [
                            Expanded(child: _buildMobileTypeTab('Consignee', Icons.storefront_rounded)),
                            Expanded(child: _buildMobileTypeTab('Consignor', Icons.domain_rounded)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        _fetchParties();
                        if (_selectedParty != null) _fetchLedger(1);
                      },
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: const Icon(Icons.refresh_rounded, size: 19, color: Color(0xFF475569)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // Searchable Party Picker Trigger
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _showMobilePartyPicker,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _selectedParty != null ? _themePrimary.withValues(alpha: 0.45) : const Color(0xFFCBD5E1),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: _selectedParty != null ? _themePrimary : const Color(0xFF64748B),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _selectedParty != null
                                ? _selectedParty!.name
                                : 'Tap to search & select $_partyType (${_parties.length})...',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: _selectedParty != null ? FontWeight.w800 : FontWeight.w600,
                              color: _selectedParty != null ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                        const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: Color(0xFF64748B)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                PeriodFilterBar(
                  selection: _period,
                  accentColor: _themePrimary,
                  onChanged: (next) {
                    setState(() => _period = next);
                    if (_selectedParty != null) _fetchLedger(1);
                  },
                ),
              ],
            ),
          ),

          // Body
          Expanded(
            child: _selectedParty == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: BoxDecoration(
                              color: _themePrimary.withValues(alpha: 0.1),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.account_balance_wallet_rounded, size: 36, color: _themePrimary),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Select a $_partyType',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Tap the search bar above to view running statement & record payments.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.5, color: Colors.blueGrey.shade600, height: 1.4),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton.icon(
                            onPressed: _showMobilePartyPicker,
                            icon: const Icon(Icons.search_rounded, size: 18),
                            label: Text('Browse $_partyType List', style: const TextStyle(fontWeight: FontWeight.w800)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _themePrimary,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : RefreshIndicator(
                    color: _themePrimary,
                    onRefresh: () => _fetchLedger(1),
                    child: ListView.builder(
                      controller: _scrollController,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                      itemCount: _ledgerData.length + 2,
                      itemBuilder: (ctx, idx) {
                        // Index 0: Navy Balance Hero Card
                        if (idx == 0) {
                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF0F172A).withValues(alpha: 0.16),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        _partyType.toUpperCase(),
                                        style: const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFFCBD5E1),
                                          letterSpacing: 0.8,
                                        ),
                                      ),
                                    ),
                                    const Spacer(),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: isSettled
                                            ? const Color(0xFF10B981).withValues(alpha: 0.2)
                                            : isReceivable
                                                ? const Color(0xFFF59E0B).withValues(alpha: 0.2)
                                                : const Color(0xFF10B981).withValues(alpha: 0.2),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        isSettled
                                            ? 'SETTLED'
                                            : isReceivable
                                                ? 'OUTSTANDING'
                                                : 'CREDIT / ADVANCE',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: isSettled
                                              ? const Color(0xFF34D399)
                                              : isReceivable
                                                  ? const Color(0xFFFBBF24)
                                                  : const Color(0xFF34D399),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  _selectedParty!.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    height: 1.25,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text(
                                            'NET BALANCE',
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF94A3B8),
                                              letterSpacing: 0.6,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '₹ ${_currentBalance.abs().toStringAsFixed(2)}',
                                            style: TextStyle(
                                              fontSize: 24,
                                              fontWeight: FontWeight.w900,
                                              color: isReceivable ? const Color(0xFFFBBF24) : const Color(0xFF34D399),
                                              letterSpacing: -0.5,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    ElevatedButton.icon(
                                      onPressed: _showMobilePaymentSheet,
                                      icon: const Icon(Icons.add_rounded, size: 18),
                                      label: const Text('Record Payment', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: const Color(0xFF10B981),
                                        foregroundColor: Colors.white,
                                        elevation: 0,
                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        }

                        // Last index: Loading / Empty / Load More
                        if (idx == _ledgerData.length + 1) {
                          if (_isLoadingLedger) {
                            return const Padding(
                              padding: EdgeInsets.all(20),
                              child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
                            );
                          }
                          if (_ledgerData.isEmpty) {
                            return Container(
                              padding: const EdgeInsets.all(24),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: const Color(0xFFE2E8F0)),
                              ),
                              child: const Center(
                                child: Text(
                                  'No ledger entries found for this party.',
                                  style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w600, fontSize: 13),
                                ),
                              ),
                            );
                          }
                          if (_hasMore) {
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: OutlinedButton(
                                onPressed: () => _fetchLedger(_page + 1),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: _themePrimary,
                                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                child: const Text('Load Older Entries', style: TextStyle(fontWeight: FontWeight.w700)),
                              ),
                            );
                          }
                          return const SizedBox.shrink();
                        }

                        // Ledger Entry Card
                        final entry = _ledgerData[idx - 1];
                        final isDebit = entry.type.toUpperCase() == 'DEBIT';
                        final accent = isDebit ? const Color(0xFFEF4444) : const Color(0xFF10B981);

                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Container(width: 4, color: accent),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: accent.withValues(alpha: 0.12),
                                                  borderRadius: BorderRadius.circular(5),
                                                ),
                                                child: Text(
                                                  isDebit ? 'DEBIT' : 'CREDIT',
                                                  style: TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w900,
                                                    color: accent,
                                                    letterSpacing: 0.4,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  entry.reference.isNotEmpty ? entry.reference : 'Ledger Entry',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w800,
                                                    color: Color(0xFF0F172A),
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                entry.date.toIso8601String().split('T')[0],
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: Color(0xFF64748B),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Row(
                                            crossAxisAlignment: CrossAxisAlignment.end,
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  entry.remarks.isNotEmpty ? entry.remarks : '—',
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    color: Color(0xFF475569),
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Column(
                                                crossAxisAlignment: CrossAxisAlignment.end,
                                                children: [
                                                  Text(
                                                    '${isDebit ? '+' : '-'} ₹${entry.amount.toStringAsFixed(2)}',
                                                    style: TextStyle(
                                                      fontSize: 14.5,
                                                      fontWeight: FontWeight.w900,
                                                      color: accent,
                                                    ),
                                                  ),
                                                  Text(
                                                    'Bal: ₹${entry.balance.toStringAsFixed(2)}',
                                                    style: const TextStyle(
                                                      fontSize: 10.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: Color(0xFF64748B),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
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
  }

  Widget _buildMobileTypeTab(String title, IconData icon) {
    final isActive = _partyType == title;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _onPartyTypeChanged(title),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 7),
        decoration: BoxDecoration(
          color: isActive ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          boxShadow: isActive
              ? [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 4, offset: const Offset(0, 1))]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14, color: isActive ? _themePrimary : const Color(0xFF64748B)),
            const SizedBox(width: 5),
            Text(
              '${title}s',
              style: TextStyle(
                fontSize: 12,
                fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                color: isActive ? _themePrimary : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showMobilePartyPicker() {
    String query = '';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final filtered = query.isEmpty
              ? _parties
              : _parties.where((p) => p.name.toLowerCase().contains(query.toLowerCase())).toList();

          return Container(
            height: MediaQuery.of(ctx).size.height * 0.78,
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(2)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                  child: Row(
                    children: [
                      Text(
                        'Select $_partyType',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                      ),
                      const Spacer(),
                      Text(
                        '${filtered.length} parties',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    autofocus: true,
                    decoration: _inputDeco(
                      hintText: 'Search $_partyType name...',
                      prefixIcon: Icons.search_rounded,
                    ),
                    onChanged: (v) => setModalState(() => query = v.trim()),
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                    itemBuilder: (_, i) {
                      final p = filtered[i];
                      final isSelected = _selectedParty?.id == p.id;
                      return ListTile(
                        dense: true,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        tileColor: isSelected ? _themePrimary.withValues(alpha: 0.08) : null,
                        title: Text(
                          p.name,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: isSelected ? FontWeight.w900 : FontWeight.w700,
                            color: isSelected ? _themePrimary : const Color(0xFF0F172A),
                          ),
                        ),
                        trailing: isSelected
                            ? const Icon(Icons.check_circle_rounded, color: _themePrimary, size: 20)
                            : const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8), size: 18),
                        onTap: () {
                          Navigator.pop(ctx);
                          setState(() {
                            _selectedParty = p;
                            _ledgerData = [];
                            _page = 1;
                            _hasMore = true;
                          });
                          _fetchLedger(1);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showMobilePaymentSheet() {
    if (_selectedParty == null) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
          return Container(
            padding: EdgeInsets.fromLTRB(16, 12, 16, bottomInset + 20),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      const Icon(Icons.payments_rounded, color: Color(0xFF10B981), size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Record Payment Received',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                            ),
                            Text(
                              _selectedParty!.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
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
                  const SizedBox(height: 14),
                  const Text('AMOUNT (₹) *', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF475569))),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _amountController,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                    decoration: _inputDeco(prefixText: '₹ ', hintText: '0.00'),
                  ),
                  const SizedBox(height: 14),
                  const Text('PAYMENT MODE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF475569))),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ['Bank Transfer', 'Cash', 'UPI', 'Cheque'].map((mode) {
                      final active = _paymentMode == mode;
                      return ChoiceChip(
                        label: Text(mode, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: active ? Colors.white : const Color(0xFF334155))),
                        selected: active,
                        selectedColor: const Color(0xFF10B981),
                        backgroundColor: const Color(0xFFF1F5F9),
                        onSelected: (_) {
                          setModalState(() => _paymentMode = mode);
                          setState(() => _paymentMode = mode);
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('DATE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF475569))),
                            const SizedBox(height: 6),
                            InkWell(
                              onTap: () async {
                                final picked = await showDatePicker(
                                  context: ctx,
                                  initialDate: DateTime.tryParse(_dateText) ?? DateTime.now(),
                                  firstDate: DateTime(2020),
                                  lastDate: DateTime(2030),
                                );
                                if (picked != null) {
                                  final formatted = picked.toIso8601String().split('T')[0];
                                  setModalState(() => _dateText = formatted);
                                  setState(() => _dateText = formatted);
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: const Color(0xFFE2E8F0)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.calendar_today_rounded, size: 15, color: Color(0xFF64748B)),
                                    const SizedBox(width: 8),
                                    Text(_dateText, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('REFERENCE / UTR', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF475569))),
                            const SizedBox(height: 6),
                            TextFormField(
                              controller: _referenceController,
                              decoration: _inputDeco(hintText: 'UTR / Cheque #'),
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('REMARKS', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF475569))),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _remarksController,
                    decoration: _inputDeco(hintText: 'Optional note...'),
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 18),
                  ElevatedButton(
                    onPressed: _isSavingPayment
                        ? null
                        : () async {
                            final amt = double.tryParse(_amountController.text);
                            if (amt == null || amt <= 0) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Please enter a valid positive amount'),
                                  backgroundColor: Color(0xFFDC2626),
                                ),
                              );
                              return;
                            }
                            setModalState(() => _isSavingPayment = true);
                            final ok = await _handleRecordPayment();
                            if (ctx.mounted) setModalState(() {});
                            if (ok && ctx.mounted) Navigator.pop(ctx);
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: _isSavingPayment
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.2))
                        : const Text('CONFIRM & SAVE PAYMENT', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, letterSpacing: 0.4)),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
