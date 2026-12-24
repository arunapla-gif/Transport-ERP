import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/api_service.dart';
import '../services/pdf_service.dart';
import '../services/print_helper.dart';

class AssignedEwbScreen extends StatefulWidget {
  const AssignedEwbScreen({super.key});

  @override
  State<AssignedEwbScreen> createState() => _AssignedEwbScreenState();
}

class _AssignedEwbScreenState extends State<AssignedEwbScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Live NIC Assigned State (Tab 1)
  String _selectedCompany = 'BOTH'; // 'BOTH', 'AP', 'BELL'
  DateTime _selectedDate = DateTime.now();
  String _erpStatusFilter = 'ALL'; // 'ALL', 'EXPECTED', 'IN_GODOWN', 'BOOKED'
  String _searchQuery = '';
  bool _isSyncingNic = false;
  bool _hasSyncedOnce = false;
  String? _nicError;
  List<Map<String, dynamic>> _assignedItems = [];
  List<Map<String, dynamic>> _companyStatus = [];
  Map<String, dynamic> _assignedSummary = {};

  // Cache for inspected full EWBs so clicking Inspect/Print twice costs 0 extra calls
  final Map<String, Map<String, dynamic>> _ewbDetailCache = {};

  // Free DB Reports State (Tabs 2 & 3)
  bool _isLoadingReports = false;
  String _reportsCompany = 'ALL';
  int _reportsDays = 30;
  int _watchlistSubTab = 0; // 0 = Expiring/Expired, 1 = Pending Part-B
  Map<String, dynamic> _reportSummary = {};
  List<Map<String, dynamic>> _expiringWatchlist = [];
  List<Map<String, dynamic>> _pendingPartB = [];
  List<Map<String, dynamic>> _cewbs = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadDbReports();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  String _formatNicDate(DateTime d) {
    final dd = d.day.toString().padLeft(2, '0');
    final mm = d.month.toString().padLeft(2, '0');
    return '$dd/$mm/${d.year}';
  }

  Future<void> _syncAssignedFromNic() async {
    setState(() {
      _isSyncingNic = true;
      _nicError = null;
    });
    try {
      final res = await ApiService.getAssignedEWayBills(
        company: _selectedCompany,
        date: _formatNicDate(_selectedDate),
      );
      if (!mounted) return;
      setState(() {
        _hasSyncedOnce = true;
        _assignedItems = List<Map<String, dynamic>>.from(res['items'] ?? []);
        _companyStatus = List<Map<String, dynamic>>.from(res['companyStatus'] ?? []);
        _assignedSummary = Map<String, dynamic>.from(res['summary'] ?? {});
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _hasSyncedOnce = true;
        _nicError = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() => _isSyncingNic = false);
      }
    }
  }

  Future<void> _loadDbReports() async {
    setState(() => _isLoadingReports = true);
    try {
      final res = await ApiService.getEWayBillReports(
        company: _reportsCompany,
        days: _reportsDays,
      );
      if (!mounted) return;
      setState(() {
        _reportSummary = Map<String, dynamic>.from(res['summary'] ?? {});
        _expiringWatchlist = List<Map<String, dynamic>>.from(res['expiringWatchlist'] ?? []);
        _pendingPartB = List<Map<String, dynamic>>.from(res['pendingPartB'] ?? []);
        _cewbs = List<Map<String, dynamic>>.from(res['cewbs'] ?? []);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to load DB reports: $e'),
          backgroundColor: Colors.red.shade700,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoadingReports = false);
      }
    }
  }

  Future<Map<String, dynamic>?> _fetchFullEwb(
    String ewbNo, {
    String? company,
    Map<String, dynamic>? cachedRaw,
  }) async {
    if (cachedRaw != null && cachedRaw.isNotEmpty) {
      return {'rawData': cachedRaw, ...cachedRaw};
    }
    if (_ewbDetailCache.containsKey(ewbNo)) {
      return _ewbDetailCache[ewbNo];
    }
    try {
      final data = await ApiService.fetchEWayBill(ewbNo, company: company);
      _ewbDetailCache[ewbNo] = data;
      return data;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not fetch full EWB #$ewbNo: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
      return null;
    }
  }

  Future<void> _printEwb01(
    String ewbNo, {
    String? company,
    Map<String, dynamic>? cachedRaw,
  }) async {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Preparing Form GST EWB-01 (QR) for $ewbNo...'),
        duration: const Duration(seconds: 2),
      ),
    );
    final data = await _fetchFullEwb(ewbNo, company: company, cachedRaw: cachedRaw);
    if (data == null || !mounted) return;
    try {
      final bytes = await PdfService.generateEwb01Pdf(data);
      if (!mounted) return;
      await PrintHelper.printPdf(
        context,
        pdfBytes: bytes,
        fileName: 'EWB_$ewbNo.pdf',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('PDF generation failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _inspectEwbDialog(Map<String, dynamic> row) async {
    final ewbNo = (row['ewbNo'] ?? '').toString();
    final company = (row['company'] ?? 'AP').toString();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 12),
                Text('Fetching full E-Way Bill details from NIC...'),
              ],
            ),
          ),
        ),
      ),
    );

    final full = await _fetchFullEwb(ewbNo, company: company);
    if (!mounted) return;
    Navigator.of(context).pop(); // dismiss loader
    if (full == null) return;

    // If this was a self-generated EWB and the real consignor is already in Master, enrich the row immediately
    if (full['consignorInMaster'] == true && row['consignorName'] == null) {
      setState(() {
        row['consignorName'] = full['matchedConsignorName'] ?? full['fromTrdName'];
        row['consignorCity'] = full['matchedConsignorCity'] ?? full['fromPlace'];
        row['consignorGroup'] = full['matchedConsignorGroup'];
        row['inConsignorMaster'] = true;
      });
    }

    final items = (full['itemList'] is List) ? full['itemList'] as List : const [];
    final raw = (full['rawData'] is Map) ? full['rawData'] as Map : const {};
    final vehList = (raw['VehiclListDetails'] is List) ? raw['VehiclListDetails'] as List : const [];

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.qr_code_2_rounded, color: Color(0xFF0F172A)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'E-Way Bill #$ewbNo',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              ),
            ),
            _companyChip(company),
          ],
        ),
        content: SizedBox(
          width: 640,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    _kvPill('Generated', '${full['ewayBillDate'] ?? '-'}'),
                    _kvPill('Valid Upto', '${full['validUpto'] ?? '-'}'),
                    _kvPill('Doc No', '${full['docNo'] ?? '-'} (${full['docDate'] ?? '-'})'),
                    _kvPill('Invoice Value', 'Rs. ${full['totInvValue'] ?? 0}'),
                    _kvPill('Transporter ID', '${full['transporterId'] ?? '-'}'),
                  ],
                ),
                const Divider(height: 24),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _partyBox(
                        'FROM (CONSIGNOR)',
                        '${full['fromTrdName'] ?? '-'}',
                        'GSTIN: ${full['fromGstin'] ?? '-'}',
                        [
                          full['fromAddr1'],
                          full['fromAddr2'],
                          full['fromPlace'],
                          full['fromPincode'],
                        ].where((e) => e != null && e.toString().trim().isNotEmpty).join(', '),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _partyBox(
                        'TO (CONSIGNEE)',
                        '${full['toTrdName'] ?? '-'}',
                        'GSTIN: ${full['toGstin'] ?? '-'}',
                        [
                          full['toAddr1'],
                          full['toAddr2'],
                          full['toPlace'],
                          full['toPincode'],
                        ].where((e) => e != null && e.toString().trim().isNotEmpty).join(', '),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text(
                  'GOODS / HSN ITEMS',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF475569)),
                ),
                const SizedBox(height: 6),
                if (items.isEmpty)
                  const Text('No item breakdown returned by NIC.', style: TextStyle(fontSize: 13, color: Colors.grey))
                else
                  ...items.map((it) {
                    final m = it is Map ? it : const {};
                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE0E7FF),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'HSN ${m['hsnCode'] ?? '-'}',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF3730A3)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '${m['productName'] ?? m['productDesc'] ?? '-'}',
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                            ),
                          ),
                          Text(
                            'Qty: ${m['quantity'] ?? '-'} ${m['qtyUnit'] ?? ''}  |  Rs. ${m['taxableAmount'] ?? '-'}',
                            style: const TextStyle(fontSize: 12, color: Color(0xFF334155)),
                          ),
                        ],
                      ),
                    );
                  }),
                if (vehList.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text(
                    'PART-B VEHICLE HISTORY',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF475569)),
                  ),
                  const SizedBox(height: 6),
                  ...vehList.map((v) {
                    final m = v is Map ? v : const {};
                    return Text(
                      '• ${m['vehicleNo'] ?? '-'} | From: ${m['fromPlace'] ?? '-'} | Entered: ${m['enteredDate'] ?? '-'}',
                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF1E293B)),
                    );
                  }),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: ewbNo));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Copied EWB #$ewbNo')),
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Copy EWB'),
          ),
          if (full['consignorInMaster'] != true &&
              (full['fromGstin']?.toString().trim().length == 15))
            OutlinedButton.icon(
              onPressed: () {
                Navigator.of(ctx).pop();
                _openAddConsignorDialog(row, preloadedEwb: full);
              },
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
              label: const Text('Add Consignor to Master'),
            ),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              _printEwb01(ewbNo, company: company, cachedRaw: full);
            },
            icon: const Icon(Icons.print_rounded, size: 16),
            label: const Text('Print Form EWB-01 (QR)'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0F172A),
              foregroundColor: Colors.white,
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _openAddConsignorDialog(
    Map<String, dynamic> row, {
    Map<String, dynamic>? preloadedEwb,
  }) async {
    final ewbNo = (row['ewbNo'] ?? '').toString();
    final isSelfGen = row['isSelfGenerated'] == true;
    final cached = preloadedEwb ?? _ewbDetailCache[ewbNo];
    final gstin = ((cached?['fromGstin'] ?? (isSelfGen ? '' : row['genGstin'])) ?? '')
        .toString()
        .trim()
        .toUpperCase();
    if (gstin.length != 15) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Valid 15-character Consignor GSTIN is required. Click Inspect first for self-generated EWBs.')),
      );
      return;
    }
    Map<String, dynamic> fetched = {};

    if (cached != null) {
      fetched = {
        'tradeName': cached['fromTrdName'] ?? '',
        'legalName': cached['fromTrdName'] ?? '',
        'address': [cached['fromAddr1'], cached['fromAddr2']]
            .where((e) => e != null && e.toString().trim().isNotEmpty)
            .join(', '),
        'city': cached['fromPlace'] ?? '',
        'pincode': cached['fromPincode']?.toString() ?? '',
        'stateCode': cached['fromStateCode']?.toString() ?? gstin.substring(0, 2),
      };
    } else {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(
          child: Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text('Fetching official GSTIN details from NIC...'),
                ],
              ),
            ),
          ),
        ),
      );
      try {
        fetched = await ApiService.lookupGstin(gstin);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('GSTIN lookup note: ${e.toString().replaceFirst('Exception: ', '')}. You can still enter details manually.'),
              backgroundColor: Colors.orange.shade800,
            ),
          );
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop(); // dismiss loader
    }

    final nameCtrl = TextEditingController(
      text: (fetched['tradeName']?.toString().trim().isNotEmpty == true
              ? fetched['tradeName']
              : fetched['legalName'])
          ?.toString()
          .trim() ??
          '',
    );
    final addrCtrl = TextEditingController(text: fetched['address']?.toString() ?? '');
    final cityCtrl = TextEditingController(text: fetched['city']?.toString() ?? '');
    final districtCtrl = TextEditingController(text: fetched['district']?.toString() ?? '');
    final stateCtrl = TextEditingController(text: fetched['state']?.toString() ?? '');
    final pinCtrl = TextEditingController(text: fetched['pincode']?.toString() ?? '');
    final phoneCtrl = TextEditingController();
    final stateCode = (fetched['stateCode']?.toString().trim().isNotEmpty == true)
        ? fetched['stateCode'].toString().trim()
        : gstin.substring(0, 2);

    String selectedGroup = 'GODOWN';
    bool isSaving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.person_add_alt_1_rounded, color: Color(0xFF047857)),
              SizedBox(width: 8),
              Text('Add to Consignor Master', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            ],
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    readOnly: true,
                    controller: TextEditingController(text: gstin),
                    decoration: const InputDecoration(
                      labelText: 'GSTIN',
                      border: OutlineInputBorder(),
                      isDense: true,
                      filled: true,
                      fillColor: Color(0xFFF1F5F9),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Company / Trade Name *',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: cityCtrl,
                          decoration: const InputDecoration(
                            labelText: 'City',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: pinCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Pincode',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: addrCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Address',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: phoneCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Phone (Optional)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: selectedGroup,
                          decoration: const InputDecoration(
                            labelText: 'Handling Group',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(value: 'GODOWN', child: Text('GODOWN (Default)')),
                            DropdownMenuItem(value: 'OFFICE', child: Text('OFFICE (Direct / Paper)')),
                            DropdownMenuItem(value: 'FACTORY', child: Text('FACTORY (Direct Load)')),
                          ],
                          onChanged: (v) {
                            if (v != null) setDialogState(() => selectedGroup = v);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSaving ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton.icon(
              onPressed: isSaving
                  ? null
                  : () async {
                      final name = nameCtrl.text.trim();
                      if (name.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Company Name is required')),
                        );
                        return;
                      }
                      setDialogState(() => isSaving = true);
                      try {
                        final branch = ApiService.activeBranch == 'ALL' ? 'MAIN' : ApiService.activeBranch;
                        await ApiService.saveConsignor({
                          'name': name,
                          'legalName': fetched['legalName']?.toString().isNotEmpty == true
                              ? fetched['legalName'].toString()
                              : name,
                          'gstin': gstin,
                          'address': addrCtrl.text.trim(),
                          'city': cityCtrl.text.trim(),
                          'district': districtCtrl.text.trim(),
                          'state': stateCtrl.text.trim(),
                          'stateCode': stateCode,
                          'pincode': pinCtrl.text.trim(),
                          'phone': phoneCtrl.text.trim().isEmpty ? null : phoneCtrl.text.trim(),
                          'group': selectedGroup,
                          'branch': branch,
                          'isActive': true,
                        });
                        if (!mounted) return;
                        // Instantly update matching row(s) on screen (no NIC re-sync needed)
                        setState(() {
                          for (final item in _assignedItems) {
                            final matchByEwb = isSelfGen && (item['ewbNo'] ?? '').toString() == ewbNo;
                            final matchByGstin = !isSelfGen &&
                                (item['genGstin'] ?? '').toString().trim().toUpperCase() == gstin;
                            if (matchByEwb || matchByGstin) {
                              item['consignorName'] = name;
                              item['consignorCity'] = cityCtrl.text.trim().isEmpty ? null : cityCtrl.text.trim();
                              item['consignorPhone'] = phoneCtrl.text.trim().isEmpty ? null : phoneCtrl.text.trim();
                              item['consignorGroup'] = selectedGroup;
                              item['inConsignorMaster'] = true;
                            }
                          }
                        });
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Added "$name" ($selectedGroup) to Consignor Master!'),
                            backgroundColor: const Color(0xFF059669),
                          ),
                        );
                      } catch (e) {
                        setDialogState(() => isSaving = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(e.toString().replaceFirst('Exception: ', '')),
                              backgroundColor: Colors.red.shade700,
                            ),
                          );
                        }
                      }
                    },
              icon: isSaving
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.check_rounded, size: 16),
              label: Text(isSaving ? 'Saving...' : 'Save to Master'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF047857),
                foregroundColor: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Map<String, dynamic>> get _filteredAssigned {
    final q = _searchQuery.trim().toLowerCase();
    return _assignedItems.where((row) {
      if (_erpStatusFilter != 'ALL' && row['erpStatus'] != _erpStatusFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      final hay = [
        row['ewbNo'],
        row['genGstin'],
        row['consignorName'],
        row['docNo'],
        row['delPlace'],
        row['delPinCode'],
        row['company'],
        row['gc']?['gcNumber'],
      ].where((e) => e != null).join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: Column(
        children: [
          // Top Header Bar
          Container(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.radar_rounded, color: Colors.white, size: 22),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Assigned E-Way Bills (NIC Portal) & Reports',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'See consignments assigned to A.P. LORRY AGENCIES & THE BELL LORRY AGENCIES before the truck reaches your godown',
                            style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TabBar(
                  controller: _tabController,
                  isScrollable: true,
                  labelColor: const Color(0xFF0F172A),
                  unselectedLabelColor: const Color(0xFF64748B),
                  indicatorColor: const Color(0xFF2563EB),
                  labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  tabs: [
                    Tab(
                      text: 'Assigned to Me (Live NIC)${_assignedItems.isNotEmpty ? ' (${_assignedItems.length})' : ''}',
                    ),
                    Tab(
                      text: 'Expiring & Pending Part-B (${(_reportSummary['expiringCount'] ?? 0) + (_reportSummary['pendingPartBCount'] ?? 0)})',
                    ),
                    Tab(
                      text: 'CEWB Register (${_reportSummary['cewbCount'] ?? 0})',
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Tab Content
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildAssignedTab(),
                _buildWatchlistTab(),
                _buildCewbTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB 1: ASSIGNED TO ME (LIVE NIC PORTAL)
  // =========================================================================
  Widget _buildAssignedTab() {
    final rows = _filteredAssigned;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Controls Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                // Company Toggle
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'BOTH', label: Text('AP + BELL')),
                    ButtonSegment(value: 'AP', label: Text('AP Only')),
                    ButtonSegment(value: 'BELL', label: Text('BELL Only')),
                  ],
                  selected: {_selectedCompany},
                  onSelectionChanged: (s) => setState(() => _selectedCompany = s.first),
                ),

                // Quick Date Chips + Picker
                OutlinedButton.icon(
                  onPressed: _pickDate,
                  icon: const Icon(Icons.calendar_today_rounded, size: 16),
                  label: Text('Date: ${_formatNicDate(_selectedDate)}'),
                ),
                TextButton(
                  onPressed: () => setState(() => _selectedDate = DateTime.now()),
                  child: const Text('Today'),
                ),
                TextButton(
                  onPressed: () => setState(
                    () => _selectedDate = DateTime.now().subtract(const Duration(days: 1)),
                  ),
                  child: const Text('Yesterday'),
                ),

                // Sync Button
                ElevatedButton.icon(
                  onPressed: _isSyncingNic ? null : _syncAssignedFromNic,
                  icon: _isSyncingNic
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.cloud_download_rounded, size: 18),
                  label: Text(_isSyncingNic ? 'Syncing NIC...' : 'Sync from NIC Portal'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Live Company Status Pills
          if (_companyStatus.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                children: _companyStatus.map((cs) {
                  final st = cs['status']?.toString() ?? '';
                  final isOk = st == 'OK';
                  final isEmpty = st == 'EMPTY';
                  final bg = isOk
                      ? const Color(0xFFECFDF5)
                      : isEmpty
                          ? const Color(0xFFF1F5F9)
                          : const Color(0xFFFEF2F2);
                  final fg = isOk
                      ? const Color(0xFF047857)
                      : isEmpty
                          ? const Color(0xFF475569)
                          : const Color(0xFFB91C1C);
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: fg.withValues(alpha: 0.3)),
                    ),
                    child: Text(
                      '${cs['company']} (${cs['gstin'] ?? '-'}): ${cs['message']}',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg),
                    ),
                  );
                }).toList(),
              ),
            ),

          if (_nicError != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, color: Color(0xFFB91C1C)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _nicError!,
                      style: const TextStyle(color: Color(0xFF991B1B), fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),

          // KPI Strip
          if (_hasSyncedOnce) ...[
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                _kpiCard('Total Assigned', '${_assignedSummary['total'] ?? 0}', const Color(0xFF0F172A), Icons.assignment_turned_in_rounded),
                _kpiCard('Expected (On Way)', '${_assignedSummary['expected'] ?? 0}', const Color(0xFFD97706), Icons.local_shipping_rounded),
                _kpiCard('In Godown (Inward)', '${_assignedSummary['inGodown'] ?? 0}', const Color(0xFF2563EB), Icons.warehouse_rounded),
                _kpiCard('GC Booked', '${_assignedSummary['booked'] ?? 0}', const Color(0xFF059669), Icons.check_circle_rounded),
                _kpiCard('AP / BELL Split', '${_assignedSummary['apCount'] ?? 0} / ${_assignedSummary['bellCount'] ?? 0}', const Color(0xFF6366F1), Icons.business_rounded),
              ],
            ),
            const SizedBox(height: 12),

            // Search + Status Filter
            Row(
              children: [
                Expanded(
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: 'Search EWB No, Consignor Name/GSTIN, Invoice No, Destination...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                    ),
                    onChanged: (v) => setState(() => _searchQuery = v),
                  ),
                ),
                const SizedBox(width: 12),
                Wrap(
                  spacing: 6,
                  children: [
                    _filterPill('ALL', 'All'),
                    _filterPill('EXPECTED', 'Expected'),
                    _filterPill('IN_GODOWN', 'In Godown'),
                    _filterPill('BOOKED', 'GC Booked'),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],

          // Results Area
          Expanded(
            child: !_hasSyncedOnce
                ? _buildInitialPrompt()
                : rows.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.inbox_rounded, size: 52, color: Colors.grey.shade400),
                            const SizedBox(height: 10),
                            Text(
                              'No assigned E-Way Bills found for ${_formatNicDate(_selectedDate)}',
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Try picking Yesterday or another date when consignors billed goods to AP / BELL.',
                              style: TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                            ),
                          ],
                        ),
                      )
                    : Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: ListView.separated(
                          itemCount: rows.length,
                          separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFE2E8F0)),
                          itemBuilder: (context, i) => _buildAssignedRow(rows[i]),
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildInitialPrompt() {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 520),
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.radar_rounded, size: 50, color: Color(0xFF2563EB)),
            const SizedBox(height: 12),
            const Text(
              'Live Incoming Cargo Radar (NIC Portal)',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
            ),
            const SizedBox(height: 8),
            const Text(
              'Click "Sync from NIC Portal" above to fetch all E-Way Bills assigned by consignors to A.P. LORRY AGENCIES and THE BELL LORRY AGENCIES for the selected date.\n\nEach bill is automatically cross-checked against your Warehouse Inward & GC Register.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Color(0xFF64748B), height: 1.45),
            ),
            const SizedBox(height: 18),
            ElevatedButton.icon(
              onPressed: _isSyncingNic ? null : _syncAssignedFromNic,
              icon: const Icon(Icons.cloud_download_rounded),
              label: Text('Sync Today (${_formatNicDate(_selectedDate)}) Now'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAssignedRow(Map<String, dynamic> row) {
    final ewbNo = (row['ewbNo'] ?? '').toString();
    final company = (row['company'] ?? 'AP').toString();
    final erpStatus = (row['erpStatus'] ?? 'EXPECTED').toString();
    final consignorName = row['consignorName']?.toString();
    final isSelfGenerated = row['isSelfGenerated'] == true;
    final genGstin = (row['genGstin'] ?? '-').toString();
    final delPlace = (row['delPlace'] ?? '-').toString();
    final delPin = (row['delPinCode'] ?? '').toString();
    final docNo = (row['docNo'] ?? '-').toString();
    final docDate = (row['docDate'] ?? '').toString();
    final validUpto = (row['validUpto'] ?? '-').toString();
    final expiryState = (row['expiryState'] ?? 'ACTIVE').toString();
    final gc = row['gc'] as Map<String, dynamic>?;
    final inward = row['inward'] as Map<String, dynamic>?;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Company + EWB No
          SizedBox(
            width: 175,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _companyChip(company),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        ewbNo,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: Color(0xFF0F172A)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  'Gen: ${row['ewbDate'] ?? '-'}',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),

          // Consignor (Resolved Name + GSTIN + Quick Add to Master)
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        consignorName ??
                            (isSelfGenerated
                                ? 'Self-Generated by $company'
                                : 'New / Unmatched Consignor'),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: consignorName != null
                              ? const Color(0xFF0F172A)
                              : isSelfGenerated
                                  ? const Color(0xFF4338CA)
                                  : const Color(0xFFD97706),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isSelfGenerated) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE0E7FF),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          'SELF-GEN',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF3730A3),
                          ),
                        ),
                      ),
                    ],
                    if (row['consignorGroup'] != null &&
                        row['consignorGroup'].toString().trim().isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEEF2FF),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          row['consignorGroup'].toString().toUpperCase(),
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF4338CA),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      isSelfGenerated && consignorName == null
                          ? 'Generated by $company ($genGstin) • Click Inspect for Consignor'
                          : 'GSTIN: $genGstin${row['consignorCity'] != null ? ' • ${row['consignorCity']}' : ''}',
                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                    ),
                    if (!isSelfGenerated &&
                        row['inConsignorMaster'] != true &&
                        consignorName == null &&
                        genGstin.length == 15)
                      InkWell(
                        onTap: () => _openAddConsignorDialog(row),
                        borderRadius: BorderRadius.circular(5),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: const Color(0xFF10B981)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.person_add_alt_1_rounded, size: 12, color: Color(0xFF047857)),
                              SizedBox(width: 4),
                              Text(
                                '+ Add to Master',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF047857),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),

          // Destination & Doc
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'To: $delPlace${delPin.isNotEmpty ? ' ($delPin)' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Color(0xFF1E293B)),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  'Inv: $docNo${docDate.isNotEmpty ? ' ($docDate)' : ''}',
                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),

          // Valid Upto
          SizedBox(
            width: 145,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  validUpto,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: expiryState == 'EXPIRED'
                        ? const Color(0xFFB91C1C)
                        : expiryState == 'EXPIRING_24H'
                            ? const Color(0xFFD97706)
                            : const Color(0xFF334155),
                  ),
                ),
                if (row['hoursLeft'] != null)
                  Text(
                    (row['hoursLeft'] as num) <= 0
                        ? 'EXPIRED'
                        : '${row['hoursLeft']}h remaining',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: expiryState == 'EXPIRED'
                          ? const Color(0xFFB91C1C)
                          : expiryState == 'EXPIRING_24H'
                              ? const Color(0xFFD97706)
                              : const Color(0xFF059669),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),

          // ERP Cross-Check Status Badge
          SizedBox(
            width: 180,
            child: _erpStatusBadge(erpStatus, gc: gc, inward: inward),
          ),
          const SizedBox(width: 8),

          // Actions
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Inspect Full Goods & Party Details (NIC)',
                icon: const Icon(Icons.visibility_rounded, size: 19, color: Color(0xFF2563EB)),
                onPressed: () => _inspectEwbDialog(row),
              ),
              IconButton(
                tooltip: 'Print Form GST EWB-01 (with NIC QR)',
                icon: const Icon(Icons.print_rounded, size: 19, color: Color(0xFF0F172A)),
                onPressed: () => _printEwb01(ewbNo, company: company),
              ),
              IconButton(
                tooltip: 'Copy EWB Number',
                icon: const Icon(Icons.copy_rounded, size: 18, color: Color(0xFF64748B)),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: ewbNo));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Copied EWB #$ewbNo'), duration: const Duration(seconds: 1)),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB 2: EXPIRING & PENDING PART-B WATCHLIST (FREE DB REPORT)
  // =========================================================================
  Widget _buildWatchlistTab() {
    final list = _watchlistSubTab == 0 ? _expiringWatchlist : _pendingPartB;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment(
                      value: 0,
                      label: Text('Expiring / Expired (${_expiringWatchlist.length})'),
                    ),
                    ButtonSegment(
                      value: 1,
                      label: Text('Pending Part-B / GDM (${_pendingPartB.length})'),
                    ),
                  ],
                  selected: {_watchlistSubTab},
                  onSelectionChanged: (s) => setState(() => _watchlistSubTab = s.first),
                ),
                DropdownButton<String>(
                  value: _reportsCompany,
                  items: const [
                    DropdownMenuItem(value: 'ALL', child: Text('All Companies')),
                    DropdownMenuItem(value: 'AP', child: Text('AP Only')),
                    DropdownMenuItem(value: 'BELL', child: Text('BELL Only')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _reportsCompany = v);
                      _loadDbReports();
                    }
                  },
                ),
                DropdownButton<int>(
                  value: _reportsDays,
                  items: const [
                    DropdownMenuItem(value: 7, child: Text('Last 7 Days')),
                    DropdownMenuItem(value: 30, child: Text('Last 30 Days')),
                    DropdownMenuItem(value: 90, child: Text('Last 90 Days')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _reportsDays = v);
                      _loadDbReports();
                    }
                  },
                ),
                OutlinedButton.icon(
                  onPressed: _isLoadingReports ? null : _loadDbReports,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Refresh (Free DB)'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _isLoadingReports
                ? const Center(child: CircularProgressIndicator())
                : list.isEmpty
                    ? const Center(
                        child: Text(
                          'All clear! No E-Way Bills in this watchlist.',
                          style: TextStyle(fontSize: 15, color: Color(0xFF64748B)),
                        ),
                      )
                    : Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: ListView.separated(
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final r = list[i];
                            final ewbNo = (r['ewbNo'] ?? '').toString();
                            final rawData = r['ewbRawData'] is Map
                                ? Map<String, dynamic>.from(r['ewbRawData'] as Map)
                                : null;
                            return ListTile(
                              leading: _companyChip((r['company'] ?? 'AP').toString()),
                              title: Text(
                                'GC #${r['gcNumber']}  •  EWB $ewbNo',
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                              ),
                              subtitle: Text(
                                '${r['consignorName'] ?? '-'}  →  ${r['consigneeName'] ?? '-'} (${r['consigneeCity'] ?? '-'})\n'
                                'Valid Upto: ${r['validUpto']?.toString().isNotEmpty == true ? r['validUpto'] : 'Not cached'}  |  '
                                'Godown: ${r['godown'] ?? '-'}  |  '
                                '${r['vehicleNumber'] != null ? 'Vehicle: ${r['vehicleNumber']}' : 'Pending GDM / Part-B'}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              isThreeLine: true,
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (r['expiryState'] == 'EXPIRED')
                                    _statusPill('EXPIRED', const Color(0xFFFEF2F2), const Color(0xFFB91C1C))
                                  else if (r['expiryState'] == 'EXPIRING_24H')
                                    _statusPill('<24h LEFT', const Color(0xFFFFFBEB), const Color(0xFFD97706)),
                                  const SizedBox(width: 6),
                                  IconButton(
                                    tooltip: 'Print Form GST EWB-01 (QR)',
                                    icon: const Icon(Icons.print_rounded, size: 19),
                                    onPressed: () => _printEwb01(
                                      ewbNo,
                                      company: (r['company'] ?? 'AP').toString(),
                                      cachedRaw: rawData,
                                    ),
                                  ),
                                ],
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

  // =========================================================================
  // TAB 3: CEWB REGISTER (FREE DB REPORT)
  // =========================================================================
  Widget _buildCewbTab() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: _isLoadingReports
          ? const Center(child: CircularProgressIndicator())
          : _cewbs.isEmpty
              ? const Center(
                  child: Text(
                    'No Consolidated E-Way Bills (CEWBs) generated in the selected period.',
                    style: TextStyle(fontSize: 15, color: Color(0xFF64748B)),
                  ),
                )
              : Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: ListView.separated(
                    itemCount: _cewbs.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final c = _cewbs[i];
                      final cewbNo = (c['cewbNumber'] ?? '').toString();
                      final parsedDt = c['date'] != null ? DateTime.tryParse(c['date'].toString()) : null;
                      final dtStr = parsedDt != null ? _formatNicDate(parsedDt.toLocal()) : '-';
                      return ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEEF2FF),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.layers_rounded, color: Color(0xFF4338CA)),
                        ),
                        title: Text(
                          'CEWB #$cewbNo  •  GDM #${c['gdmNumber']}',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                        ),
                        subtitle: Text(
                          '$dtStr  |  Vehicle: ${c['vehicleNumber'] ?? '-'}  |  ${c['fromLocation']} → ${c['destination']}  |  '
                          '${c['ewbCount']} EWBs (${c['gcCount']} GCs)  |  Value: Rs. ${(c['totalValue'] as num?)?.toStringAsFixed(0) ?? '0'}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: IconButton(
                          tooltip: 'Copy CEWB Number',
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: cewbNo));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Copied CEWB #$cewbNo')),
                            );
                          },
                        ),
                      );
                    },
                  ),
                ),
    );
  }

  // =========================================================================
  // UI HELPERS
  // =========================================================================
  Widget _companyChip(String company) {
    final isBell = company.toUpperCase() == 'BELL';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: isBell ? const Color(0xFFFEF3C7) : const Color(0xFFDBEAFE),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        isBell ? 'BELL' : 'AP',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: isBell ? const Color(0xFFB45309) : const Color(0xFF1D4ED8),
        ),
      ),
    );
  }

  Widget _erpStatusBadge(
    String status, {
    Map<String, dynamic>? gc,
    Map<String, dynamic>? inward,
  }) {
    if (status == 'BOOKED' && gc != null) {
      final veh = gc['vehicleNumber']?.toString();
      return _statusPill(
        'BOOKED • GC #${gc['gcNumber']}${veh != null ? '\n$veh' : ''}',
        const Color(0xFFECFDF5),
        const Color(0xFF047857),
      );
    }
    if (status == 'IN_GODOWN' && inward != null) {
      return _statusPill(
        'IN GODOWN • GD-${inward['godownNo']}\n${inward['articles']} Art (R#${inward['receiptNo'] ?? inward['id']})',
        const Color(0xFFEFF6FF),
        const Color(0xFF1D4ED8),
      );
    }
    return _statusPill(
      'EXPECTED AT GODOWN\nNot yet received',
      const Color(0xFFFFFBEB),
      const Color(0xFFB45309),
    );
  }

  Widget _statusPill(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: fg.withValues(alpha: 0.25)),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg, height: 1.25),
      ),
    );
  }

  Widget _filterPill(String code, String label) {
    final active = _erpStatusFilter == code;
    return ChoiceChip(
      label: Text(label),
      selected: active,
      onSelected: (_) => setState(() => _erpStatusFilter = code),
      selectedColor: const Color(0xFF0F172A),
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: active ? Colors.white : const Color(0xFF334155),
      ),
    );
  }

  Widget _kpiCard(String label, String value, Color accent, IconData icon) {
    return Container(
      width: 175,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 18, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: accent),
                ),
                Text(
                  label,
                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _kvPill(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(6),
      ),
      child: RichText(
        text: TextSpan(
          style: const TextStyle(fontSize: 12, color: Color(0xFF0F172A)),
          children: [
            TextSpan(text: '$label: ', style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
            TextSpan(text: value, style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  Widget _partyBox(String heading, String name, String gstin, String addr) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(heading, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
          const SizedBox(height: 4),
          Text(name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
          Text(gstin, style: const TextStyle(fontSize: 11.5, color: Color(0xFF334155))),
          if (addr.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(addr, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
          ],
        ],
      ),
    );
  }
}
