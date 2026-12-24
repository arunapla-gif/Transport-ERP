import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import '../models/consignee.dart';
import '../models/gc.dart';
import '../models/gdm.dart';
import '../models/unit_model.dart';
import '../models/vehicle.dart';
import '../models/lorry_supplier.dart';
import '../services/api_service.dart';
import '../services/pdf_service.dart';
import '../services/print_helper.dart';
import '../widgets/barcode_scanner_modal.dart';
import '../widgets/desktop_scroll_widgets.dart';
import '../widgets/city_autocomplete_field.dart';
import '../utils/fiscal_calendar.dart';

class _GdmGcRow {
  final Gc gc;
  final Map<String, dynamic> raw;
  final String ewbStatus; // 'VALID', 'EXPIRING', 'EXPIRED', 'NONE'
  final String? ewbValidUpto;

  _GdmGcRow({
    required this.gc,
    required this.raw,
    required this.ewbStatus,
    this.ewbValidUpto,
  });
}

class GdmEntryScreen extends StatefulWidget {
  final Gdm? initialGdm;

  const GdmEntryScreen({super.key, this.initialGdm});

  @override
  State<GdmEntryScreen> createState() => _GdmEntryScreenState();
}

class _GdmEntryScreenState extends State<GdmEntryScreen> {
  static const Color _indigo50 = Color(0xFFEEF2FF);
  static const Color _indigo100 = Color(0xFFE0E7FF);
  static const Color _indigo600 = Color(0xFF4F46E5);
  static const Color _indigo700 = Color(0xFF4338CA);
  static const Color _emerald50 = Color(0xFFECFDF5);
  static const Color _emerald600 = Color(0xFF059669);
  static const Color _emerald700 = Color(0xFF047857);
  static const Color _slate50 = Color(0xFFF8FAFC);
  static const Color _slate100 = Color(0xFFF1F5F9);
  static const Color _slate200 = Color(0xFFE2E8F0);
  static const Color _slate300 = Color(0xFFCBD5E1);
  static const Color _slate500 = Color(0xFF64748B);
  static const Color _slate700 = Color(0xFF334155);
  static const Color _slate900 = Color(0xFF0F172A);

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final _formKey = GlobalKey<FormState>();
  final ScrollController _pageScrollController = ScrollController();

  bool _isLoadingMasters = true;
  bool _isSubmitting = false;
  bool _isAddingGc = false;

  int? _activeGdmId;
  String _gdmCompanyMode = 'A'; // 'A' = AP, 'B' = BELL
  String _gdmNumber = '';

  // Header Details
  DateTime _date = DateTime.now();
  TimeOfDay _time = TimeOfDay.now();
  late final TextEditingController _fromLocationController;
  final TextEditingController _toNameController = TextEditingController(text: 'AS PER BILLS');
  final TextEditingController _deliveryAtController = TextEditingController();
  final TextEditingController _cewbNumberController = TextEditingController();
  bool _showCewbField = false;

  // Consignee Mode
  String _consigneeMode = 'Multiple Consignee';
  List<Consignee> _consignees = [];
  Consignee? _selectedConsignee;
  int _consigneeAutoEpoch = 0;

  // Lorry Details
  List<Vehicle> _vehicles = [];
  Vehicle? _selectedVehicle;
  int _vehicleAutoEpoch = 0;
  final TextEditingController _driverNameController = TextEditingController();
  final TextEditingController _driverPhoneController = TextEditingController();
  final TextEditingController _startKmController = TextEditingController();

  // Transport Through (Direct vs Lorry Supplier)
  String _transportThrough = 'Direct';
  List<LorrySupplier> _lorrySuppliers = [];
  final TextEditingController _supplierNameController = TextEditingController();
  final TextEditingController _supplierPhoneController = TextEditingController();
  int _supplierAutoEpoch = 0;

  // DL Verification
  final TextEditingController _licenseController = TextEditingController();
  final TextEditingController _dobController = TextEditingController();
  bool _isFetchingDl = false;
  bool _showDlVerify = false;
  Map<String, dynamic>? _dlData;

  // Despatch List
  final TextEditingController _searchGcController = TextEditingController();
  final FocusNode _gcScanFocusNode = FocusNode();
  final List<_GdmGcRow> _linkedGcs = [];
  List<UnitModel> _units = [];

  String _freightMode = 'Use Individual GC Freight';
  final TextEditingController _overallRateController = TextEditingController();

  // Recent GDMs Drawer
  List<dynamic> _recentGdms = [];
  bool _isLoadingHistory = false;
  bool _isRefreshingFreights = false;
  String _historyQuery = '';

  String get _defaultFromLocation =>
      ApiService.activeBranch == 'AP_BNG' ? 'Bengaluru' : 'Sivakasi';

  @override
  void initState() {
    super.initState();
    _fromLocationController = TextEditingController(text: _defaultFromLocation);
    ApiService.freightChangeSignal.addListener(_onExternalFreightChanged);
    _loadInitialData();
  }

  void _onExternalFreightChanged() {
    if (_linkedGcs.isNotEmpty) {
      _refreshLinkedGcsFreight();
    }
  }

  Future<void> _refreshLinkedGcsFreight({bool showToast = false}) async {
    if (_linkedGcs.isEmpty || _isRefreshingFreights) return;
    setState(() => _isRefreshingFreights = true);
    try {
      final snapshot = List<_GdmGcRow>.from(_linkedGcs);
      final results = await Future.wait(
        snapshot.map((row) async {
          try {
            final freshRaw = await ApiService.getGcDetails(row.gc.gcNumber);
            final freshGc = Gc.fromJson(freshRaw);
            return _GdmGcRow(
              gc: freshGc,
              raw: freshRaw,
              ewbStatus: row.ewbStatus,
              ewbValidUpto: row.ewbValidUpto,
            );
          } catch (_) {
            return row;
          }
        }),
      );
      if (!mounted) return;
      setState(() {
        _linkedGcs
          ..clear()
          ..addAll(results);
        _isRefreshingFreights = false;
      });
      if (showToast && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Refreshed latest GC freights.'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _isRefreshingFreights = false);
    }
  }

  @override
  void dispose() {
    ApiService.freightChangeSignal.removeListener(_onExternalFreightChanged);
    _fromLocationController.dispose();
    _toNameController.dispose();
    _deliveryAtController.dispose();
    _cewbNumberController.dispose();
    _driverNameController.dispose();
    _driverPhoneController.dispose();
    _startKmController.dispose();
    _supplierNameController.dispose();
    _supplierPhoneController.dispose();
    _licenseController.dispose();
    _dobController.dispose();
    _searchGcController.dispose();
    _gcScanFocusNode.dispose();
    _overallRateController.dispose();
    _pageScrollController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    try {
      final results = await Future.wait([
        ApiService.getVehicles().catchError((_) => <Vehicle>[]),
        ApiService.getConsignees(limit: 150).catchError((_) => <Consignee>[]),
        ApiService.getUnits().catchError((_) => <UnitModel>[]),
        ApiService.getLorrySuppliers().catchError((_) => <LorrySupplier>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _vehicles = results[0] as List<Vehicle>;
        _consignees = results[1] as List<Consignee>;
        _units = results[2] as List<UnitModel>;
        _lorrySuppliers = results[3] as List<LorrySupplier>;
      });

      if (widget.initialGdm != null) {
        await _loadGdmForEdit(widget.initialGdm!.gdmNumber);
      } else {
        await _fetchNextGdmNumber();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error loading masters: ${_cleanError(e)}'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoadingMasters = false);
      }
    }
  }

  String _cleanError(Object e) => e.toString().replaceAll('Exception:', '').trim();

  Future<void> _fetchNextGdmNumber() async {
    try {
      final res = await ApiService.getNextGdmNumber(
        _gdmCompanyMode,
        financialYear: FiscalCalendar.financialYearForDate(_date),
      );
      final prefix = _gdmCompanyMode == 'A' ? 'AP-' : 'BELL-';
      if (mounted) {
        setState(() {
          _gdmNumber = prefix + (res['nextNumber']?.toString() ?? '1001');
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _gdmNumber = 'ERROR');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to fetch next GDM number: ${_cleanError(e)}'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _fetchRecentGdms() async {
    setState(() => _isLoadingHistory = true);
    try {
      final list = await ApiService.getRecentGdms(limit: 25, query: _historyQuery);
      if (mounted) setState(() => _recentGdms = list);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load recent GDMs: ${_cleanError(e)}'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoadingHistory = false);
    }
  }

  Future<void> _loadGdmForEdit(String gdmNumber) async {
    setState(() => _isLoadingHistory = true);
    try {
      final raw = await ApiService.getGdmDetails(gdmNumber);
      final gcsRaw = (raw['gcs'] as List?) ?? [];
      final loadedRows = gcsRaw.map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        return _buildGcRowFromRaw(m);
      }).toList();

      String inferredMode = 'A';
      final gdmNoStr = raw['gdmNumber']?.toString() ?? gdmNumber;
      if (gdmNoStr.startsWith('BELL-') || (loadedRows.isNotEmpty && loadedRows.first.gc.gcNumber.startsWith('BELL-'))) {
        inferredMode = 'B';
      }

      Vehicle? matchedVehicle;
      final vid = raw['vehicleId'] is int ? raw['vehicleId'] as int : int.tryParse(raw['vehicleId']?.toString() ?? '');
      if (vid != null) {
        try {
          matchedVehicle = _vehicles.firstWhere((v) => v.id == vid);
        } catch (_) {}
      }

      DateTime parsedDate = DateTime.now();
      if (raw['date'] != null) {
        parsedDate = DateTime.tryParse(raw['date'].toString()) ?? DateTime.now();
      }
      TimeOfDay parsedTime = TimeOfDay.now();
      final timeStr = raw['time']?.toString() ?? '';
      if (timeStr.contains(':')) {
        final parts = timeStr.split(':');
        final h = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        if (h != null && m != null) parsedTime = TimeOfDay(hour: h, minute: m);
      }

      if (!mounted) return;
      setState(() {
        _activeGdmId = raw['id'] is int ? raw['id'] as int : int.tryParse(raw['id']?.toString() ?? '');
        _gdmCompanyMode = inferredMode;
        _gdmNumber = gdmNoStr;
        _date = parsedDate;
        _time = parsedTime;
        _fromLocationController.text = raw['fromLocation']?.toString() ?? _defaultFromLocation;
        _toNameController.text = raw['toName']?.toString() ?? 'AS PER BILLS';
        _deliveryAtController.text = raw['deliveryAt']?.toString() ?? '';
        _cewbNumberController.text = raw['cewbNumber']?.toString() ?? '';
        _showCewbField = _cewbNumberController.text.trim().isNotEmpty;
        _selectedVehicle = matchedVehicle;
        _vehicleAutoEpoch++;
        _driverNameController.text = raw['driverName']?.toString() ?? '';
        _driverPhoneController.text = raw['driverPhone']?.toString() ?? '';
        _startKmController.text = raw['startKm']?.toString() ?? '';
        final rawThrough = raw['transportThrough']?.toString() ?? 'Direct';
        _transportThrough = rawThrough == 'Lorry Supplier' ? 'Lorry Supplier' : 'Direct';
        _supplierNameController.text = raw['supplierName']?.toString() ?? '';
        _supplierPhoneController.text = raw['supplierPhone']?.toString() ?? '';
        _supplierAutoEpoch++;
        _freightMode = raw['freightMode']?.toString() ?? 'Use Individual GC Freight';
        _overallRateController.text = (raw['overallRate'] ?? raw['memoAmount'] ?? '').toString();
        _linkedGcs
          ..clear()
          ..addAll(loadedRows);
        final distinctCneeIds = loadedRows
            .map((r) => r.gc.consigneeId)
            .whereType<int>()
            .toSet();
        if (distinctCneeIds.length == 1) {
          _consigneeMode = 'Single Consignee';
          final targetId = distinctCneeIds.first;
          _selectedConsignee = _consignees.cast<Consignee?>().firstWhere(
                (c) => c?.id == targetId,
                orElse: () => null,
              );
        } else {
          _consigneeMode = 'Multiple Consignee';
          _selectedConsignee = null;
        }
        _consigneeAutoEpoch++;
      });

      _scaffoldKey.currentState?.closeEndDrawer();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Loaded $gdmNoStr for editing'), backgroundColor: _indigo600),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load GDM: ${_cleanError(e)}'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoadingHistory = false);
    }
  }

  _GdmGcRow _buildGcRowFromRaw(Map<String, dynamic> raw) {
    final gc = Gc.fromJson(raw);
    final ewbRaw = raw['ewbRawData'] is Map ? raw['ewbRawData'] as Map : null;
    final validUptoStr = (ewbRaw?['validUpto'] ?? ewbRaw?['ewbValidUpto'] ?? raw['ewbValidUpto'])?.toString();
    String ewbStatus = 'NONE';

    if ((gc.ewbNumber ?? '').trim().isNotEmpty) {
      ewbStatus = 'VALID';
      final parsedExpiry = _parseIndianDateTime(validUptoStr);
      if (parsedExpiry != null) {
        final diff = parsedExpiry.difference(DateTime.now());
        if (diff.isNegative) {
          ewbStatus = 'EXPIRED';
        } else if (diff.inHours <= 12) {
          ewbStatus = 'EXPIRING';
        }
      }
    }

    return _GdmGcRow(
      gc: gc,
      raw: raw,
      ewbStatus: ewbStatus,
      ewbValidUpto: validUptoStr,
    );
  }

  DateTime? _parseIndianDateTime(String? s) {
    if (s == null || s.trim().isEmpty) return null;
    final iso = DateTime.tryParse(s.trim());
    if (iso != null) return iso;
    // Handle DD/MM/YYYY or DD-MM-YYYY (with optional HH:MM:SS AM/PM)
    final match = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM)?)?', caseSensitive: false)
        .firstMatch(s.trim());
    if (match == null) return null;
    final day = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final year = int.parse(match.group(3)!);
    int hour = int.tryParse(match.group(4) ?? '23') ?? 23;
    final minute = int.tryParse(match.group(5) ?? '59') ?? 59;
    final ampm = match.group(7)?.toUpperCase();
    if (ampm == 'PM' && hour < 12) hour += 12;
    if (ampm == 'AM' && hour == 12) hour = 0;
    return DateTime(year, month, day, hour, minute);
  }

  // --- DL Verification & Validation ---
  bool _hasHeavyTransportClass(Map<String, dynamic> dl) {
    const heavyKeywords = ['TRANS', 'HTV', 'HMV', 'HGMV', 'MGV', 'MGMV', 'TRV'];
    final classes = dl['vehicle_classes'] ?? dl['cov_details'] ?? dl['classes'];
    final joined = classes is List
        ? classes.map((e) => e.toString().toUpperCase()).join(' ')
        : (classes?.toString().toUpperCase() ?? '');
    return heavyKeywords.any((k) => joined.contains(k));
  }

  bool _isTrExpired(Map<String, dynamic> dl) {
    final tr = dl['validity_tr']?.toString().trim();
    if (tr == null || tr.isEmpty || tr == '-' || tr.toUpperCase() == 'N/A') return true;
    final dt = _parseIndianDateTime(tr);
    if (dt == null) return true;
    return dt.isBefore(DateTime.now());
  }

  Future<void> _verifyDL() async {
    final dlNo = _licenseController.text.trim().toUpperCase();
    final dob = _dobController.text.trim();
    if (dlNo.isEmpty || dob.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('License Number and DOB are required'), backgroundColor: Colors.orange),
      );
      return;
    }
    _licenseController.text = dlNo;

    setState(() => _isFetchingDl = true);
    try {
      final data = await ApiService.verifyDL(dlNo, dob);
      final hasHeavy = _hasHeavyTransportClass(data);
      final trExpired = _isTrExpired(data);
      if (!mounted) return;
      setState(() {
        _dlData = data;
        if (_driverNameController.text.isEmpty &&
            data['owner_name'] != null &&
            !data['owner_name'].toString().contains('*')) {
          _driverNameController.text = data['owner_name'].toString();
        }
      });

      if (trExpired) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('WARNING: Driver Transport Validity (TR) is expired or missing!'), backgroundColor: Colors.red),
        );
      } else if (!hasHeavy) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('WARNING: DL does not list Heavy/Transport vehicle class (TRANS/HTV/HMV).'), backgroundColor: Colors.orange),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('DL Verified: Eligible for Heavy Transport'), backgroundColor: _emerald600),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('DL Verification Failed: ${_cleanError(e)}'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isFetchingDl = false);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null && mounted) {
      final oldFy = FiscalCalendar.financialYearForDate(_date);
      final newFy = FiscalCalendar.financialYearForDate(picked);
      setState(() => _date = picked);
      if (oldFy != newFy && _activeGdmId == null) {
        _fetchNextGdmNumber();
      }
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null && mounted) setState(() => _time = picked);
  }

  Future<void> _pickDob() async {
    final initial = DateTime.tryParse(_dobController.text) ?? DateTime(1990, 1, 1);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1945),
      lastDate: DateTime.now(),
    );
    if (picked != null && mounted) {
      setState(() {
        _dobController.text =
            '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
      });
    }
  }

  Future<void> _addGc([String? overrideValue]) async {
    if (_isAddingGc) return;
    final text = (overrideValue ?? _searchGcController.text).trim().toUpperCase();
    if (text.isEmpty) return;

    final prefix = _gdmCompanyMode == 'A' ? 'AP-' : 'BELL-';
    final otherPrefix = _gdmCompanyMode == 'A' ? 'BELL-' : 'AP-';
    if (text.startsWith(otherPrefix)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Company mismatch: $text belongs to ${otherPrefix.replaceAll('-', '')}, but manifest is in ${prefix.replaceAll('-', '')} mode.'),
          backgroundColor: Colors.red,
        ),
      );
      _searchGcController.clear();
      _gcScanFocusNode.requestFocus();
      return;
    }

    final targetGcNo = (text.startsWith('AP-') || text.startsWith('BELL-') || text.startsWith('RET-'))
        ? text
        : prefix + text;

    _searchGcController.clear();

    if (_linkedGcs.any((item) => item.gc.gcNumber == targetGcNo)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('GC $targetGcNo is already in this manifest'), backgroundColor: Colors.orange),
      );
      _gcScanFocusNode.requestFocus();
      return;
    }

    setState(() => _isAddingGc = true);
    try {
      final raw = await ApiService.fetchGcRaw(targetGcNo);
      final row = _buildGcRowFromRaw(raw);
      final gc = row.gc;

      if (gc.gdmId != null && gc.gdmId != _activeGdmId) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('GC ${gc.gcNumber} is already dispatched on another GDM!'), backgroundColor: Colors.red),
          );
        }
        return;
      }

      if (gc.status == 'Cancelled') {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('GC ${gc.gcNumber} is Cancelled!'), backgroundColor: Colors.red),
          );
        }
        return;
      }

      // Single Consignee Group Enforcement
      if (_consigneeMode == 'Single Consignee' && _selectedConsignee != null) {
        final targetRootId = _selectedConsignee!.parentId ?? _selectedConsignee!.id;
        Consignee? gcConsignee;
        if (gc.consigneeId != null) {
          try {
            gcConsignee = _consignees.firstWhere((c) => c.id == gc.consigneeId);
          } catch (_) {}
        }
        final gcRootId = gcConsignee?.parentId ?? gc.consigneeId;
        if (gcRootId != null && gcRootId != targetRootId) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Single Consignee mode: ${gc.gcNumber} belongs to "${gc.consigneeName}", not "${_selectedConsignee!.name}".'),
                backgroundColor: Colors.red,
              ),
            );
          }
          return;
        }
      }

      if (mounted) {
        setState(() {
          _linkedGcs.add(row);
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_cleanError(e)), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isAddingGc = false);
        _gcScanFocusNode.requestFocus();
      }
    }
  }

  void _removeGc(int index) {
    setState(() => _linkedGcs.removeAt(index));
  }

  // --- Package Category & Freight Calculations ---
  String _classifyUnit(String? unitText) {
    final u = (unitText ?? '').toLowerCase();
    for (final m in _units) {
      if (m.description.toLowerCase() == u) {
        final cat = m.category.toLowerCase();
        if (cat.contains('case') || cat.contains('box')) return 'CASES';
        if (cat.contains('carton')) return 'CARTONS';
        if (cat.contains('bundle')) return 'BUNDLES';
      }
    }
    if (u.contains('carton') || u.contains('c/n')) return 'CARTONS';
    if (u.contains('bundle') || u.contains('bd/s')) return 'BUNDLES';
    if (u.contains('case') || u.contains('box') || u.contains('c/s')) return 'CASES';
    return 'OTHERS';
  }

  Map<String, int> _calculatePackageBreakdown() {
    int cases = 0, cartons = 0, bundles = 0, others = 0;
    for (final row in _linkedGcs) {
      for (final item in row.gc.goods) {
        final qty = item.articleCount ?? 0;
        switch (_classifyUnit(item.units)) {
          case 'CASES':
            cases += qty;
            break;
          case 'CARTONS':
            cartons += qty;
            break;
          case 'BUNDLES':
            bundles += qty;
            break;
          default:
            others += qty;
            break;
        }
      }
    }
    return {
      'cases': cases,
      'cartons': cartons,
      'bundles': bundles,
      'others': others,
      'total': cases + cartons + bundles + others,
    };
  }

  double _calculateTotalFreight() {
    if (_freightMode == 'Set Overall Rate') {
      return double.tryParse(_overallRateController.text) ?? 0.0;
    }
    double sum = 0.0;
    for (final row in _linkedGcs) {
      sum += row.gc.freightTotal;
    }
    return sum;
  }

  Future<void> _printGdmPdf(
    Map<String, dynamic> gdmData, {
    String format = 'gdm',
    bool directPrint = false,
  }) async {
    try {
      final bytes = await PdfService.generateGdmsPdf([gdmData], format: format);
      if (!mounted) return;
      await PrintHelper.printPdf(
        context,
        pdfBytes: bytes,
        fileName: '${gdmData['gdmNumber'] ?? 'GDM'}_$format.pdf',
        format: PdfPageFormat.a4,
        directPrint: directPrint,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Print failed: ${_cleanError(e)}'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _saveGDM(String status) async {
    if (_gdmNumber.trim().isEmpty || _gdmNumber == 'ERROR') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('GDM Number is missing. Please retry fetching next GDM number.'), backgroundColor: Colors.red),
      );
      return;
    }
    if (_linkedGcs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add at least one GC to the manifest!'), backgroundColor: Colors.orange),
      );
      return;
    }
    if (_selectedVehicle == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a Vehicle!'), backgroundColor: Colors.orange),
      );
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      final memoAmount = _calculateTotalFreight();
      final payload = {
        'gdmNumber': _gdmNumber,
        'financialYear': FiscalCalendar.financialYearForDate(_date),
        'branch': ApiService.activeBranch,
        'date': _date.toIso8601String(),
        'time': '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}',
        'vehicleId': _selectedVehicle!.id,
        'driverName': _driverNameController.text.trim(),
        'driverPhone': _driverPhoneController.text.trim(),
        'startKm': int.tryParse(_startKmController.text.trim()),
        'transportThrough': _transportThrough,
        'supplierName': _transportThrough == 'Lorry Supplier' ? _supplierNameController.text.trim() : null,
        'supplierPhone': _transportThrough == 'Lorry Supplier' ? _supplierPhoneController.text.trim() : null,
        'fromLocation': _fromLocationController.text.trim(),
        'toName': _toNameController.text.trim(),
        'deliveryAt': _deliveryAtController.text.trim(),
        'memoAmount': memoAmount,
        'freightMode': _freightMode,
        'overallRate': double.tryParse(_overallRateController.text.trim()) ?? 0,
        'cewbNumber': _cewbNumberController.text.trim().isEmpty ? null : _cewbNumberController.text.trim(),
        'status': status,
        'dlData': _dlData,
        'gcIds': _linkedGcs.map((r) => r.gc.id).whereType<int>().toList(),
      };

      final saved = await ApiService.saveGdm(payload, id: _activeGdmId);

      // Build printable map including linked GCs & vehicle details
      final printable = Map<String, dynamic>.from(saved);
      printable['gdmNumber'] ??= _gdmNumber;
      printable['vehicle'] ??= _selectedVehicle!.toJson();
      printable['gcs'] ??= _linkedGcs.map((r) => r.raw).toList();

      if (!mounted) return;
      _showPostSaveDialog(printable, status: status);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Save Failed: ${_cleanError(e)}'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  void _showPostSaveDialog(Map<String, dynamic> gdmData, {required String status}) {
    final gdmNo = gdmData['gdmNumber']?.toString() ?? _gdmNumber;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            const Icon(Icons.check_circle_rounded, color: _emerald600, size: 26),
            const SizedBox(width: 10),
            Expanded(child: Text(_activeGdmId != null ? 'GDM Updated' : 'GDM $status')),
          ],
        ),
        content: Text(
          'GDM Number: $gdmNo\nVehicle: ${_selectedVehicle?.vehicleNumber ?? '-'}\nConsignments: ${_linkedGcs.length} GCs',
        ),
        actions: [
          OutlinedButton.icon(
            icon: const Icon(Icons.print_rounded, size: 16),
            label: const Text('Preview & Print GDM'),
            onPressed: () => _printGdmPdf(gdmData, format: 'gdm'),
          ),
          if ((gdmData['cewbNumber']?.toString() ?? '').isNotEmpty)
            OutlinedButton.icon(
              icon: const Icon(Icons.assignment_rounded, size: 16),
              label: const Text('Preview & Print CEWB'),
              onPressed: () => _printGdmPdf(gdmData, format: 'cewb'),
            ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _indigo600, foregroundColor: Colors.white),
            onPressed: () {
              Navigator.pop(ctx);
              _resetForm();
            },
            child: const Text('New GDM'),
          ),
        ],
      ),
    );
  }

  void _resetForm() {
    setState(() {
      _activeGdmId = null;
      _linkedGcs.clear();
      _selectedVehicle = null;
      _vehicleAutoEpoch++;
      _selectedConsignee = null;
      _consigneeAutoEpoch++;
      _consigneeMode = 'Multiple Consignee';
      _date = DateTime.now();
      _time = TimeOfDay.now();
      _fromLocationController.text = _defaultFromLocation;
      _toNameController.text = 'AS PER BILLS';
      _deliveryAtController.clear();
      _cewbNumberController.clear();
      _showCewbField = false;
      _showDlVerify = false;
      _driverNameController.clear();
      _driverPhoneController.clear();
      _startKmController.clear();
      _transportThrough = 'Direct';
      _supplierNameController.clear();
      _supplierPhoneController.clear();
      _supplierAutoEpoch++;
      _licenseController.clear();
      _dobController.clear();
      _dlData = null;
      _freightMode = 'Use Individual GC Freight';
      _overallRateController.clear();
    });
    _fetchNextGdmNumber();
  }

  void _switchCompanyMode(String mode) {
    if (_activeGdmId != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Company mode is locked while editing an existing GDM.'), backgroundColor: Colors.orange),
      );
      return;
    }
    if (_linkedGcs.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Remove all GCs before switching company mode!'), backgroundColor: Colors.orange),
      );
      return;
    }
    if (_gdmCompanyMode == mode) return;
    setState(() => _gdmCompanyMode = mode);
    _fetchNextGdmNumber();
  }

  Widget _buildCompanyToggleItem(String label, String mode, Color activeColor) {
    final isSelected = _gdmCompanyMode == mode;
    final locked = _activeGdmId != null || _linkedGcs.isNotEmpty;
    final lockTip = _activeGdmId != null
        ? 'Company is locked while editing an existing GDM'
        : 'Company is locked while GCs are linked — remove GCs to switch';
    return Tooltip(
      message: locked ? lockTip : 'Switch to $label',
      child: InkWell(
        onTap: () => _switchCompanyMode(mode),
        borderRadius: BorderRadius.circular(7),
        child: Opacity(
          opacity: locked && !isSelected ? 0.40 : 1.0,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: isSelected ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
              boxShadow: isSelected
                  ? [BoxShadow(color: _slate900.withValues(alpha: 0.08), blurRadius: 4, offset: const Offset(0, 1))]
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: isSelected ? activeColor : _slate500,
                  ),
                ),
                if (locked && isSelected) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.lock_rounded, size: 12, color: activeColor),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCard({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _slate200),
        boxShadow: [
          BoxShadow(color: _indigo600.withValues(alpha: 0.03), blurRadius: 14, offset: const Offset(0, 3)),
        ],
      ),
      child: child,
    );
  }

  Widget _buildSectionHeader(String title, IconData icon, Color color, {Widget? trailing}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.only(bottom: 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _slate100)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: color),
              const SizedBox(width: 8),
              Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _slate900)),
            ],
          ),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _buildHistoryDrawer() {
    return Drawer(
      backgroundColor: Colors.white,
      width: 360,
      child: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _slate200))),
              child: Row(
                children: [
                  const Icon(Icons.history_rounded, color: _indigo600, size: 20),
                  const SizedBox(width: 8),
                  const Text('Recent GDMs', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: _slate900)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20, color: _slate500),
                    onPressed: () => _scaffoldKey.currentState?.closeEndDrawer(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: 'Search GDM No / Vehicle...',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      ),
                      onChanged: (v) => _historyQuery = v,
                      onSubmitted: (_) => _fetchRecentGdms(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _fetchRecentGdms,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _indigo50,
                      foregroundColor: _indigo700,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    child: const Text('Find', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: _slate200),
            Expanded(
              child: _isLoadingHistory
                  ? const Center(child: CircularProgressIndicator())
                  : _recentGdms.isEmpty
                      ? const Center(child: Text('No recent GDMs found.', style: TextStyle(color: _slate500, fontSize: 13)))
                      : ListView.builder(
                          itemCount: _recentGdms.length,
                          itemBuilder: (context, index) {
                            final g = Map<String, dynamic>.from(_recentGdms[index] as Map);
                            final gdmNo = g['gdmNumber']?.toString() ?? '';
                            final vehNo = g['vehicle']?['vehicleNumber']?.toString() ?? 'No Vehicle';
                            final gcsCount = (g['gcs'] as List?)?.length ?? 0;
                            final dateStr = g['date']?.toString().split('T').first ?? '';
                            return Container(
                              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: _slate50,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: _slate200),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(gdmNo, style: const TextStyle(fontWeight: FontWeight.w800, color: _indigo700, fontSize: 13)),
                                      Text(dateStr, style: const TextStyle(fontSize: 11, color: _slate500)),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text('$vehNo  •  $gcsCount GCs  •  ${g['toName'] ?? ''}',
                                      style: const TextStyle(fontSize: 11.5, color: _slate700),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                  const SizedBox(height: 6),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      TextButton.icon(
                                        icon: const Icon(Icons.visibility_outlined, size: 14, color: _emerald700),
                                        label: const Text('View', style: TextStyle(fontSize: 11.5, color: _emerald700, fontWeight: FontWeight.w700)),
                                        style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                          minimumSize: Size.zero,
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        onPressed: () => _viewGdmDetailsDialog(gdmNo),
                                      ),
                                      const SizedBox(width: 4),
                                      TextButton.icon(
                                        icon: const Icon(Icons.print_outlined, size: 14, color: _slate700),
                                        label: const Text('Print', style: TextStyle(fontSize: 11.5, color: _slate700)),
                                        style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                          minimumSize: Size.zero,
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        onPressed: () async {
                                          try {
                                            final full = await ApiService.getGdmDetails(gdmNo);
                                            await _printGdmPdf(full, format: 'gdm');
                                          } catch (e) {
                                            if (mounted) {
                                              ScaffoldMessenger.of(this.context).showSnackBar(
                                                SnackBar(content: Text('Print failed: ${_cleanError(e)}'), backgroundColor: Colors.red),
                                              );
                                            }
                                          }
                                        },
                                      ),
                                      const SizedBox(width: 4),
                                      TextButton.icon(
                                        icon: const Icon(Icons.edit_outlined, size: 14, color: _indigo600),
                                        label: const Text('Edit', style: TextStyle(fontSize: 11.5, color: _indigo600, fontWeight: FontWeight.w700)),
                                        style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                          minimumSize: Size.zero,
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        onPressed: () => _loadGdmForEdit(gdmNo),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }

  /// Read-only GDM summary popup from Recent GDMs (does not disturb the active form)
  Future<void> _viewGdmDetailsDialog(String gdmNo) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );
    Map<String, dynamic> full;
    try {
      full = await ApiService.getGdmDetails(gdmNo);
    } catch (e) {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load GDM: ${_cleanError(e)}'), backgroundColor: Colors.red),
        );
      }
      return;
    }
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();

    final dateStr = (full['date'] ?? '').toString().split('T').first;
    final timeStr = (full['time'] ?? '').toString();
    final vehNo = (full['vehicle']?['vehicleNumber'] ?? full['vehicleNumber'] ?? '—').toString();
    final driverName = (full['driverName'] ?? '—').toString();
    final driverPhone = (full['driverPhone'] ?? '').toString();
    final fromLoc = (full['fromLocation'] ?? '—').toString();
    final toName = (full['toName'] ?? full['destination'] ?? '—').toString();
    final deliveryAt = (full['deliveryAt'] ?? '').toString();
    final cewbNo = (full['cewbNumber'] ?? '').toString().trim();
    final memoAmt = double.tryParse((full['memoAmount'] ?? '0').toString()) ?? 0;
    final advAmt = double.tryParse((full['advanceAmount'] ?? '0').toString()) ?? 0;
    final balAmt = double.tryParse((full['balanceAmount'] ?? '0').toString()) ?? 0;
    final List gcs = (full['gcs'] as List?) ?? [];

    int totalPkgs = 0;
    double totalFreight = 0;
    int pendingFreightCount = 0;
    for (final rawGc in gcs) {
      final m = rawGc as Map;
      final goods = (m['goods'] as List?) ?? [];
      for (final g in goods) {
        totalPkgs += int.tryParse(((g as Map)['articleCount'] ?? g['articles'] ?? '0').toString()) ?? 0;
      }
      final f = double.tryParse((m['freightTotal'] ?? '0').toString()) ?? 0;
      if (f > 0) {
        totalFreight += f;
      } else {
        pendingFreightCount++;
      }
    }

    Widget infoChip(String label, String val) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: _slate50,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _slate200),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: _slate500)),
            const SizedBox(height: 2),
            Text(val.isEmpty ? '—' : val, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: _slate900)),
          ],
        ),
      );
    }

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820, maxHeight: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                decoration: const BoxDecoration(
                  color: Color(0xFF0F172A),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.local_shipping_rounded, color: Color(0xFF93C5FD), size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'GDM $gdmNo',
                            style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w900),
                          ),
                          Text(
                            '$dateStr${timeStr.isNotEmpty ? ' • $timeStr' : ''}  •  ${gcs.length} GCs  •  $totalPkgs Pkgs',
                            style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    if (cewbNo.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          color: _emerald600.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: _emerald600),
                        ),
                        child: Text(
                          'CEWB: $cewbNo',
                          style: const TextStyle(color: Color(0xFFA7F3D0), fontSize: 11, fontWeight: FontWeight.w800),
                        ),
                      ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),

              // Metadata Grid + Linked GCs Table
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          infoChip('VEHICLE', vehNo),
                          infoChip('DRIVER', driverPhone.isNotEmpty ? '$driverName ($driverPhone)' : driverName),
                          infoChip(
                            'TRANSPORT THROUGH',
                            (full['transportThrough']?.toString() == 'Lorry Supplier')
                                ? [
                                    (full['supplierName']?.toString().trim().isNotEmpty == true)
                                        ? full['supplierName'].toString().trim()
                                        : 'Lorry Supplier',
                                    if (full['supplierPhone']?.toString().trim().isNotEmpty == true)
                                      '(${full['supplierPhone'].toString().trim()})',
                                  ].join(' ')
                                : 'Direct',
                          ),
                          infoChip('ROUTE', '$fromLoc → $toName'),
                          if (deliveryAt.isNotEmpty) infoChip('DELIVERY AT', deliveryAt),
                          if (memoAmt > 0 || advAmt > 0)
                            infoChip(
                              'LORRY HIRE MEMO',
                              'Memo ₹${memoAmt.toStringAsFixed(0)} | Adv ₹${advAmt.toStringAsFixed(0)} | Bal ₹${balAmt.toStringAsFixed(0)}',
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          const Text(
                            'LINKED CONSIGNMENTS',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _slate700, letterSpacing: 0.4),
                          ),
                          const Spacer(),
                          if (pendingFreightCount > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFFBEB),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xFFFDE68A)),
                              ),
                              child: Text(
                                '$pendingFreightCount pending freight',
                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFFB45309)),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: _slate200),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: const BoxDecoration(
                                color: _slate50,
                                borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
                              ),
                              child: const Row(
                                children: [
                                  SizedBox(width: 28, child: Text('#', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate500))),
                                  SizedBox(width: 90, child: Text('GC NO', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                                  Expanded(flex: 3, child: Text('CONSIGNOR → CONSIGNEE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                                  SizedBox(width: 96, child: Text('TO CITY', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                                  SizedBox(width: 48, child: Text('PKGS', textAlign: TextAlign.right, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                                  SizedBox(width: 92, child: Text('FREIGHT', textAlign: TextAlign.right, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                                ],
                              ),
                            ),
                            const Divider(height: 1, color: _slate200),
                            ...gcs.asMap().entries.map((entry) {
                              final idx = entry.key;
                              final m = entry.value as Map;
                              final gcNo = (m['gcNumber'] ?? '').toString();
                              final cnor = (m['senderDisplayName']?.toString().trim().isNotEmpty == true
                                      ? m['senderDisplayName']
                                      : (m['consignor']?['name'] ?? m['consignorName'] ?? '—'))
                                  .toString();
                              final cnee = (m['receiverDisplayName']?.toString().trim().isNotEmpty == true
                                      ? m['receiverDisplayName']
                                      : (m['consignee']?['name'] ?? m['consigneeName'] ?? '—'))
                                  .toString();
                              final city = (m['receiverCity']?.toString().trim().isNotEmpty == true
                                      ? m['receiverCity']
                                      : (m['consignee']?['city'] ?? m['destination'] ?? '—'))
                                  .toString();
                              final goods = (m['goods'] as List?) ?? [];
                              int pkgs = 0;
                              for (final g in goods) {
                                pkgs += int.tryParse(((g as Map)['articleCount'] ?? g['articles'] ?? '0').toString()) ?? 0;
                              }
                              final f = double.tryParse((m['freightTotal'] ?? '0').toString()) ?? 0;
                              return Container(
                                color: idx.isOdd ? const Color(0xFFFAFBFC) : Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                child: Row(
                                  children: [
                                    SizedBox(width: 28, child: Text('${idx + 1}', style: const TextStyle(fontSize: 11.5, color: _slate500))),
                                    SizedBox(
                                      width: 90,
                                      child: Text(gcNo, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _indigo700, fontFamily: 'monospace')),
                                    ),
                                    Expanded(
                                      flex: 3,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(cnor, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _slate900)),
                                          Text('→ $cnee', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: _slate700)),
                                        ],
                                      ),
                                    ),
                                    SizedBox(width: 96, child: Text(city, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: _slate700))),
                                    SizedBox(width: 48, child: Text('$pkgs', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _slate900))),
                                    SizedBox(
                                      width: 92,
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: f > 0
                                            ? Text('₹${f.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _emerald700))
                                            : Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFFFFBEB),
                                                  borderRadius: BorderRadius.circular(5),
                                                  border: Border.all(color: const Color(0xFFFDE68A)),
                                                ),
                                                child: const Text('Not Entered', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFFB45309))),
                                              ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                            const Divider(height: 1, color: _slate200),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: const BoxDecoration(
                                color: _slate50,
                                borderRadius: BorderRadius.vertical(bottom: Radius.circular(8)),
                              ),
                              child: Row(
                                children: [
                                  const Expanded(
                                    child: Text('TOTAL', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: _slate900)),
                                  ),
                                  SizedBox(
                                    width: 48,
                                    child: Text('$totalPkgs', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: _slate900)),
                                  ),
                                  SizedBox(
                                    width: 92,
                                    child: Text(
                                      totalFreight > 0 ? '₹${totalFreight.toStringAsFixed(0)}' : '—',
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: _emerald700),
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
              ),

              // Footer Actions
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: const BoxDecoration(
                  color: _slate50,
                  border: Border(top: BorderSide(color: _slate200)),
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(14)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.print_outlined, size: 16),
                      label: const Text('Print GDM', style: TextStyle(fontWeight: FontWeight.w700)),
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        await _printGdmPdf(full, format: 'gdm');
                      },
                    ),
                    if (cewbNo.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.verified_outlined, size: 16),
                        label: const Text('Print CEWB', style: TextStyle(fontWeight: FontWeight.w700)),
                        onPressed: () async {
                          Navigator.of(ctx).pop();
                          await _printGdmPdf(full, format: 'cewb');
                        },
                      ),
                    ],
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Load to Edit', style: TextStyle(fontWeight: FontWeight.w700)),
                      style: ElevatedButton.styleFrom(backgroundColor: _indigo600, foregroundColor: Colors.white),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _loadGdmForEdit(gdmNo);
                      },
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEwbBadge(String status) {
    switch (status) {
      case 'VALID':
        return _miniPill('EWB OK', _emerald50, _emerald700);
      case 'EXPIRING':
        return _miniPill('EXPIRING', const Color(0xFFFFFBEB), const Color(0xFFB45309));
      case 'EXPIRED':
        return _miniPill('EXPIRED', const Color(0xFFFFF1F2), const Color(0xFFBE123C));
      default:
        return _miniPill('NO EWB', _slate100, _slate500);
    }
  }

  Widget _miniPill(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(5)),
      child: Text(text, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: fg)),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoadingMasters) {
      return const Scaffold(body: Center(child: CircularProgressIndicator(color: _indigo600)));
    }

    final pkg = _calculatePackageBreakdown();
    final totalFreight = _calculateTotalFreight();
    final expiredCount = _linkedGcs.where((r) => r.ewbStatus == 'EXPIRED').length;
    final expiringCount = _linkedGcs.where((r) => r.ewbStatus == 'EXPIRING').length;
    final dateStr = '${_date.day.toString().padLeft(2, '0')}/${_date.month.toString().padLeft(2, '0')}/${_date.year}';
    final timeStr = '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}';

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          if (!_isSubmitting) _saveGDM('Dispatched');
        },
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () {
          if (!_isSubmitting) _saveGDM('Dispatched');
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
      key: _scaffoldKey,
      backgroundColor: _slate50,
      endDrawer: _buildHistoryDrawer(),
      body: Column(
        children: [
          // 1. Slim Sticky Top Header Ribbon
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              border: const Border(bottom: BorderSide(color: _slate200)),
              boxShadow: [
                BoxShadow(color: _slate900.withValues(alpha: 0.03), blurRadius: 8, offset: const Offset(0, 2)),
              ],
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: MediaQuery.of(context).size.width > 40 ? MediaQuery.of(context).size.width - 40 : 0,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Text(
                          _activeGdmId != null ? 'Edit GDM' : 'New GDM',
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: -0.4, color: _indigo600),
                        ),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: _slate100,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: _slate200),
                          ),
                          child: Row(
                            children: [
                              _buildCompanyToggleItem('AP', 'A', _indigo700),
                              const SizedBox(width: 3),
                              _buildCompanyToggleItem('BELL', 'B', _emerald700),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: _gdmCompanyMode == 'A' ? _indigo50 : _emerald50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: _gdmCompanyMode == 'A' ? _indigo100 : const Color(0xFFA7F3D0)),
                          ),
                          child: Text(
                            _gdmNumber.isEmpty ? '...' : _gdmNumber,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                              color: _gdmCompanyMode == 'A' ? _indigo700 : _emerald700,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                        if (_gdmNumber == 'ERROR') ...[
                          const SizedBox(width: 6),
                          TextButton.icon(
                            onPressed: _fetchNextGdmNumber,
                            icon: const Icon(Icons.refresh_rounded, size: 14),
                            label: const Text('Retry', style: TextStyle(fontSize: 11.5)),
                          ),
                        ],
                      ],
                    ),
                    Row(
                      children: [
                        if (_activeGdmId != null) ...[
                          OutlinedButton.icon(
                            onPressed: _resetForm,
                            icon: const Icon(Icons.add_rounded, size: 15),
                            label: const Text('New Blank GDM', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _slate700,
                              side: const BorderSide(color: _slate300),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        OutlinedButton.icon(
                          icon: const Icon(Icons.history_rounded, size: 16, color: _indigo600),
                          label: const Text('Recent GDMs', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _slate900)),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: Colors.white,
                            side: const BorderSide(color: _slate300),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () {
                            _fetchRecentGdms();
                            _scaffoldKey.currentState?.openEndDrawer();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 2. Scrollable Body (Smooth Mouse-Wheel + Always-Visible Scrollbar)
          Expanded(
            child: SmoothMouseScroll(
              controller: _pageScrollController,
              child: SingleChildScrollView(
                controller: _pageScrollController,
                padding: EdgeInsets.all(MediaQuery.of(context).size.width < 750 ? 10 : 16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1180),
                  child: Theme(
                    data: Theme.of(context).copyWith(
                      inputDecorationTheme: InputDecorationTheme(
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _slate300)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _slate200)),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _indigo600, width: 1.6)),
                        labelStyle: const TextStyle(fontSize: 12.5, color: _slate500),
                      ),
                    ),
                    child: Form(
                      key: _formKey,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final isWide = constraints.maxWidth >= 820;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Top Row: Lorry Details (left) + Delivery Memo (right) — Equal Height
                              if (isWide)
                                IntrinsicHeight(
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(flex: 5, child: _buildLorryCard()),
                                      const SizedBox(width: 14),
                                      Expanded(flex: 6, child: _buildMemoCard(dateStr, timeStr)),
                                    ],
                                  ),
                                )
                              else ...[
                                _buildLorryCard(),
                                const SizedBox(height: 14),
                                _buildMemoCard(dateStr, timeStr),
                              ],
                              const SizedBox(height: 14),

                              // Full-Width Despatch List Card
                              _buildDespatchListCard(pkg, totalFreight, expiredCount, expiringCount),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
            ),
          ),

          // 3. Sticky Action Footer (always visible without scrolling)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: _slate200, width: 1)),
              boxShadow: [
                BoxShadow(color: Color(0x0A0F172A), blurRadius: 10, offset: Offset(0, -3)),
              ],
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _buildTotalBadge('GCs', '${_linkedGcs.length}', _slate700),
                        _buildTotalBadge('TOTAL PKGS', '${pkg['total']}', _indigo600),
                        _buildTotalBadge('C/S', '${pkg['cases']}', _emerald600),
                        _buildTotalBadge('C/N', '${pkg['cartons']}', const Color(0xFF0284C7)),
                        _buildTotalBadge('BD/S', '${pkg['bundles']}', const Color(0xFFD97706)),
                        if ((pkg['others'] ?? 0) > 0) _buildTotalBadge('OTH', '${pkg['others']}', _slate700),
                        _buildTotalBadge('FREIGHT', '₹${totalFreight.toStringAsFixed(0)}', const Color(0xFF047857)),
                      ],
                    ),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: _isSubmitting ? null : () => _saveGDM('Draft'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _slate700,
                            side: const BorderSide(color: _slate300),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          child: const Text('Save Draft', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                        ),
                        ElevatedButton.icon(
                          onPressed: _isSubmitting ? null : () => _saveGDM('Dispatched'),
                          icon: _isSubmitting
                              ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.check_circle_outline_rounded, size: 17),
                          label: Text(
                            _activeGdmId != null ? 'Update GDM' : 'Submit Final GDM',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _indigo600,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
      ),
    );
  }

  Future<void> _openQuickAddVehicleDialog() async {
    final vNumCtrl = TextEditingController();
    final ownerCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final ownerCityCtrl = TextEditingController();
    String vehicleType = '6 Wheel (Lorry/Truck)';
    bool isSaving = false;
    String? errorMsg;

    final created = await showDialog<Vehicle>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDlgState) {
            Future<void> submit() async {
              final numStr = vNumCtrl.text.trim().toUpperCase();
              if (numStr.isEmpty) {
                setDlgState(() => errorMsg = 'Vehicle Number is required.');
                return;
              }
              setDlgState(() {
                isSaving = true;
                errorMsg = null;
              });
              try {
                final saved = await ApiService.saveVehicle({
                  'vehicleNumber': numStr,
                  'type': vehicleType,
                  'ladenType': 'Open Body',
                  'ownerName': ownerCtrl.text.trim(),
                  'ownerCity': ownerCityCtrl.text.trim(),
                  'ownerPhone': phoneCtrl.text.trim(),
                });
                if (ctx.mounted) Navigator.pop(ctx, saved);
              } catch (e) {
                setDlgState(() {
                  isSaving = false;
                  errorMsg = e.toString().replaceFirst('Exception: ', '');
                });
              }
            }

            return AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: _indigo50, borderRadius: BorderRadius.circular(10)),
                    child: const Icon(Icons.local_shipping_outlined, color: _indigo600, size: 20),
                  ),
                  const SizedBox(width: 10),
                  const Text('Quick Add Vehicle', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _slate900)),
                ],
              ),
              content: SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (errorMsg != null)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFECACA)),
                        ),
                        child: Text(errorMsg!, style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C), fontWeight: FontWeight.w600)),
                      ),
                    TextField(
                      controller: vNumCtrl,
                      autofocus: true,
                      textCapitalization: TextCapitalization.characters,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Vehicle Number *',
                        hintText: 'e.g. TN 28 AB 1234',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: vehicleType,
                      decoration: const InputDecoration(
                        labelText: 'Vehicle Type',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(value: '4 Wheel (Mini/LCV)', child: Text('4 Wheel (Mini/LCV)')),
                        DropdownMenuItem(value: '6 Wheel (Lorry/Truck)', child: Text('6 Wheel (Lorry/Truck)')),
                        DropdownMenuItem(value: '10 Wheel (Taurus)', child: Text('10 Wheel (Taurus)')),
                        DropdownMenuItem(value: '12 Wheel (Multi-Axle)', child: Text('12 Wheel (Multi-Axle)')),
                        DropdownMenuItem(value: '14+ Wheel (Trailer/Container)', child: Text('14+ Wheel (Trailer/Container)')),
                      ],
                      onChanged: (v) {
                        if (v != null) setDlgState(() => vehicleType = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: ownerCtrl,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'Owner / Driver Name',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: phoneCtrl,
                            keyboardType: TextInputType.phone,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'Phone',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: ownerCityCtrl,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => isSaving ? null : submit(),
                      decoration: const InputDecoration(
                        labelText: 'Owner City / Place',
                        hintText: 'e.g. Sivakasi, Madurai',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton.icon(
                  onPressed: isSaving ? null : submit,
                  icon: isSaving
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.check_rounded, size: 17),
                  label: Text(isSaving ? 'Saving...' : 'Save & Select'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _indigo600,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    vNumCtrl.dispose();
    ownerCtrl.dispose();
    ownerCityCtrl.dispose();
    phoneCtrl.dispose();

    if (created != null && mounted) {
      setState(() {
        _vehicles = [created, ..._vehicles.where((v) => v.id != created.id)];
        _selectedVehicle = created;
        _vehicleAutoEpoch++;
        if ((created.ownerName?.isNotEmpty ?? false) && _driverNameController.text.trim().isEmpty) {
          _driverNameController.text = created.ownerName!;
        }
        if ((created.ownerPhone?.isNotEmpty ?? false) && _driverPhoneController.text.trim().isEmpty) {
          _driverPhoneController.text = created.ownerPhone!;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Vehicle "${created.vehicleNumber}" added & selected.'),
          backgroundColor: _emerald600,
        ),
      );
      _gcScanFocusNode.requestFocus();
    }
  }

  Future<void> _openQuickAddDriverDialog() async {
    final nameCtrl = TextEditingController(text: _driverNameController.text.trim());
    final phoneCtrl = TextEditingController(text: _driverPhoneController.text.trim());
    final licCtrl = TextEditingController(text: _licenseController.text.trim());
    bool isSaving = false;
    String? errorMsg;

    final savedMap = await showDialog<Map<String, String>>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDlgState) {
            Future<void> submit() async {
              final name = nameCtrl.text.trim();
              final lic = licCtrl.text.trim().toUpperCase();
              final phone = phoneCtrl.text.trim();
              if (name.isEmpty) {
                setDlgState(() => errorMsg = 'Driver Name is required.');
                return;
              }
              setDlgState(() {
                isSaving = true;
                errorMsg = null;
              });
              try {
                await ApiService.saveDriver({
                  'name': name,
                  'licenseNumber': lic.isEmpty ? 'TEMP-${DateTime.now().millisecondsSinceEpoch % 100000}' : lic,
                  'phone': phone,
                  'status': 'Active',
                });
                if (ctx.mounted) {
                  Navigator.pop(ctx, {'name': name, 'phone': phone, 'license': lic});
                }
              } catch (e) {
                setDlgState(() {
                  isSaving = false;
                  errorMsg = e.toString().replaceFirst('Exception: ', '');
                });
              }
            }

            return AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: _emerald50, borderRadius: BorderRadius.circular(10)),
                    child: const Icon(Icons.person_add_alt_1_rounded, color: _emerald600, size: 20),
                  ),
                  const SizedBox(width: 10),
                  const Text('Quick Add Driver', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _slate900)),
                ],
              ),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (errorMsg != null)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFECACA)),
                        ),
                        child: Text(errorMsg!, style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C), fontWeight: FontWeight.w600)),
                      ),
                    TextField(
                      controller: nameCtrl,
                      autofocus: true,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Driver Name *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: phoneCtrl,
                      keyboardType: TextInputType.phone,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Mobile Number',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: licCtrl,
                      textCapitalization: TextCapitalization.characters,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => isSaving ? null : submit(),
                      decoration: const InputDecoration(
                        labelText: 'Driving License No (Optional)',
                        hintText: 'e.g. TN28 20150001234',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton.icon(
                  onPressed: isSaving ? null : submit,
                  icon: isSaving
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.check_rounded, size: 17),
                  label: Text(isSaving ? 'Saving...' : 'Save & Fill'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _emerald600,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    nameCtrl.dispose();
    phoneCtrl.dispose();
    licCtrl.dispose();

    if (savedMap != null && mounted) {
      setState(() {
        _driverNameController.text = savedMap['name'] ?? '';
        _driverPhoneController.text = savedMap['phone'] ?? '';
        if ((savedMap['license'] ?? '').isNotEmpty) {
          _licenseController.text = savedMap['license']!;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Driver "${savedMap['name']}" saved to Master & filled.'),
          backgroundColor: _emerald600,
        ),
      );
    }
  }

  Widget _reqLabel(String label) {
    return Text.rich(
      TextSpan(
        text: label,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _slate700),
        children: const [
          TextSpan(
            text: ' *',
            style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.w900),
          ),
        ],
      ),
    );
  }

  InputDecoration _reqInputDecoration({
    required String label,
    String? hintText,
    Widget? prefixIcon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      label: _reqLabel(label),
      hintText: hintText,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: const Color(0xFFFAFBFF),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFFC7D2FE)),
      ),
    );
  }

  Widget _buildLorryCard() {
    final hasDl = _dlData != null;
    final hasHeavy = hasDl ? _hasHeavyTransportClass(_dlData!) : true;
    final trExpired = hasDl ? _isTrExpired(_dlData!) : false;
    final dlHealthy = hasDl && hasHeavy && !trExpired;

    return _buildCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSectionHeader('Lorry & Driver Details', Icons.local_shipping_outlined, _indigo600),
          // Searchable Vehicle Autocomplete (↑↓ + Enter) + Inline Quick Add
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: KeyedSubtree(
                  key: ValueKey('veh_auto_$_vehicleAutoEpoch'),
                  child: Autocomplete<Vehicle>(
              displayStringForOption: (v) => v.vehicleNumber,
              initialValue: _selectedVehicle != null
                  ? TextEditingValue(text: _selectedVehicle!.vehicleNumber)
                  : TextEditingValue.empty,
              optionsBuilder: (textEditingValue) {
                final q = textEditingValue.text.trim().toLowerCase();
                if (q.isEmpty) return _vehicles.take(25);
                return _vehicles.where((v) =>
                    v.vehicleNumber.toLowerCase().contains(q) ||
                    (v.ownerName?.toLowerCase().contains(q) ?? false));
              },
              onSelected: (v) {
                setState(() {
                  _selectedVehicle = v;
                  _driverNameController.text = v.ownerName ?? '';
                  _driverPhoneController.text = v.ownerPhone ?? '';
                });
                _gcScanFocusNode.requestFocus();
              },
              fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
                return TextFormField(
                  controller: controller,
                  focusNode: focusNode,
                  autofocus: _selectedVehicle == null && _activeGdmId == null,
                  textInputAction: TextInputAction.next,
                  onFieldSubmitted: (_) => onFieldSubmitted(),
                  decoration: _reqInputDecoration(
                    label: 'Vehicle Number',
                    hintText: 'Type vehicle no (↑↓ + Enter)...',
                    prefixIcon: const Icon(Icons.directions_bus_outlined, size: 17, color: _indigo600),
                  ),
                  onChanged: (val) {
                    if (_selectedVehicle != null && val != _selectedVehicle!.vehicleNumber) {
                      setState(() => _selectedVehicle = null);
                    }
                  },
                );
              },
              optionsViewBuilder: (context, onSelected, options) {
                final highlightedIndex = AutocompleteHighlightedOption.of(context);
                return Align(
                  alignment: Alignment.topLeft,
                  child: Material(
                    elevation: 6,
                    borderRadius: BorderRadius.circular(10),
                    color: Colors.white,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: 240,
                        maxWidth: (MediaQuery.of(context).size.width - 48).clamp(240.0, 360.0),
                      ),
                      child: ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        shrinkWrap: true,
                        itemCount: options.length,
                        itemBuilder: (ctx, index) {
                          final v = options.elementAt(index);
                          final isHi = index == highlightedIndex;
                          if (isHi) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (ctx.mounted) Scrollable.ensureVisible(ctx, alignment: 0.5);
                            });
                          }
                          return InkWell(
                            onTap: () => onSelected(v),
                            child: Container(
                              color: isHi ? _indigo50 : Colors.transparent,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    v.vehicleNumber,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: isHi ? FontWeight.w800 : FontWeight.w700,
                                      color: isHi ? _indigo700 : _slate900,
                                    ),
                                  ),
                                  if ((v.ownerName?.isNotEmpty ?? false) || (v.type?.isNotEmpty ?? false))
                                    Text(
                                      [if (v.type?.isNotEmpty ?? false) v.type!, if (v.ownerName?.isNotEmpty ?? false) v.ownerName!].join(' • '),
                                      style: const TextStyle(fontSize: 11, color: _slate500),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: 'Quick Add Vehicle',
                child: SizedBox(
                  height: 46,
                  child: OutlinedButton(
                    onPressed: _openQuickAddVehicleDialog,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(44, 46),
                      foregroundColor: _indigo700,
                      backgroundColor: _indigo50,
                      side: const BorderSide(color: Color(0xFFC7D2FE)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Icon(Icons.add_rounded, size: 20),
                  ),
                ),
              ),
            ],
          ),
          if (_selectedVehicle != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: _indigo50,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: _indigo100),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.check_circle_rounded, size: 13, color: _indigo600),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      [
                        _selectedVehicle!.vehicleNumber,
                        if ((_selectedVehicle!.type ?? '').isNotEmpty) _selectedVehicle!.type!,
                        if ((_selectedVehicle!.ownerName ?? '').isNotEmpty) _selectedVehicle!.ownerName!,
                      ].join('  •  '),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _indigo700),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          Builder(
            builder: (context) {
              final isNarrow = MediaQuery.of(context).size.width < 650;
              final driverNameField = TextFormField(
                controller: _driverNameController,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Driver Name'),
              );
              final driverPhoneField = TextFormField(
                controller: _driverPhoneController,
                textInputAction: TextInputAction.next,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Driver Phone'),
              );
              final startKmField = TextFormField(
                controller: _startKmController,
                textInputAction: TextInputAction.next,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Start KM'),
              );
              final quickAddDriverBtn = Tooltip(
                message: 'Quick Add Driver to Master',
                child: SizedBox(
                  height: 46,
                  child: OutlinedButton(
                    onPressed: _openQuickAddDriverDialog,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(44, 46),
                      foregroundColor: _emerald700,
                      backgroundColor: _emerald50,
                      side: const BorderSide(color: Color(0xFFA7F3D0)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Icon(Icons.person_add_alt_1_rounded, size: 19),
                  ),
                ),
              );

              if (isNarrow) {
                return Column(
                  children: [
                    Row(
                      children: [
                        Expanded(child: driverNameField),
                        const SizedBox(width: 8),
                        quickAddDriverBtn,
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(flex: 3, child: driverPhoneField),
                        const SizedBox(width: 10),
                        Expanded(flex: 2, child: startKmField),
                      ],
                    ),
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(child: driverNameField),
                  const SizedBox(width: 10),
                  Expanded(child: driverPhoneField),
                  const SizedBox(width: 10),
                  SizedBox(width: 105, child: startKmField),
                  const SizedBox(width: 6),
                  quickAddDriverBtn,
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          // Collapsible VAHAN DL Verification Strip (saves ~95px when not needed)
          if (!_showDlVerify && !hasDl)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _showDlVerify = true),
                icon: const Icon(Icons.verified_user_outlined, size: 15, color: _indigo600),
                label: const Text(
                  'Verify Driver License (VAHAN) — Optional',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _indigo600),
                ),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _slate50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _slate200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'VAHAN DL VERIFICATION (OPTIONAL)',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: _slate500, letterSpacing: 0.4),
                      ),
                      if (!hasDl)
                        InkWell(
                          onTap: () => setState(() => _showDlVerify = false),
                          child: const Text(
                            'Hide',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _slate500),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        controller: _licenseController,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(labelText: 'DL Number', hintText: 'TN67...'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        controller: _dobController,
                        readOnly: true,
                        onTap: _pickDob,
                        decoration: const InputDecoration(
                          labelText: 'DOB',
                          hintText: 'YYYY-MM-DD',
                          suffixIcon: Icon(Icons.calendar_today_rounded, size: 14),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: _isFetchingDl ? null : _verifyDL,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _indigo600,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      child: _isFetchingDl
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Text('Verify', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                if (hasDl) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: dlHealthy ? _emerald50 : const Color(0xFFFFF1F2),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: dlHealthy ? const Color(0xFFA7F3D0) : const Color(0xFFFECDD3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              dlHealthy ? Icons.verified_rounded : Icons.warning_amber_rounded,
                              size: 14,
                              color: dlHealthy ? _emerald700 : const Color(0xFFBE123C),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                dlHealthy
                                    ? 'Transport Eligible • ${_dlData!['owner_name'] ?? 'Verified'}'
                                    : trExpired
                                        ? 'TR Validity Expired • ${_dlData!['owner_name'] ?? ''}'
                                        : 'Missing Heavy/Transport Class • ${_dlData!['owner_name'] ?? ''}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: dlHealthy ? _emerald700 : const Color(0xFFBE123C),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'TR Valid Upto: ${_dlData!['validity_tr'] ?? 'N/A'}  •  Classes: ${_dlData!['vehicle_classes'] ?? 'N/A'}',
                          style: TextStyle(
                            fontSize: 11,
                            color: trExpired ? const Color(0xFFBE123C) : _slate700,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          _buildTransportThroughSection(),
        ],
      ),
    );
  }

  Future<void> _openQuickAddSupplierDialog({String initialName = ''}) async {
    final nameCtrl = TextEditingController(text: initialName.trim());
    final cityCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    bool isSaving = false;
    String? err;

    final created = await showDialog<LorrySupplier>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          Future<void> submit() async {
            final n = nameCtrl.text.trim();
            if (n.isEmpty) {
              setDlgState(() => err = 'Supplier name is required.');
              return;
            }
            setDlgState(() {
              isSaving = true;
              err = null;
            });
            try {
              final saved = await ApiService.saveLorrySupplier({
                'name': n,
                'city': cityCtrl.text.trim(),
                'phone': phoneCtrl.text.trim(),
              });
              if (ctx.mounted) Navigator.pop(ctx, saved);
            } catch (e) {
              setDlgState(() {
                isSaving = false;
                err = e.toString().replaceFirst('Exception: ', '');
              });
            }
          }

          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: const Row(
              children: [
                Icon(Icons.handshake_rounded, color: _emerald600, size: 20),
                SizedBox(width: 8),
                Text('Quick Add Lorry Supplier', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: _slate900)),
              ],
            ),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (err != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(err!, style: const TextStyle(fontSize: 12, color: Colors.red, fontWeight: FontWeight.w600)),
                    ),
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Supplier / Broker Name *',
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
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'City / Place',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: phoneCtrl,
                          keyboardType: TextInputType.phone,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => isSaving ? null : submit(),
                          decoration: const InputDecoration(
                            labelText: 'Phone',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton.icon(
                onPressed: isSaving ? null : submit,
                icon: isSaving
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check_rounded, size: 16),
                label: Text(isSaving ? 'Saving...' : 'Save & Select'),
                style: ElevatedButton.styleFrom(backgroundColor: _emerald600, foregroundColor: Colors.white),
              ),
            ],
          );
        },
      ),
    );

    nameCtrl.dispose();
    cityCtrl.dispose();
    phoneCtrl.dispose();

    if (created != null && mounted) {
      setState(() {
        _lorrySuppliers = [created, ..._lorrySuppliers.where((s) => s.id != created.id)];
        _transportThrough = 'Lorry Supplier';
        _supplierNameController.text = created.name;
        _supplierPhoneController.text = created.phone ?? '';
        _supplierAutoEpoch++;
      });
    }
  }

  Widget _buildTransportThroughSection() {
    final isSupplier = _transportThrough == 'Lorry Supplier';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isSupplier ? const Color(0xFFFFFBEB) : _slate50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isSupplier ? const Color(0xFFFDE68A) : _slate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isSupplier ? Icons.handshake_rounded : Icons.local_shipping_outlined,
                size: 15,
                color: isSupplier ? const Color(0xFFB45309) : _slate500,
              ),
              const SizedBox(width: 6),
              const Text(
                'Transport Through',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _slate900),
              ),
              const Spacer(),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'Direct', label: Text('Direct', style: TextStyle(fontSize: 11))),
                  ButtonSegment(value: 'Lorry Supplier', label: Text('Lorry Supplier', style: TextStyle(fontSize: 11))),
                ],
                selected: {_transportThrough},
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
                ),
                onSelectionChanged: (set) {
                  setState(() {
                    _transportThrough = set.first;
                    if (_transportThrough == 'Direct') {
                      _supplierNameController.clear();
                      _supplierPhoneController.clear();
                      _supplierAutoEpoch++;
                    }
                  });
                },
              ),
            ],
          ),
          if (isSupplier) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: KeyedSubtree(
                    key: ValueKey('gdm_supplier_auto_$_supplierAutoEpoch'),
                    child: Autocomplete<LorrySupplier>(
                      displayStringForOption: (s) => s.name,
                      initialValue: TextEditingValue(text: _supplierNameController.text),
                      optionsBuilder: (val) {
                        final q = val.text.trim().toLowerCase();
                        if (q.isEmpty) return _lorrySuppliers.take(25);
                        return _lorrySuppliers.where((s) =>
                            s.name.toLowerCase().contains(q) ||
                            (s.city?.toLowerCase().contains(q) ?? false) ||
                            (s.phone?.toLowerCase().contains(q) ?? false));
                      },
                      onSelected: (s) {
                        setState(() {
                          _supplierNameController.text = s.name;
                          _supplierPhoneController.text = s.phone ?? '';
                        });
                      },
                      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
                        return TextFormField(
                          controller: controller,
                          focusNode: focusNode,
                          textInputAction: TextInputAction.next,
                          onChanged: (v) => _supplierNameController.text = v.trim(),
                          onFieldSubmitted: (_) => onFieldSubmitted(),
                          decoration: _reqInputDecoration(
                            label: 'Lorry Supplier Name',
                            hintText: 'Search or type lorry supplier...',
                            prefixIcon: const Icon(Icons.search_rounded, size: 16, color: Color(0xFFB45309)),
                          ),
                        );
                      },
                      optionsViewBuilder: (context, onSelected, options) {
                        final hi = AutocompleteHighlightedOption.of(context);
                        return Align(
                          alignment: Alignment.topLeft,
                          child: Material(
                            elevation: 6,
                            borderRadius: BorderRadius.circular(10),
                            color: Colors.white,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: 200,
                                maxWidth: (MediaQuery.of(context).size.width - 48).clamp(240.0, 360.0),
                              ),
                              child: ListView.builder(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                shrinkWrap: true,
                                itemCount: options.length,
                                itemBuilder: (ctx, idx) {
                                  final s = options.elementAt(idx);
                                  final isHi = idx == hi;
                                  return InkWell(
                                    onTap: () => onSelected(s),
                                    child: Container(
                                      color: isHi ? const Color(0xFFFFFBEB) : Colors.transparent,
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      child: Text(
                                        [
                                          s.name,
                                          if (s.city?.trim().isNotEmpty == true) s.city!.trim(),
                                          if (s.phone?.trim().isNotEmpty == true) s.phone!.trim(),
                                        ].join(' • '),
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: isHi ? FontWeight.w800 : FontWeight.w600,
                                          color: _slate900,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => _openQuickAddSupplierDialog(initialName: _supplierNameController.text),
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: const Text('New', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFB45309),
                    side: const BorderSide(color: Color(0xFFF59E0B)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMemoCard(String dateStr, String timeStr) {
    return _buildCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSectionHeader(
            'Delivery Memo Details',
            Icons.description_outlined,
            _emerald600,
            trailing: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'Multiple Consignee', label: Text('Multi', style: TextStyle(fontSize: 11))),
                ButtonSegment(value: 'Single Consignee', label: Text('Single', style: TextStyle(fontSize: 11))),
              ],
              selected: {_consigneeMode},
              showSelectedIcon: false,
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
              ),
              onSelectionChanged: (set) {
                setState(() {
                  _consigneeMode = set.first;
                  if (_consigneeMode == 'Multiple Consignee') {
                    _selectedConsignee = null;
                    _consigneeAutoEpoch++;
                    _toNameController.text = 'AS PER BILLS';
                  }
                });
                if (_consigneeMode == 'Single Consignee' && _consignees.isEmpty) {
                  ApiService.getConsignees().then((list) {
                    if (mounted && list.isNotEmpty) {
                      setState(() => _consignees = list);
                    }
                  }).catchError((_) {});
                }
              },
            ),
          ),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: _pickDate,
                  child: InputDecorator(
                    decoration: _reqInputDecoration(
                      label: 'Date',
                      suffixIcon: const Icon(Icons.calendar_today_rounded, size: 14, color: _indigo600),
                    ),
                    child: Text(dateStr, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  onTap: _pickTime,
                  child: InputDecorator(
                    decoration: _reqInputDecoration(
                      label: 'Time',
                      suffixIcon: const Icon(Icons.access_time_rounded, size: 14, color: _indigo600),
                    ),
                    child: Text(timeStr, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextFormField(
                  controller: _fromLocationController,
                  textInputAction: TextInputAction.next,
                  decoration: _reqInputDecoration(label: 'From Station'),
                ),
              ),
            ],
          ),
          if (_consigneeMode == 'Single Consignee') ...[
            const SizedBox(height: 10),
            KeyedSubtree(
              key: ValueKey('gdm_cnee_auto_$_consigneeAutoEpoch'),
              child: Autocomplete<Consignee>(
                displayStringForOption: (c) => c.name,
                initialValue: _selectedConsignee != null
                    ? TextEditingValue(text: _selectedConsignee!.name)
                    : TextEditingValue.empty,
                optionsBuilder: (val) async {
                  final q = val.text.trim();
                  final ql = q.toLowerCase();
                  if (ql.isEmpty) {
                    if (_consignees.isNotEmpty) return _consignees.take(25);
                    try {
                      final fetched = await ApiService.getConsignees(limit: 25);
                      if (mounted && fetched.isNotEmpty) _consignees = fetched;
                      return fetched;
                    } catch (_) {
                      return const Iterable<Consignee>.empty();
                    }
                  }
                  final local = _consignees.where((c) =>
                      c.name.toLowerCase().contains(ql) ||
                      (c.city?.toLowerCase().contains(ql) ?? false) ||
                      (c.gstin?.toLowerCase().contains(ql) ?? false) ||
                      (c.phone?.toLowerCase().contains(ql) ?? false)).take(30).toList();
                  if (q.length >= 2) {
                    try {
                      final remote = await ApiService.getConsignees(query: q, limit: 30);
                      if (remote.isNotEmpty) {
                        final seen = <int>{for (final c in remote) c.id};
                        final merged = <Consignee>[
                          ...remote,
                          ...local.where((c) => !seen.contains(c.id)),
                        ];
                        // Cache newly discovered consignees for subsequent checks
                        final existingIds = <int>{for (final c in _consignees) c.id};
                        final newOnes = remote.where((c) => !existingIds.contains(c.id)).toList();
                        if (newOnes.isNotEmpty) {
                          _consignees = [...newOnes, ..._consignees];
                        }
                        return merged.take(30);
                      }
                    } catch (_) {}
                  }
                  return local;
                },
                onSelected: (c) {
                  setState(() {
                    _selectedConsignee = c;
                    _toNameController.text = c.name;
                    if (c.city != null && c.city!.isNotEmpty) {
                      _deliveryAtController.text = c.city!;
                    }
                  });
                },
                fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
                  return TextFormField(
                    controller: controller,
                    focusNode: focusNode,
                    textInputAction: TextInputAction.next,
                    onFieldSubmitted: (_) => onFieldSubmitted(),
                    decoration: _reqInputDecoration(
                      label: 'Select Single Consignee',
                      hintText: 'Type consignee name, city, GSTIN or phone (↑↓ + Enter)...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 17, color: _indigo600),
                    ),
                  );
                },
                optionsViewBuilder: (context, onSelected, options) {
                  final hi = AutocompleteHighlightedOption.of(context);
                  return Align(
                    alignment: Alignment.topLeft,
                    child: Material(
                      elevation: 6,
                      borderRadius: BorderRadius.circular(10),
                      color: Colors.white,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: 220,
                          maxWidth: (MediaQuery.of(context).size.width - 48).clamp(240.0, 400.0),
                        ),
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          shrinkWrap: true,
                          itemCount: options.length,
                          itemBuilder: (ctx, index) {
                            final c = options.elementAt(index);
                            final isHi = index == hi;
                            if (isHi) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (ctx.mounted) Scrollable.ensureVisible(ctx, alignment: 0.5);
                              });
                            }
                            return InkWell(
                              onTap: () => onSelected(c),
                              child: Container(
                                color: isHi ? _emerald50 : Colors.transparent,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                child: Text(
                                  '${c.name}${c.city != null && c.city!.isNotEmpty ? ' • ${c.city}' : ''}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: isHi ? FontWeight.w800 : FontWeight.w600,
                                    color: isHi ? _emerald700 : _slate900,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: TextFormField(
                  controller: _toNameController,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'To Name / Destination'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: CityAutocompleteField(
                  controller: _deliveryAtController,
                  hubsFirst: true,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Delivery At (City / Hub)'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Collapsible Consolidated E-Way Bill (CEWB) Strip — keeps both top cards balanced
          if (!_showCewbField && _cewbNumberController.text.trim().isEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _showCewbField = true),
                icon: const Icon(Icons.assignment_outlined, size: 15, color: _emerald600),
                label: const Text(
                  'Add Consolidated E-Way Bill (CEWB) — Optional',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _emerald700),
                ),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _cewbNumberController,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Consolidated E-Way Bill (CEWB) No. (Optional)',
                      prefixIcon: Icon(Icons.assignment_outlined, size: 17),
                    ),
                  ),
                ),
                if (_cewbNumberController.text.trim().isEmpty) ...[
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: () => setState(() => _showCewbField = false),
                    style: TextButton.styleFrom(
                      foregroundColor: _slate500,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      minimumSize: Size.zero,
                    ),
                    child: const Text('Hide', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _openPickPendingGcsDialog() async {
    final prefix = _gdmCompanyMode == 'A' ? 'AP-' : 'BELL-';
    final alreadyLinked = _linkedGcs.map((r) => r.gc.gcNumber).toSet();

    // Pre-fetch raw GCs so we can build rows immediately with zero extra calls
    List<_GdmGcRow> allPending = [];
    String? loadError;
    bool isLoading = true;
    String searchQ = '';
    String selectedGodown = 'ALL';
    String selectedCity = 'ALL';
    final Set<String> checkedGcNos = {};

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        bool startedFetch = false;
        return StatefulBuilder(
          builder: (ctx, setDlgState) {
            if (!startedFetch) {
              startedFetch = true;
              ApiService.getGcsRaw(limit: 250).then((rawList) {
                if (!ctx.mounted) return;
                final List<_GdmGcRow> filtered = [];
                for (final item in rawList) {
                  if (item is! Map) continue;
                  final m = Map<String, dynamic>.from(item);
                  final row = _buildGcRowFromRaw(m);
                  final gc = row.gc;
                  // Unloaded (no GDM or belongs to this GDM being edited), non-cancelled, matching company, not already linked
                  if (gc.gdmId != null && gc.gdmId != _activeGdmId) continue;
                  if (gc.status == 'Cancelled') continue;
                  if (!gc.gcNumber.startsWith(prefix)) continue;
                  if (alreadyLinked.contains(gc.gcNumber)) continue;

                  // Respect Single Consignee mode if selected
                  if (_consigneeMode == 'Single Consignee' && _selectedConsignee != null) {
                    final targetRootId = _selectedConsignee!.parentId ?? _selectedConsignee!.id;
                    Consignee? gcConsignee;
                    if (gc.consigneeId != null) {
                      try {
                        gcConsignee = _consignees.firstWhere((c) => c.id == gc.consigneeId);
                      } catch (_) {}
                    }
                    final gcRootId = gcConsignee?.parentId ?? gc.consigneeId;
                    if (gcRootId != null && gcRootId != targetRootId) continue;
                  }
                  filtered.add(row);
                }
                setDlgState(() {
                  allPending = filtered;
                  isLoading = false;
                });
              }).catchError((e) {
                if (!ctx.mounted) return;
                setDlgState(() {
                  loadError = _cleanError(e);
                  isLoading = false;
                });
              });
            }

            // Distinct godowns and cities from pending GCs
            final godownSet = <String>{};
            final citySet = <String>{};
            for (final r in allPending) {
              for (final g in r.gc.godownNames) {
                godownSet.add(g);
              }
              final c = r.gc.toLocation.trim();
              if (c.isNotEmpty) citySet.add(c);
            }
            final godowns = ['ALL', ...godownSet.toList()..sort()];
            final cities = ['ALL', ...citySet.toList()..sort()];

            final visible = allPending.where((r) {
              final gc = r.gc;
              if (selectedGodown != 'ALL' && !gc.godownNames.contains(selectedGodown)) return false;
              if (selectedCity != 'ALL' && gc.toLocation.trim() != selectedCity) return false;
              if (searchQ.isNotEmpty) {
                final q = searchQ.toLowerCase();
                final hay = '${gc.gcNumber} ${gc.consignorName} ${gc.consigneeName} ${gc.toLocation} ${gc.godownNames.join(' ')}'.toLowerCase();
                if (!hay.contains(q)) return false;
              }
              return true;
            }).toList();

            final allVisibleChecked = visible.isNotEmpty && visible.every((r) => checkedGcNos.contains(r.gc.gcNumber));

            // Summary of selected rows
            int selPkgs = 0;
            double selFreight = 0;
            for (final r in allPending) {
              if (checkedGcNos.contains(r.gc.gcNumber)) {
                selPkgs += r.gc.goods.fold<int>(0, (s, g) => s + (g.articleCount ?? 0));
                selFreight += r.gc.freightTotal;
              }
            }

            return Dialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880, maxHeight: 620),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Modal Header
                    Container(
                      padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: _slate200)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(7),
                            decoration: BoxDecoration(
                              color: _emerald50,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: const Icon(Icons.warehouse_outlined, color: _emerald600, size: 19),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Pick Pending GCs (${prefix.replaceAll('-', '')} Godown Stock)',
                                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: _slate900),
                                ),
                                Text(
                                  isLoading
                                      ? 'Loading unloaded GCs...'
                                      : '${visible.length} pending GC${visible.length == 1 ? '' : 's'} ready for loading',
                                  style: const TextStyle(fontSize: 11.5, color: _slate500),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: const Icon(Icons.close_rounded, size: 20, color: _slate500),
                          ),
                        ],
                      ),
                    ),

                    // Filter Bar
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      color: _slate50,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: TextField(
                                  autofocus: true,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    filled: true,
                                    fillColor: Colors.white,
                                    hintText: 'Filter by GC No, Consignor, Consignee, City...',
                                    hintStyle: const TextStyle(fontSize: 12, color: _slate500),
                                    prefixIcon: const Icon(Icons.search_rounded, size: 16, color: _slate500),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _slate200)),
                                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _slate200)),
                                  ),
                                  onChanged: (v) => setDlgState(() => searchQ = v.trim()),
                                ),
                              ),
                              const SizedBox(width: 10),
                              SizedBox(
                                width: 170,
                                child: DropdownButtonFormField<String>(
                                  initialValue: cities.contains(selectedCity) ? selectedCity : 'ALL',
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    filled: true,
                                    fillColor: Colors.white,
                                    labelText: 'Destination',
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _slate200)),
                                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _slate200)),
                                  ),
                                  items: cities
                                      .map((c) => DropdownMenuItem(
                                            value: c,
                                            child: Text(c == 'ALL' ? 'All Cities' : c, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                                          ))
                                      .toList(),
                                  onChanged: (v) => setDlgState(() => selectedCity = v ?? 'ALL'),
                                ),
                              ),
                            ],
                          ),
                          if (godowns.length > 1) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: godowns.map((g) {
                                final isSel = selectedGodown == g;
                                return ChoiceChip(
                                  label: Text(
                                    g == 'ALL' ? 'All Godowns' : g,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: isSel ? _indigo700 : _slate700,
                                    ),
                                  ),
                                  selected: isSel,
                                  selectedColor: _indigo100,
                                  backgroundColor: Colors.white,
                                  side: BorderSide(color: isSel ? _indigo600 : _slate200),
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  onSelected: (_) => setDlgState(() => selectedGodown = g),
                                );
                              }).toList(),
                            ),
                          ],
                        ],
                      ),
                    ),

                    const Divider(height: 1, color: _slate200),

                    // Select-All Header Strip
                    if (!isLoading && loadError == null && visible.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                        color: _slate100,
                        child: Row(
                          children: [
                            SizedBox(
                              width: 28,
                              height: 24,
                              child: Checkbox(
                                value: allVisibleChecked,
                                activeColor: _indigo600,
                                onChanged: (val) {
                                  setDlgState(() {
                                    if (val == true) {
                                      for (final r in visible) {
                                        checkedGcNos.add(r.gc.gcNumber);
                                      }
                                    } else {
                                      for (final r in visible) {
                                        checkedGcNos.remove(r.gc.gcNumber);
                                      }
                                    }
                                  });
                                },
                              ),
                            ),
                            const SizedBox(width: 6),
                            const SizedBox(width: 82, child: Text('GC NO', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                            const Expanded(flex: 3, child: Text('CONSIGNOR → CONSIGNEE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                            const SizedBox(width: 110, child: Text('TO CITY', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                            const SizedBox(width: 82, child: Text('GODOWN', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                            const SizedBox(width: 48, child: Text('PKGS', textAlign: TextAlign.right, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                            const SizedBox(width: 72, child: Text('FREIGHT', textAlign: TextAlign.right, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                          ],
                        ),
                      ),

                    // List Body
                    Expanded(
                      child: isLoading
                          ? const Center(child: CircularProgressIndicator())
                          : loadError != null
                              ? Center(
                                  child: Text('Error: $loadError', style: const TextStyle(color: Colors.red, fontSize: 13)),
                                )
                              : visible.isEmpty
                                  ? Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.inventory_2_outlined, size: 36, color: _slate300),
                                          const SizedBox(height: 8),
                                          Text(
                                            allPending.isEmpty
                                                ? 'All ${prefix.replaceAll('-', '')} GCs are already loaded!'
                                                : 'No pending GCs match your filter.',
                                            style: const TextStyle(fontSize: 13, color: _slate500, fontWeight: FontWeight.w600),
                                          ),
                                        ],
                                      ),
                                    )
                                  : ListView.separated(
                                      itemCount: visible.length,
                                      separatorBuilder: (_, __) => const Divider(height: 1, color: _slate100),
                                      itemBuilder: (ctx, i) {
                                        final row = visible[i];
                                        final gc = row.gc;
                                        final isChecked = checkedGcNos.contains(gc.gcNumber);
                                        final qty = gc.goods.fold<int>(0, (s, item) => s + (item.articleCount ?? 0));
                                        final godownStr = gc.godownNames.isEmpty ? '—' : gc.godownNames.join(', ');
                                        return InkWell(
                                          onTap: () {
                                            setDlgState(() {
                                              if (isChecked) {
                                                checkedGcNos.remove(gc.gcNumber);
                                              } else {
                                                checkedGcNos.add(gc.gcNumber);
                                              }
                                            });
                                          },
                                          child: Container(
                                            color: isChecked
                                                ? _indigo50.withValues(alpha: 0.7)
                                                : (i.isOdd ? _slate50 : Colors.white),
                                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                            child: Row(
                                              children: [
                                                SizedBox(
                                                  width: 28,
                                                  height: 24,
                                                  child: Checkbox(
                                                    value: isChecked,
                                                    activeColor: _indigo600,
                                                    onChanged: (v) {
                                                      setDlgState(() {
                                                        if (v == true) {
                                                          checkedGcNos.add(gc.gcNumber);
                                                        } else {
                                                          checkedGcNos.remove(gc.gcNumber);
                                                        }
                                                      });
                                                    },
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                SizedBox(
                                                  width: 82,
                                                  child: Text(
                                                    gc.gcNumber,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w800,
                                                      color: _indigo700,
                                                      fontFamily: 'monospace',
                                                    ),
                                                  ),
                                                ),
                                                Expanded(
                                                  flex: 3,
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Text(
                                                        gc.consignorName,
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _slate900),
                                                      ),
                                                      Text(
                                                        '→ ${gc.consigneeName}',
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: const TextStyle(fontSize: 11, color: _slate500),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                SizedBox(
                                                  width: 110,
                                                  child: Align(
                                                    alignment: Alignment.centerLeft,
                                                    child: Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                      decoration: BoxDecoration(
                                                        color: _slate100,
                                                        borderRadius: BorderRadius.circular(5),
                                                      ),
                                                      child: Text(
                                                        gc.toLocation.isEmpty ? '—' : gc.toLocation,
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _slate700),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                SizedBox(
                                                  width: 82,
                                                  child: Text(
                                                    godownStr,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _emerald700),
                                                  ),
                                                ),
                                                SizedBox(
                                                  width: 48,
                                                  child: Text(
                                                    '$qty',
                                                    textAlign: TextAlign.right,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w800,
                                                      color: _slate900,
                                                      fontFeatures: [FontFeature.tabularFigures()],
                                                    ),
                                                  ),
                                                ),
                                                SizedBox(
                                                  width: 72,
                                                  child: Text(
                                                    '₹${gc.freightTotal.toStringAsFixed(0)}',
                                                    textAlign: TextAlign.right,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w700,
                                                      color: _slate700,
                                                      fontFeatures: [FontFeature.tabularFigures()],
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

                    // Footer Action Bar
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        border: Border(top: BorderSide(color: _slate200)),
                        borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
                      ),
                      child: Row(
                        children: [
                          if (checkedGcNos.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: _indigo50,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: _indigo100),
                              ),
                              child: Text(
                                '${checkedGcNos.length} selected  •  $selPkgs pkgs  •  ₹${selFreight.toStringAsFixed(0)}',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _indigo700),
                              ),
                            )
                          else
                            const Text(
                              'Select one or more GCs to add to this manifest',
                              style: TextStyle(fontSize: 12, color: _slate500),
                            ),
                          const Spacer(),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Cancel'),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            onPressed: checkedGcNos.isEmpty
                                ? null
                                : () {
                                    final toAdd = allPending
                                        .where((r) => checkedGcNos.contains(r.gc.gcNumber))
                                        .toList();
                                    Navigator.pop(ctx);
                                    if (mounted && toAdd.isNotEmpty) {
                                      setState(() {
                                        for (final r in toAdd) {
                                          if (!_linkedGcs.any((e) => e.gc.gcNumber == r.gc.gcNumber)) {
                                            _linkedGcs.add(r);
                                          }
                                        }
                                      });
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text('Added ${toAdd.length} GC${toAdd.length == 1 ? '' : 's'} to manifest.'),
                                          backgroundColor: _emerald600,
                                        ),
                                      );
                                    }
                                  },
                            icon: const Icon(Icons.add_task_rounded, size: 17),
                            label: Text(
                              checkedGcNos.isEmpty
                                  ? 'Add Selected'
                                  : 'Add ${checkedGcNos.length} GC${checkedGcNos.length == 1 ? '' : 's'}',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _indigo600,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDespatchListCard(Map<String, int> pkg, double totalFreight, int expiredCount, int expiringCount) {
    final prefix = _gdmCompanyMode == 'A' ? 'AP-' : 'BELL-';
    final isAp = _gdmCompanyMode == 'A';
    return _buildCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Single-Row Unified Toolbar: Title + Compact GC Input + Pick Pending + Freight Toggle
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              // Left cluster: Title + Compact 4-digit GC Entry + Scan + Pick Pending
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.list_alt_rounded, size: 18, color: _indigo600),
                      const SizedBox(width: 6),
                      Text(
                        'Despatch List (${_linkedGcs.length})',
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: _slate900),
                      ),
                    ],
                  ),
                  const SizedBox(width: 4),
                  // Compact GC Number Input (prefix + 150px input, pixel-matched 38px height)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        height: 38,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isAp ? _indigo50 : _emerald50,
                          borderRadius: const BorderRadius.horizontal(left: Radius.circular(8)),
                          border: Border(
                            top: BorderSide(color: isAp ? _indigo100 : const Color(0xFFA7F3D0)),
                            bottom: BorderSide(color: isAp ? _indigo100 : const Color(0xFFA7F3D0)),
                            left: BorderSide(color: isAp ? _indigo100 : const Color(0xFFA7F3D0)),
                          ),
                        ),
                        child: Text(
                          prefix,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w900,
                            color: isAp ? _indigo700 : _emerald700,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 150,
                        height: 38,
                        child: TextField(
                          controller: _searchGcController,
                          focusNode: _gcScanFocusNode,
                          textAlignVertical: TextAlignVertical.center,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, fontFamily: 'monospace'),
                          decoration: const InputDecoration(
                            isDense: false,
                            constraints: BoxConstraints.tightFor(height: 38),
                            hintText: 'GC No (Enter)',
                            hintStyle: TextStyle(fontSize: 12, fontFamily: '', fontWeight: FontWeight.w500, color: _slate500),
                            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                            border: OutlineInputBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(8))),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.horizontal(right: Radius.circular(8)),
                              borderSide: BorderSide(color: _slate200),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.horizontal(right: Radius.circular(8)),
                              borderSide: BorderSide(color: _indigo600, width: 1.6),
                            ),
                          ),
                          onSubmitted: (_) => _addGc(),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(
                    height: 38,
                    child: ElevatedButton.icon(
                      onPressed: _isAddingGc ? null : () => _addGc(),
                      icon: _isAddingGc
                          ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.add_link_rounded, size: 16),
                      label: const Text('Link', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _indigo600,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  Tooltip(
                    message: 'Scan GC Barcode / QR',
                    child: SizedBox(
                      height: 38,
                      width: 38,
                      child: OutlinedButton(
                        onPressed: _isAddingGc
                            ? null
                            : () async {
                                final scanned = await BarcodeScannerModal.show(
                                  context,
                                  title: 'Scan GC Barcode / QR',
                                  subtitle: 'Scan a GC receipt to add to this GDM',
                                );
                                if (scanned != null && scanned.isNotEmpty) {
                                  _addGc(scanned);
                                }
                              },
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          side: const BorderSide(color: _slate300),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        child: const Icon(Icons.qr_code_scanner_rounded, size: 17, color: _indigo600),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 38,
                    child: OutlinedButton.icon(
                      onPressed: _openPickPendingGcsDialog,
                      icon: const Icon(Icons.warehouse_outlined, size: 15, color: _emerald700),
                      label: const Text(
                        'Pick Pending GCs',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _emerald700),
                      ),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _emerald50,
                        side: const BorderSide(color: Color(0xFFA7F3D0)),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  if (_linkedGcs.isNotEmpty)
                    SizedBox(
                      height: 38,
                      child: OutlinedButton.icon(
                        onPressed: _isRefreshingFreights
                            ? null
                            : () => _refreshLinkedGcsFreight(showToast: true),
                        icon: _isRefreshingFreights
                            ? const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.sync_rounded, size: 15, color: _indigo700),
                        label: const Text(
                          'Refresh Freight',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _indigo700),
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: _indigo50,
                          side: const BorderSide(color: _indigo100),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                ],
              ),

              // Right cluster: Compact Freight Mode Segmented Toggle + Optional Overall ₹
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'Use Individual GC Freight',
                        label: Text('Per GC', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                      ),
                      ButtonSegment(
                        value: 'Set Overall Rate',
                        label: Text('Overall ₹', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                      ),
                    ],
                    selected: {_freightMode},
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
                    ),
                    onSelectionChanged: (set) {
                      setState(() => _freightMode = set.first);
                    },
                  ),
                  if (_freightMode == 'Set Overall Rate')
                    SizedBox(
                      width: 130,
                      height: 38,
                      child: TextFormField(
                        controller: _overallRateController,
                        keyboardType: TextInputType.number,
                        textAlignVertical: TextAlignVertical.center,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        decoration: const InputDecoration(
                          isDense: false,
                          constraints: BoxConstraints.tightFor(height: 38),
                          prefixText: '₹ ',
                          prefixStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _slate700),
                          hintText: 'Overall Rate',
                          hintStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: _slate500),
                          contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                ],
              ),
            ],
          ),

          if (expiredCount > 0 || expiringCount > 0) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: expiredCount > 0 ? const Color(0xFFFFF1F2) : const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: expiredCount > 0 ? const Color(0xFFFECDD3) : const Color(0xFFFDE68A)),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: expiredCount > 0 ? const Color(0xFFBE123C) : const Color(0xFFB45309),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'E-Way Bill Alert: $expiredCount expired, $expiringCount expiring within 12h.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: expiredCount > 0 ? const Color(0xFFBE123C) : const Color(0xFFB45309),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),

          // Empty State or Polished Zebra-Striped Manifest Table
          if (_linkedGcs.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              decoration: BoxDecoration(
                color: _slate50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _slate200),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: _slate200),
                    ),
                    child: const Icon(Icons.local_shipping_outlined, size: 24, color: _slate500),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'No GCs added to this manifest yet',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: _slate900),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Type a GC number above and press Enter, or pick multiple unloaded GCs from godown stock.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: _slate500),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _gcScanFocusNode.requestFocus(),
                        icon: const Icon(Icons.keyboard_outlined, size: 15),
                        label: const Text('Type GC No', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _slate700,
                          backgroundColor: Colors.white,
                          side: const BorderSide(color: _slate300),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                      ElevatedButton.icon(
                        onPressed: _openPickPendingGcsDialog,
                        icon: const Icon(Icons.warehouse_outlined, size: 15),
                        label: const Text('Pick Pending GCs from Godown', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _emerald600,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            )
          else if (MediaQuery.of(context).size.width < 750)
            Column(
              children: _linkedGcs.asMap().entries.map((entry) {
                final idx = entry.key;
                final row = entry.value;
                final gc = row.gc;
                final qty = gc.goods.fold<int>(0, (s, item) => s + (item.articleCount ?? 0));
                final godownStr = gc.godownNames.isEmpty ? '—' : gc.godownNames.join(', ');
                final destLabel = gc.isTranshipment && (gc.transhipmentHub?.isNotEmpty == true)
                    ? '${gc.toLocation} (via ${gc.transhipmentHub})'
                    : gc.toLocation;

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: idx.isOdd ? _slate50 : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _slate200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '#${idx + 1}',
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _slate500),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            gc.gcNumber,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: _indigo700,
                              fontSize: 13.5,
                              fontFamily: 'monospace',
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: _indigo50,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              '$qty PKGS',
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _indigo700),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            gc.freightTotal > 0 ? '₹${gc.freightTotal.toStringAsFixed(0)}' : 'Fixed/TBD',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: gc.freightTotal > 0 ? _slate900 : const Color(0xFFB45309),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            icon: const Icon(Icons.delete_outline_rounded, size: 19, color: Color(0xFFE11D48)),
                            tooltip: 'Remove GC',
                            onPressed: () => _removeGc(idx),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${gc.consignorName}  →  ${gc.consigneeName}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _slate700),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: _emerald50,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              destLabel,
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: _emerald700),
                            ),
                          ),
                          if (godownStr != '—')
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: _slate100,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                godownStr,
                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: _slate700),
                              ),
                            ),
                          _buildEwbBadge(row.ewbStatus),
                        ],
                      ),
                    ],
                  ),
                );
              }).toList(),
            )
          else
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _slate200),
              ),
              clipBehavior: Clip.antiAlias,
              child: DesktopTableScroll(
                minWidth: 960,
                child: DataTable(
                    headingRowColor: const WidgetStatePropertyAll(_slate100),
                    headingRowHeight: 36,
                    dataRowMinHeight: 44,
                    dataRowMaxHeight: 58,
                    horizontalMargin: 12,
                    columnSpacing: 14,
                    columns: const [
                      DataColumn(label: Text('#', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate500))),
                      DataColumn(label: Text('GC NO', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                      DataColumn(label: Text('CONSIGNOR', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                      DataColumn(label: Text('CONSIGNEE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                      DataColumn(label: Text('TO CITY', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                      DataColumn(label: Text('GODOWN', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                      DataColumn(numeric: true, label: Text('PKGS', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                      DataColumn(label: Text('EWB STATUS', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                      DataColumn(numeric: true, label: Text('FREIGHT (₹)', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                      DataColumn(label: Text('', style: TextStyle(fontSize: 10.5))),
                    ],
                    rows: _linkedGcs.asMap().entries.map((entry) {
                      final idx = entry.key;
                      final row = entry.value;
                      final gc = row.gc;
                      final qty = gc.goods.fold<int>(0, (s, item) => s + (item.articleCount ?? 0));
                      final godownStr = gc.godownNames.isEmpty ? '—' : gc.godownNames.join(', ');
                      return DataRow(
                        color: WidgetStatePropertyAll(idx.isOdd ? _slate50 : Colors.white),
                        cells: [
                          DataCell(
                            Text(
                              '${idx + 1}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: _slate500,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          DataCell(
                            Text(
                              gc.gcNumber,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: _indigo700,
                                fontSize: 12.5,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                          DataCell(
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 185),
                              child: Text(
                                gc.consignorName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _slate900),
                              ),
                            ),
                          ),
                          DataCell(
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 185),
                              child: Text(
                                gc.consigneeName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, color: _slate700),
                              ),
                            ),
                          ),
                          DataCell(
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: _indigo50,
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(color: _indigo100),
                              ),
                              child: Text(
                                gc.toLocation.isEmpty ? '—' : gc.toLocation,
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _indigo700),
                              ),
                            ),
                          ),
                          DataCell(
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: gc.godownNames.isEmpty ? Colors.transparent : _emerald50,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                godownStr,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: gc.godownNames.isEmpty ? _slate500 : _emerald700,
                                ),
                              ),
                            ),
                          ),
                          DataCell(
                            Text(
                              '$qty',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                                color: _slate900,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          DataCell(
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _buildEwbBadge(row.ewbStatus),
                                    if ((row.ewbValidUpto ?? '').trim().isNotEmpty) ...[
                                      const SizedBox(width: 6),
                                      Text(
                                        row.ewbValidUpto!.trim(),
                                        style: const TextStyle(fontSize: 10, color: _slate500, fontWeight: FontWeight.w600),
                                      ),
                                    ],
                                  ],
                                ),
                                if ((gc.ewbNumber ?? '').trim().isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    gc.ewbNumber!
                                        .replaceAll(RegExp(r'\s+'), '')
                                        .replaceAllMapped(RegExp(r'^(\d{4})(\d{4})(\d{4})(\d{2,3})?$'), (m) => m[4] != null ? '${m[1]} ${m[2]} ${m[3]} ${m[4]}' : '${m[1]} ${m[2]} ${m[3]}'),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      fontFamily: 'monospace',
                                      color: _slate700,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          DataCell(
                            gc.freightTotal > 0
                                ? Text(
                                    '₹${gc.freightTotal.toStringAsFixed(0)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12.5,
                                      color: _slate900,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  )
                                : Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFFFBEB),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: const Color(0xFFFDE68A)),
                                    ),
                                    child: const Text(
                                      'Not Entered',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 10.5,
                                        color: Color(0xFFB45309),
                                      ),
                                    ),
                                  ),
                          ),
                          DataCell(
                            IconButton(
                              icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFE11D48)),
                              tooltip: 'Remove GC',
                              onPressed: () => _removeGc(idx),
                            ),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTotalBadge(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: _slate500)),
          Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: color)),
        ],
      ),
    );
  }
}
