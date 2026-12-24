import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/consignor.dart';
import '../models/consignee.dart';
import '../services/api_service.dart';
import '../widgets/barcode_scanner_modal.dart';
import '../models/gc.dart';
import '../models/unit_model.dart';
import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pdf/pdf.dart';
import '../services/pdf_service.dart';
import '../services/print_helper.dart';
import '../widgets/desktop_scroll_widgets.dart';
import '../widgets/city_autocomplete_field.dart';
import '../utils/fiscal_calendar.dart';

class GcEntryItemRow {
  TextEditingController articlesController = TextEditingController();
  String unitCategory = 'Cases';
  String units = 'Cases of Fireworks';
  TextEditingController hsnController = TextEditingController(text: '3604');
  TextEditingController godownController = TextEditingController();
  TextEditingController descriptionController = TextEditingController(text: 'Fireworks');

  void dispose() {
    articlesController.dispose();
    hsnController.dispose();
    godownController.dispose();
    descriptionController.dispose();
  }
}

const Color kSlate50 = Color(0xFFF8FAFC);
const Color kSlate100 = Color(0xFFF1F5F9);
const Color kSlate200 = Color(0xFFE2E8F0);
const Color kSlate300 = Color(0xFFCBD5E1);
const Color kSlate400 = Color(0xFF94A3B8);
const Color kSlate500 = Color(0xFF64748B);
const Color kSlate600 = Color(0xFF475569);
const Color kSlate700 = Color(0xFF334155);
const Color kSlate800 = Color(0xFF1E293B);

const Color kIndigo50 = Color(0xFFEEF2FF);
const Color kIndigo100 = Color(0xFFE0E7FF);
const Color kIndigo600 = Color(0xFF4F46E5);
const Color kIndigo700 = Color(0xFF4338CA);

const Color kEmerald50 = Color(0xFFECFDF5);
const Color kEmerald100 = Color(0xFFD1FAE5);
const Color kEmerald200 = Color(0xFFA7F3D0);
const Color kEmerald600 = Color(0xFF059669);
const Color kEmerald700 = Color(0xFF047857);

const Color kAmber50 = Color(0xFFFFFBEB);
const Color kAmber100 = Color(0xFFFEF3C7);
const Color kAmber500 = Color(0xFFF59E0B);
const Color kAmber600 = Color(0xFFD97706);

const Color kViolet50 = Color(0xFFF5F3FF);
const Color kViolet500 = Color(0xFF8B5CF6);
const Color kViolet600 = Color(0xFF7C3AED);

const Color kRose50 = Color(0xFFFFF1F2);
const Color kRose100 = Color(0xFFFFE4E6);
const Color kRose600 = Color(0xFFE11D48);

class GcEntryScreen extends StatefulWidget {
  final Map<String, dynamic>? initialGc;
  const GcEntryScreen({super.key, this.initialGc});

  @override
  State<GcEntryScreen> createState() => _GcEntryScreenState();
}

class _GcEntryScreenState extends State<GcEntryScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  final _formKey = GlobalKey<FormState>();
  final ScrollController _pageScrollController = ScrollController();
  
  // Drawer State
  String _searchEditGc = '';
  List<dynamic> _recentGcs = [];
  bool _isLoadingHistory = false;
  bool _showSenderPhone = false;
  bool _showReceiverPhone = false;
  bool _isTranshipment = false;

  // Mobile E2 Smart Accordion state (auto-collapses completed sections on phone)
  bool _mobExpandBooking = true;
  bool _mobExpandParties = true;
  bool _mobExpandRoute = false;

  // Core GC Details
  String _financialYear = FiscalCalendar.currentFinancialYear();
  String _companyMode = 'A'; // AP by default
  String _gcNumber = 'Loading...';
  String? _type; // Mandatory choice: 'Regular' or 'Retail' (shown as 'Own Use')
  DateTime _date = DateTime.now();
  TimeOfDay _time = TimeOfDay.now();
  String _status = 'Created';
  String? _linkedGdmNumber;
  Map<String, dynamic>? _fetchedEwbDetails;

  // Party & Invoice
  Consignor? _selectedConsignor;
  final TextEditingController _senderPhoneController = TextEditingController();
  Consignee? _selectedConsignee;
  final TextEditingController _receiverPhoneController = TextEditingController();
  final TextEditingController _ownSenderNameController = TextEditingController();
  final TextEditingController _ownSenderCityController = TextEditingController(text: 'SIVAKASI');
  final TextEditingController _ownSenderGstinController = TextEditingController();
  bool _ownSenderIsUrp = false;
  final TextEditingController _ownReceiverNameController = TextEditingController();
  final TextEditingController _ownReceiverCityController = TextEditingController();
  final TextEditingController _ownReceiverGstinController = TextEditingController();
  bool _ownReceiverHasGstin = false;
  final TextEditingController _transhipmentHubController = TextEditingController();
  final TextEditingController _transhipmentTransportController = TextEditingController();
  DateTime _invoiceDate = DateTime.now();
  final TextEditingController _invoiceNumberController = TextEditingController();
  final TextEditingController _privateMarkController = TextEditingController();
  final TextEditingController _invoiceValueController = TextEditingController();
  final TextEditingController _ewbNumberController = TextEditingController();
  final TextEditingController _remarksController = TextEditingController();

  // Goods Details: 2-Tier Unit Hierarchy
  final List<GcEntryItemRow> _itemRows = [GcEntryItemRow()];
  Map<String, List<UnitModel>> _unitHierarchy = {
    'Cases': [
      UnitModel(id: 1, category: 'Cases', description: 'Cases of Fireworks', code: 'C/S', color: 'emerald', hsn: '3604', goodsDesc: 'Fireworks'),
      UnitModel(id: 2, category: 'Cases', description: 'Cases of Matches', code: 'C/S', color: 'emerald', hsn: '3605', goodsDesc: 'Safety Matches'),
    ],
    'Boxes': [
      UnitModel(id: 3, category: 'Boxes', description: 'Boxes of Fireworks', code: 'BOX', color: 'blue', hsn: '3604', goodsDesc: 'Fireworks'),
      UnitModel(id: 4, category: 'Boxes', description: 'Boxes of Matches', code: 'BOX', color: 'blue', hsn: '3605', goodsDesc: 'Safety Matches'),
      UnitModel(id: 5, category: 'Boxes', description: 'Boxes of Printing Materials', code: 'BOX', color: 'blue', hsn: '4911', goodsDesc: 'Printed Materials'),
    ],
    'Bundles': [
      UnitModel(id: 6, category: 'Bundles', description: 'Bundles of Printed Sheets', code: 'BDL', color: 'amber', hsn: '4911', goodsDesc: 'Paper / Printed Materials'),
      UnitModel(id: 7, category: 'Bundles', description: 'Bundles of Cartons', code: 'BDL', color: 'amber', hsn: '4819', goodsDesc: 'Empty Cartons'),
    ],
    'Bags': [
      UnitModel(id: 8, category: 'Bags', description: 'Bags of Chemicals', code: 'BAG', color: 'rose', hsn: '2800', goodsDesc: 'Industrial Chemicals'),
    ],
    'Cartons': [
      UnitModel(id: 9, category: 'Cartons', description: 'Cartons of Goods', code: 'CTN', color: 'slate', hsn: '3604', goodsDesc: 'General Merchandise'),
    ],
    'Drums': [
      UnitModel(id: 10, category: 'Drums', description: 'Drums of Raw Materials', code: 'DRM', color: 'indigo', hsn: '2800', goodsDesc: 'Liquid Chemicals'),
    ],
    'Other': [
      UnitModel(id: 11, category: 'Other', description: 'Loose / Misc Items', code: 'OTH', color: 'slate', hsn: '9999', goodsDesc: 'Sundry Goods'),
    ],
  };

  // Freight Details
  String _freightFixed = 'Yes';
  String _freightType = 'To Pay';
  final TextEditingController _freightController = TextEditingController();
  final TextEditingController _advancePaidController = TextEditingController();

  List<Consignor> _consignors = [];
  List<Consignee> _consignees = [];
  List<String> _godownNames = [];
  String _defaultGodown = '';
  bool _splitGodowns = false;

  bool _isLoadingMasters = true;
  bool _isSubmitting = false;
  bool _isReassigning = false;
  int? _editingGcId;
  int _partyAutocompleteEpoch = 0;
  String _draftStatus = '';
  Map<String, dynamic>? _pendingRegularDraft;
  Map<String, dynamic>? _pendingOwnUseDraft;
  Timer? _autoSaveTimer;

  String _formatDate(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  @override
  void initState() {
    super.initState();
    _fetchMasterData();
    if (widget.initialGc != null) {
      _loadInitialGc(widget.initialGc!);
    } else {
      _loadDraft().then((_) => _fetchNextGcNumber());
      _autoSaveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _saveDraft());
    }
  }

  void _loadInitialGc(Map<String, dynamic> gc) {
    setState(() {
      _editingGcId = gc['id'] is int ? gc['id'] : int.tryParse(gc['id']?.toString() ?? '');
      _financialYear = gc['financialYear'] ?? FiscalCalendar.financialYearForDate(
        gc['date'] != null ? (DateTime.tryParse(gc['date']) ?? DateTime.now()) : DateTime.now(),
      );
      final rawGcNo = (gc['gcNumber'] ?? '').toString();
      if (rawGcNo.startsWith('BELL-')) {
        _companyMode = 'B';
        _gcNumber = rawGcNo.substring(5);
      } else if (rawGcNo.startsWith('AP-')) {
        _companyMode = 'A';
        _gcNumber = rawGcNo.substring(3);
      } else {
        _gcNumber = rawGcNo;
      }
      _type = gc['type'] ?? 'Regular';
      if (gc['date'] != null) _date = DateTime.tryParse(gc['date']) ?? DateTime.now();
      if (gc['time'] != null) {
        final parts = gc['time'].toString().split(':');
        if (parts.length == 2) _time = TimeOfDay(hour: int.tryParse(parts[0]) ?? 0, minute: int.tryParse(parts[1]) ?? 0);
      }
      _status = gc['status'] ?? 'Created';
      _ewbNumberController.text = gc['ewbNumber'] ?? '';
      
      if (gc['consignorId'] != null) {
        final cnorName = gc['consignor']?['name'] ?? gc['consignorName'] ?? '';
        _selectedConsignor = _consignors.cast<Consignor?>().firstWhere(
              (c) => c?.id == gc['consignorId'],
              orElse: () => Consignor(
                id: gc['consignorId'],
                name: cnorName.toString(),
                address: gc['consignor']?['address']?.toString(),
                gstin: gc['consignor']?['gstin']?.toString(),
                phone: gc['consignor']?['phone']?.toString(),
              ),
            );
      }
      _senderPhoneController.text = gc['senderContactPhone'] ?? '';
      _showSenderPhone = _senderPhoneController.text.trim().isNotEmpty;
      _ownSenderNameController.text = (gc['senderDisplayName'] ?? gc['consignor']?['name'] ?? gc['consignorName'] ?? '').toString();
      _ownSenderCityController.text = (gc['senderCity'] ?? gc['consignor']?['city'] ?? 'SIVAKASI').toString();
      final initCnorGstin = (gc['consignor']?['gstin'] ?? gc['consignorGstin'] ?? '').toString().trim().toUpperCase();
      _ownSenderGstinController.text = (initCnorGstin == 'URP') ? '' : initCnorGstin;
      _ownSenderIsUrp = _ownSenderGstinController.text.isEmpty;
      
      if (gc['consigneeId'] != null) {
        final cneeName = gc['consignee']?['name'] ?? gc['consigneeName'] ?? '';
        _selectedConsignee = _consignees.cast<Consignee?>().firstWhere(
              (c) => c?.id == gc['consigneeId'],
              orElse: () => Consignee(
                id: gc['consigneeId'],
                name: cneeName.toString(),
                address: gc['consignee']?['address']?.toString(),
                gstin: gc['consignee']?['gstin']?.toString(),
                phone: gc['consignee']?['phone']?.toString(),
              ),
            );
      }
      _receiverPhoneController.text = gc['receiverContactPhone'] ?? '';
      _showReceiverPhone = _receiverPhoneController.text.trim().isNotEmpty;
      _ownReceiverNameController.text = (gc['receiverDisplayName'] ?? gc['consignee']?['name'] ?? gc['consigneeName'] ?? '').toString();
      _ownReceiverCityController.text = (gc['receiverCity'] ?? gc['consignee']?['city'] ?? '').toString();
      final initCneeGstin = (gc['consignee']?['gstin'] ?? gc['consigneeGstin'] ?? '').toString().trim().toUpperCase();
      _ownReceiverGstinController.text = (initCneeGstin == 'URP') ? '' : initCneeGstin;
      _ownReceiverHasGstin = _ownReceiverGstinController.text.isNotEmpty;
      _isTranshipment = gc['isTranshipment'] == true;
      _transhipmentHubController.text = (gc['transhipmentHub'] ?? '').toString();
      _transhipmentTransportController.text = (gc['transhipmentTransport'] ?? '').toString();
      _partyAutocompleteEpoch++;

      if (gc['invoiceDate'] != null) _invoiceDate = DateTime.tryParse(gc['invoiceDate']) ?? DateTime.now();
      _invoiceNumberController.text = gc['invoiceNumber'] ?? '';
      _privateMarkController.text = gc['privateMark'] ?? '';
      _invoiceValueController.text = gc['invoiceValue']?.toString() ?? '';

      _freightFixed = gc['freightFixed'] ?? 'Yes';
      _freightType = gc['freightType'] ?? 'To Pay';
      _freightController.text = (_freightFixed == 'No' ? gc['freightRate'] : gc['freightTotal'])?.toString() ?? gc['freightTotal']?.toString() ?? '';
      _advancePaidController.text = gc['advancePaid']?.toString() ?? '';
      _remarksController.text = gc['freightNote']?.toString() ?? '';
      
      _linkedGdmNumber = gc['gdm']?['gdmNumber'] ?? gc['gdmNumber'];

      // Goods
      final goods = gc['goods'] as List<dynamic>?;
      final headerGodown = (gc['godown'] ?? '').toString().trim();
      if (headerGodown.isNotEmpty && !headerGodown.contains(',')) {
        _defaultGodown = headerGodown;
        _splitGodowns = false;
        _mobExpandBooking = false;
      } else if (headerGodown.contains(',')) {
        _defaultGodown = headerGodown.split(',').first.trim();
        _splitGodowns = true;
        _mobExpandBooking = false;
      }
      _mobExpandParties = false;
      if (goods != null && goods.isNotEmpty) {
        for (final r in _itemRows) {
          r.dispose();
        }
        _itemRows.clear();
        for (var item in goods) {
          final row = GcEntryItemRow();
          row.articlesController.text = item['articles']?.toString() ?? item['articleCount']?.toString() ?? '';
          final rawUnit = item['units']?.toString() ?? 'Cases of Fireworks';
          String cat = item['unitCategory']?.toString() ?? 'Cases';
          if (item['unitCategory'] == null) {
            for (var entry in _unitHierarchy.entries) {
              if (entry.value.any((u) => u.description.toLowerCase() == rawUnit.toLowerCase())) {
                cat = entry.key;
                break;
              }
            }
          }
          row.unitCategory = cat;
          row.units = rawUnit;
          row.hsnController.text = item['hsn'] ?? '';
          row.godownController.text = (item['godown'] ?? '').toString().trim().isNotEmpty
              ? item['godown'].toString().trim()
              : _defaultGodown;
          row.descriptionController.text = item['description'] ?? '';
          _itemRows.add(row);
        }
      }
    });
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    _invoiceNumberController.dispose();
    _privateMarkController.dispose();
    _invoiceValueController.dispose();
    _freightController.dispose();
    _advancePaidController.dispose();
    _senderPhoneController.dispose();
    _receiverPhoneController.dispose();
    _ownSenderNameController.dispose();
    _ownSenderCityController.dispose();
    _ownSenderGstinController.dispose();
    _ownReceiverNameController.dispose();
    _ownReceiverCityController.dispose();
    _ownReceiverGstinController.dispose();
    _transhipmentHubController.dispose();
    _transhipmentTransportController.dispose();
    _ewbNumberController.dispose();
    _remarksController.dispose();
    for (var row in _itemRows) {
      row.dispose();
    }
    super.dispose();
  }

  bool get _isEditing => _editingGcId != null || widget.initialGc != null;

  String _draftKeyForType(String type) {
    final slot = type == 'Retail' ? 'ownUse' : 'regular';
    return 'gcDraft_${slot}_${ApiService.activeBranch}';
  }

  bool _draftHasMeaningfulInput(Map<String, dynamic> draft) {
    return draft['consignorId'] != null ||
        draft['consigneeId'] != null ||
        (draft['ownSenderName'] ?? '').toString().trim().isNotEmpty ||
        (draft['ownReceiverName'] ?? '').toString().trim().isNotEmpty ||
        (draft['ewbNumber'] ?? '').toString().trim().isNotEmpty ||
        (draft['invoiceNumber'] ?? '').toString().trim().isNotEmpty;
  }

  Future<void> _saveDraft() async {
    if (_isEditing || _type == null) return;
    final hasMeaningfulInput = _selectedConsignor != null ||
        _selectedConsignee != null ||
        _ownSenderNameController.text.trim().isNotEmpty ||
        _ownReceiverNameController.text.trim().isNotEmpty ||
        _ewbNumberController.text.trim().isNotEmpty ||
        _invoiceNumberController.text.trim().isNotEmpty;
    if (!hasMeaningfulInput) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final draft = {
        'companyMode': _companyMode,
        'type': _type,
        'defaultGodown': _defaultGodown,
        'ewbNumber': _ewbNumberController.text,
        'ewbDetectedCompany': (_fetchedEwbDetails?['detectedCompany'] ?? _fetchedEwbDetails?['company'])?.toString(),
        'invoiceNumber': _invoiceNumberController.text,
        'privateMark': _privateMarkController.text,
        'invoiceValue': _invoiceValueController.text,
        'freightAmount': _freightController.text,
        'advancePaid': _advancePaidController.text,
        'remarks': _remarksController.text,
        'senderPhone': _senderPhoneController.text,
        'receiverPhone': _receiverPhoneController.text,
        'ownSenderName': _ownSenderNameController.text,
        'ownSenderCity': _ownSenderCityController.text,
        'ownSenderGstin': _ownSenderGstinController.text,
        'ownSenderIsUrp': _ownSenderIsUrp,
        'ownReceiverName': _ownReceiverNameController.text,
        'ownReceiverCity': _ownReceiverCityController.text,
        'ownReceiverGstin': _ownReceiverGstinController.text,
        'ownReceiverHasGstin': _ownReceiverHasGstin,
        'isTranshipment': _isTranshipment,
        'transhipmentHub': _transhipmentHubController.text,
        'transhipmentTransport': _transhipmentTransportController.text,
        'freightType': _freightType,
        'freightFixed': _freightFixed,
        'consignorId': _selectedConsignor?.id,
        'consignorName': _selectedConsignor?.name,
        'consigneeId': _selectedConsignee?.id,
        'consigneeName': _selectedConsignee?.name,
        'goods': _itemRows.map((r) => {
          'articles': r.articlesController.text,
          'unitCategory': r.unitCategory,
          'units': r.units,
          'hsn': r.hsnController.text,
          'godown': r.godownController.text,
          'description': r.descriptionController.text,
        }).toList(),
      };
      await prefs.setString(_draftKeyForType(_type!), jsonEncode(draft));
      if (mounted) {
        setState(() {
          _draftStatus = 'Draft saved ${TimeOfDay.now().format(context)}';
        });
      }
    } catch (e) {
      print('Draft save error: $e');
    }
  }

  Future<Map<String, dynamic>?> _readDraftSlot(SharedPreferences prefs, String type) async {
    final key = _draftKeyForType(type);
    final draftStr = prefs.getString(key);
    if (draftStr == null) return null;
    final draft = Map<String, dynamic>.from(jsonDecode(draftStr) as Map);
    if (!_draftHasMeaningfulInput(draft)) {
      await prefs.remove(key);
      return null;
    }
    return draft;
  }

  Future<void> _loadDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final regDraft = await _readDraftSlot(prefs, 'Regular');
      final ownDraft = await _readDraftSlot(prefs, 'Retail');
      if (mounted) {
        setState(() {
          _pendingRegularDraft = regDraft;
          _pendingOwnUseDraft = ownDraft;
        });
      }
    } catch (e) {
      print('Draft load error: $e');
    }
  }

  Future<void> _discardPendingDraft(String type) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_draftKeyForType(type));
    if (mounted) {
      setState(() {
        if (type == 'Retail') {
          _pendingOwnUseDraft = null;
        } else {
          _pendingRegularDraft = null;
        }
        _draftStatus = '';
      });
    }
  }

  void _applyPendingDraft(String type) {
    final draft = type == 'Retail' ? _pendingOwnUseDraft : _pendingRegularDraft;
    if (draft == null) return;
    final int? cnorId = draft['consignorId'] is int ? draft['consignorId'] as int : int.tryParse(draft['consignorId']?.toString() ?? '');
    final int? cneeId = draft['consigneeId'] is int ? draft['consigneeId'] as int : int.tryParse(draft['consigneeId']?.toString() ?? '');
    setState(() {
      if (type == 'Retail') {
        _pendingOwnUseDraft = null;
      } else {
        _pendingRegularDraft = null;
      }
      _companyMode = draft['companyMode'] ?? (type == 'Retail' ? 'B' : 'A');
      _type = type;
      _defaultGodown = (draft['defaultGodown'] ?? '').toString();
      _ewbNumberController.text = draft['ewbNumber'] ?? '';
      final savedEwbComp = draft['ewbDetectedCompany']?.toString();
      if (savedEwbComp != null && savedEwbComp.isNotEmpty && _ewbNumberController.text.trim().isNotEmpty) {
        _fetchedEwbDetails = {
          'detectedCompany': savedEwbComp,
          'ewayBillNo': _ewbNumberController.text.trim(),
        };
      }
      _invoiceNumberController.text = draft['invoiceNumber'] ?? '';
      _privateMarkController.text = draft['privateMark'] ?? '';
      _invoiceValueController.text = draft['invoiceValue'] ?? '';
      _freightController.text = draft['freightAmount'] ?? '';
      _advancePaidController.text = draft['advancePaid'] ?? '';
      _remarksController.text = draft['remarks'] ?? '';
      _senderPhoneController.text = draft['senderPhone'] ?? '';
      _receiverPhoneController.text = draft['receiverPhone'] ?? '';
      _showSenderPhone = type == 'Retail' || _senderPhoneController.text.trim().isNotEmpty;
      _showReceiverPhone = type == 'Retail' || _receiverPhoneController.text.trim().isNotEmpty;
      _ownSenderNameController.text = draft['ownSenderName'] ?? '';
      if ((draft['ownSenderCity'] ?? '').toString().trim().isNotEmpty) {
        _ownSenderCityController.text = draft['ownSenderCity'].toString();
      }
      _ownSenderGstinController.text = draft['ownSenderGstin'] ?? '';
      _ownSenderIsUrp = draft['ownSenderIsUrp'] == true;
      _ownReceiverNameController.text = draft['ownReceiverName'] ?? '';
      _ownReceiverCityController.text = draft['ownReceiverCity'] ?? '';
      _ownReceiverGstinController.text = draft['ownReceiverGstin'] ?? '';
      _ownReceiverHasGstin = draft['ownReceiverHasGstin'] == true;
      _isTranshipment = draft['isTranshipment'] == true;
      _transhipmentHubController.text = (draft['transhipmentHub'] ?? '').toString();
      _transhipmentTransportController.text = (draft['transhipmentTransport'] ?? '').toString();
      _freightType = draft['freightType'] ?? 'To Pay';
      _freightFixed = draft['freightFixed'] ?? 'Yes';

      if (cnorId != null) {
        _selectedConsignor = _consignors.cast<Consignor?>().firstWhere(
              (c) => c?.id == cnorId,
              orElse: () => Consignor(
                id: cnorId,
                name: (draft['consignorName'] ?? '').toString(),
              ),
            );
      }
      if (cneeId != null) {
        _selectedConsignee = _consignees.cast<Consignee?>().firstWhere(
              (c) => c?.id == cneeId,
              orElse: () => Consignee(
                id: cneeId,
                name: (draft['consigneeName'] ?? '').toString(),
              ),
            );
      }
      _partyAutocompleteEpoch++;

      if (draft['goods'] != null && (draft['goods'] as List).isNotEmpty) {
        for (final r in _itemRows) {
          r.dispose();
        }
        _itemRows.clear();
        for (var g in (draft['goods'] as List)) {
          final row = GcEntryItemRow();
          row.articlesController.text = g['articles'] ?? '10';
          final rawUnit = g['units']?.toString() ?? 'Cases of Fireworks';
          String cat = g['unitCategory']?.toString() ?? 'Cases';
          if (g['unitCategory'] == null) {
            for (var entry in _unitHierarchy.entries) {
              if (entry.value.any((u) => u.description.toLowerCase() == rawUnit.toLowerCase())) {
                cat = entry.key;
                break;
              }
            }
          }
          row.unitCategory = cat;
          row.units = rawUnit;
          row.hsnController.text = g['hsn'] ?? '';
          row.godownController.text = (g['godown'] ?? _defaultGodown).toString();
          row.descriptionController.text = g['description'] ?? '';
          _itemRows.add(row);
        }
      }
      _draftStatus = 'Draft restored';
    });
    _fetchNextGcNumber();
  }

  Future<void> _fetchNextGcNumber() async {
    try {
      final num = await ApiService.getNextGcNumber(mode: _companyMode, financialYear: _financialYear);
      if (mounted) setState(() => _gcNumber = num);
    } catch (e) {
      if (mounted) {
        setState(() => _gcNumber = 'ERROR');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not fetch next GC number: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _fetchMasterData() async {
    try {
      final results = await Future.wait([
        ApiService.getConsignors().catchError((_) => <Consignor>[]),
        ApiService.getConsignees().catchError((_) => <Consignee>[]),
        ApiService.getUnits().catchError((_) => <UnitModel>[]),
        ApiService.getGodowns().catchError((_) => <dynamic>[]),
      ]);

      if (mounted) {
        setState(() {
          _consignors = results[0] as List<Consignor>;
          _consignees = results[1] as List<Consignee>;
          if (_selectedConsignor != null) {
            final fullCnor = _consignors.cast<Consignor?>().firstWhere(
                  (c) => c?.id == _selectedConsignor!.id,
                  orElse: () => null,
                );
            if (fullCnor != null) _selectedConsignor = fullCnor;
          }
          if (_selectedConsignee != null) {
            final fullCnee = _consignees.cast<Consignee?>().firstWhere(
                  (c) => c?.id == _selectedConsignee!.id,
                  orElse: () => null,
                );
            if (fullCnee != null) _selectedConsignee = fullCnee;
          }
          final unitsList = results[2] as List<UnitModel>;
          if (unitsList.isNotEmpty) {
            final Map<String, List<UnitModel>> hierarchy = {};
            for (var u in unitsList) {
              hierarchy.putIfAbsent(u.category, () => []).add(u);
            }
            _unitHierarchy = hierarchy;
          }
          final godownsRaw = results[3];
          _godownNames = godownsRaw
              .map((g) => (g['name'] ?? '').toString().trim())
              .where((name) => name.isNotEmpty)
              .toSet()
              .toList();
          // New GCs intentionally start with no godown selected so clerks consciously pick 1-8 or FACTORY.
          _isLoadingMasters = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingMasters = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load masters: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  GcEntryItemRow _createDefaultRow() {
    final row = GcEntryItemRow();
    final defaultCategory = _unitHierarchy.containsKey('Cases')
        ? 'Cases'
        : (_unitHierarchy.keys.isNotEmpty ? _unitHierarchy.keys.first : 'Cases');
    final defaultUnits = _unitHierarchy[defaultCategory]?.isNotEmpty == true
        ? _unitHierarchy[defaultCategory]!.first
        : null;
    row.unitCategory = defaultCategory;
    row.units = defaultUnits?.description ?? 'Cases of Fireworks';
    row.hsnController.text = defaultUnits?.hsn ?? '3604';
    row.godownController.text = _defaultGodown;
    row.descriptionController.text = defaultUnits?.goodsDesc ?? 'Fireworks';
    return row;
  }

  void _addItemRow() {
    setState(() {
      final row = _createDefaultRow();
      row.articlesController.text = '';
      _itemRows.add(row);
    });
  }

  void _removeItemRow(int index) {
    if (_itemRows.length > 1) {
      setState(() {
        final removed = _itemRows.removeAt(index);
        removed.dispose();
      });
    }
  }

  int get _calculatedTotalArticles {
    int count = 0;
    for (var row in _itemRows) {
      count += int.tryParse(row.articlesController.text) ?? 0;
    }
    return count;
  }

  Future<void> _fetchEwbDetails() async {
    final ewb = _ewbNumberController.text.replaceAll(RegExp(r'\s+'), '').trim();
    if (ewb.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter E-Way Bill Number first')));
      return;
    }
    _ewbNumberController.text = ewb;

    try {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Fetching EWB $ewb...')));
      
      final data = await ApiService.fetchEWayBill(
        ewb,
        company: _companyMode == 'B' ? 'BELL' : 'AP',
      );
      
      setState(() {
        _fetchedEwbDetails = data;
      });

      final detectedCompany = data['detectedCompany'];
      if (!_isEditing && detectedCompany != null && detectedCompany != _companyMode) {
        setState(() {
          _companyMode = detectedCompany;
        });
        await _fetchNextGcNumber();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Switched to ${detectedCompany == 'A' ? 'AP' : 'BELL'} based on E-Way Bill.')));
      } else if (_isEditing && detectedCompany != null && detectedCompany != _companyMode) {
        final ewbComp = detectedCompany == 'A' ? 'AP' : 'BELL';
        final gcComp = _companyMode == 'A' ? 'AP' : 'BELL';
        if (mounted) {
          _showEwbCompanyMismatchDialog(ewbCompany: ewbComp, targetCompany: gcComp);
        }
      }
      
      final fromGstin = data['fromGstin']?.toString().toUpperCase() ?? '';
      final fromName = data['fromTrdName']?.toString().toUpperCase() ?? '';
      
      final toGstin = data['toGstin']?.toString().toUpperCase() ?? '';
      final toName = data['toTrdName']?.toString().toUpperCase() ?? '';
      
      final normalizedFromName = fromName.replaceAll(RegExp(r'\s+'), ' ').trim();
      final normalizedToName = toName.replaceAll(RegExp(r'\s+'), ' ').trim();

      Consignor? matchedCnor;
      try {
        matchedCnor = _consignors.firstWhere((c) =>
          (fromGstin.isNotEmpty && c.gstin?.trim().toUpperCase() == fromGstin) ||
          (normalizedFromName.isNotEmpty && c.name.replaceAll(RegExp(r'\s+'), ' ').trim().toUpperCase() == normalizedFromName)
        );
      } catch (_) {
        if (normalizedFromName.isNotEmpty) {
           try {
             // EWB_LITE auto-creation
             final newCnor = await ApiService.saveConsignor({
               'name': normalizedFromName,
               'gstin': fromGstin,
               'address': [data['fromAddr1'], data['fromAddr2']].where((e) => e != null && e.toString().isNotEmpty).join(', '),
               'city': data['fromPlace'] ?? data['fromAddr2'] ?? '',
               'state': data['fromStateCode']?.toString() ?? '',
               'pincode': data['fromPincode']?.toString() ?? '',
               'migrationType': 'EWB_LITE'
             });
             _consignors.add(newCnor);
             matchedCnor = newCnor;
           } catch (e) {
             print('Auto-create consignor failed: $e');
           }
        }
      }
      
      Consignee? matchedCnee;
      try {
        matchedCnee = _consignees.firstWhere((c) =>
          (toGstin.isNotEmpty && c.gstin?.trim().toUpperCase() == toGstin) ||
          (normalizedToName.isNotEmpty && c.name.replaceAll(RegExp(r'\s+'), ' ').trim().toUpperCase() == normalizedToName)
        );
      } catch (_) {
        if (normalizedToName.isNotEmpty) {
           try {
             final newCnee = await ApiService.saveConsignee({
               'name': normalizedToName,
               'gstin': toGstin,
               'address': [data['toAddr1'], data['toAddr2']].where((e) => e != null && e.toString().isNotEmpty).join(', '),
               'city': data['toPlace'] ?? data['toAddr2'] ?? '',
               'state': data['toStateCode']?.toString() ?? '',
               'pincode': data['toPincode']?.toString() ?? '',
               'migrationType': 'EWB_LITE'
             });
             _consignees.add(newCnee);
             matchedCnee = newCnee;
           } catch (e) {
             print('Auto-create consignee failed: $e');
           }
        }
      }

      setState(() {
        final fetchedDocNo = (data['docNo'] ?? data['documentNo'] ?? '').toString().trim();
        if (fetchedDocNo.isNotEmpty) {
          _invoiceNumberController.text = fetchedDocNo;
        }
        final fetchedVal = data['totInvValue']?.toString().trim() ?? '';
        if (fetchedVal.isNotEmpty) {
          _invoiceValueController.text = fetchedVal;
        }
        _privateMarkController.text = ewb; // Legacy: privateMark gets clean EWB

        // Parse date
        final rawDate = (data['docDate'] ?? data['documentDate'])?.toString().trim();
        if (rawDate != null && rawDate.isNotEmpty) {
          if (rawDate.contains('/')) {
            final parts = rawDate.split('/');
            if (parts.length == 3) {
              _invoiceDate = DateTime.tryParse('${parts[2]}-${parts[1]}-${parts[0]}') ?? _invoiceDate;
            }
          } else if (rawDate.contains('-') && rawDate.split('-')[0].length == 2) {
            final parts = rawDate.split('-');
            _invoiceDate = DateTime.tryParse('${parts[2]}-${parts[1]}-${parts[0]}') ?? _invoiceDate;
          } else {
            _invoiceDate = DateTime.tryParse(rawDate) ?? _invoiceDate;
          }
        }
        
        _selectedConsignor = matchedCnor;
        _selectedConsignee = matchedCnee;
        _partyAutocompleteEpoch++;

        // Mobile E2 Smart Accordion: auto-collapse completed sections after EWB fetch
        if (_defaultGodown.trim().isNotEmpty) _mobExpandBooking = false;
        if (matchedCnor != null && matchedCnee != null) {
          _mobExpandParties = false;
          _mobExpandRoute = false;
        }

        // Keep Goods rows untouched (matching React ERP): EWB itemList contains raw invoice
        // product lines (PCS/PKT) rather than physical transport parcels (Cases of Fireworks).
      });
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('E-Way Bill Details applied!'), backgroundColor: Colors.green));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to fetch EWB: $e'), backgroundColor: Colors.red));
      }
    }
  }

  void _showEwbCompanyMismatchDialog({
    required String ewbCompany,
    required String targetCompany,
  }) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.orange.shade700, size: 22),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'E-Way Bill Company Mismatch',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'This E-Way Bill belongs to $ewbCompany, not $targetCompany. Click Reassign to $targetCompany first or stay on $ewbCompany.',
              style: const TextStyle(fontSize: 13.5, height: 1.45, color: Color(0xFF1E293B)),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Text(
                'Reassign to $targetCompany updates the transporter officially on the NIC portal so CEWB verification succeeds.',
                style: const TextStyle(fontSize: 11.5, color: Color(0xFF92400E), fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Stay on $ewbCompany', style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.swap_horiz_rounded, size: 17),
            label: Text('Reassign to $targetCompany', style: const TextStyle(fontWeight: FontWeight.w800)),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFD97706),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              _handleReassignTransporter();
            },
          ),
        ],
      ),
    );
  }

  Future<void> _handleReassignTransporter() async {
    if (_fetchedEwbDetails == null) return;
    
    final currentCompany = (_fetchedEwbDetails!['detectedCompany'] ?? _fetchedEwbDetails!['company'] ?? _companyMode).toString();
    final isCurrentBell = currentCompany == 'B' || currentCompany == 'BELL';
    final targetCompany = isCurrentBell ? 'A' : 'B';
    final targetCompanyStr = targetCompany == 'A' ? 'AP' : 'BELL';
    final currentCompanyStr = isCurrentBell ? 'BELL' : 'AP';

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reassign Transporter'),
        content: Text('Are you sure you want to officially reassign this E-Way Bill from $currentCompanyStr to $targetCompanyStr?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true), 
            style: ElevatedButton.styleFrom(backgroundColor: Colors.amber, foregroundColor: Colors.black),
            child: const Text('Yes, Reassign')
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      setState(() => _isReassigning = true);
      await ApiService.reassignTransporter(
        _fetchedEwbDetails!['ewbNo'] ?? _ewbNumberController.text, 
        currentCompanyStr, 
        targetCompanyStr
      );
      
      setState(() {
        _fetchedEwbDetails!['detectedCompany'] = targetCompany;
        _fetchedEwbDetails!['reassignedTo'] = targetCompanyStr;
        if (_fetchedEwbDetails!['rawData'] is Map) {
          (_fetchedEwbDetails!['rawData'] as Map)['reassignedTo'] = targetCompanyStr;
        }
        _companyMode = targetCompany;
      });
      await _fetchNextGcNumber();
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Successfully reassigned E-Way Bill to $targetCompanyStr!'), backgroundColor: Colors.green));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to reassign: $e'), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _isReassigning = false);
    }
  }

  double get _calculatedTotalFreight {
    double rate = double.tryParse(_freightController.text) ?? 0;
    if (_freightFixed == 'No') {
      return _calculatedTotalArticles * rate;
    }
    return rate;
  }

  double get _calculatedBalance {
    final adv = double.tryParse(_advancePaidController.text) ?? 0;
    return max(0, _calculatedTotalFreight - adv);
  }

  bool get _showRateBox => !(_freightFixed == 'Yes' && _freightType == 'To Pay');
  bool get _showTotalAdvBalBox => _freightFixed == 'No';

  String get _freightLabel => _freightFixed == 'Yes' ? 'Freight Amount' : 'Freight Rate';

  int get _tallyTotal => _itemRows.fold(0, (sum, row) => sum + (int.tryParse(row.articlesController.text) ?? 0));
  int get _tallyBoxes => _itemRows.where((r) {
    final cat = r.unitCategory.toLowerCase();
    return cat == 'cases' || cat == 'boxes' || cat == 'cartons';
  }).fold(0, (sum, row) => sum + (int.tryParse(row.articlesController.text) ?? 0));
  int get _tallyBundles => _itemRows.where((r) {
    final cat = r.unitCategory.toLowerCase();
    return cat == 'bundles';
  }).fold(0, (sum, row) => sum + (int.tryParse(row.articlesController.text) ?? 0));
  int get _tallyBags => _itemRows.where((r) {
    final cat = r.unitCategory.toLowerCase();
    return cat == 'bags';
  }).fold(0, (sum, row) => sum + (int.tryParse(row.articlesController.text) ?? 0));

  String get _freightNote {
    if (_freightFixed == 'Yes' && _freightType == 'To Pay') {
      return "To Pay + Fixed: no freight details needed in GC. Freight will be handled in Freight Entry.";
    } else if (_freightFixed == 'Yes' && _freightType == 'Paid') {
      return "Paid + Fixed: freight amount is optional in GC. If entered, Freight Entry will pull it.";
    } else {
      return "Freight Fixed No: enter freight rate. Total = Total Goods × Freight. Advance and balance are calculated.";
    }
  }

  Future<void> _loadRecentGcs() async {
    setState(() => _isLoadingHistory = true);
    try {
      final res = await ApiService.getGcsRaw(limit: 10);
      setState(() => _recentGcs = res);
    } catch (e) {
      print('Failed to load recent GCs: $e');
    } finally {
      setState(() => _isLoadingHistory = false);
    }
  }

  Future<void> _loadGcForEdit(String searchTerm) async {
    final rawInput = searchTerm.trim();
    if (rawInput.isEmpty) return;

    final isDigitsOnly = RegExp(r'^\d+$').hasMatch(rawInput);
    final primaryPrefix = _companyMode == 'A' ? 'AP' : 'BELL';
    final altPrefix = _companyMode == 'A' ? 'BELL' : 'AP';
    final primaryTerm = isDigitsOnly ? '$primaryPrefix-$rawInput' : rawInput;

    try {
      setState(() => _isLoadingHistory = true);
      Map<String, dynamic> gcRaw;
      try {
        gcRaw = await ApiService.fetchGcRaw(primaryTerm);
      } catch (_) {
        if (!isDigitsOnly) rethrow;
        gcRaw = await ApiService.fetchGcRaw('$altPrefix-$rawInput');
      }
      _loadInitialGc(gcRaw);
      _scaffoldKey.currentState?.closeEndDrawer();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Loaded ${gcRaw['gcNumber']} for editing.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('GC Not Found: $primaryTerm'), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _isLoadingHistory = false);
    }
  }

  Future<void> _saveGC() async {
    if (!_formKey.currentState!.validate()) return;
    if (_gcNumber.trim().isEmpty || _gcNumber == 'ERROR' || _gcNumber == '...' || _gcNumber == 'Loading...') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('GC Number is still loading. Please wait a second and try again.'), backgroundColor: Colors.red),
      );
      return;
    }
    if (_type == null || _type!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select Regular GC or Own Use before saving.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    if (_type == 'Retail') {
      if (_ownSenderNameController.text.trim().isEmpty ||
          _ownReceiverNameController.text.trim().isEmpty ||
          _ownReceiverCityController.text.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please enter Sender Name, Receiver Name, and Receiver City.'),
            backgroundColor: Colors.orange,
          ),
        );
        return;
      }
      if (!_ownSenderIsUrp) {
        final sGstin = _ownSenderGstinController.text.trim().toUpperCase();
        if (sGstin.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Please enter Sender GSTIN or tick URP.'),
              backgroundColor: Colors.orange,
            ),
          );
          return;
        }
        if (!_isValidGstinChecksum(sGstin)) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Please enter a valid 15-character Sender GSTIN.'),
              backgroundColor: Colors.red,
            ),
          );
          return;
        }
      }
      if (_ownReceiverHasGstin) {
        final rGstin = _ownReceiverGstinController.text.trim().toUpperCase();
        if (rGstin.isEmpty || !_isValidGstinChecksum(rGstin)) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Please enter a valid 15-character Receiver GSTIN (or untick GSTIN).'),
              backgroundColor: Colors.red,
            ),
          );
          return;
        }
      }
    } else if (_selectedConsignor == null || _selectedConsignee == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select Consignor and Consignee'), backgroundColor: Colors.orange),
      );
      return;
    }
    final hasMissingGodown = _itemRows.any((r) => r.godownController.text.trim().isEmpty);
    if (hasMissingGodown) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a Godown (1-8 or FACTORY) for all goods items.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final goods = _itemRows.map((row) {
        return {
          'articles': int.tryParse(row.articlesController.text) ?? 1,
          'units': row.units,
          'hsn': row.hsnController.text,
          'godown': row.godownController.text,
          'description': row.descriptionController.text.trim(),
        };
      }).toList();

      final int? editId = _editingGcId ?? (widget.initialGc?['id'] is int ? widget.initialGc!['id'] as int : int.tryParse(widget.initialGc?['id']?.toString() ?? ''));
      final String prefix = _companyMode == 'A' ? 'AP-' : 'BELL-';
      final String fullGc = (_gcNumber.startsWith('AP-') || _gcNumber.startsWith('BELL-') || _gcNumber.startsWith('RET-'))
          ? _gcNumber
          : '$prefix$_gcNumber';
      if (_fetchedEwbDetails != null) {
        final String? ewbStatus = _fetchedEwbDetails!['status'];
        if (ewbStatus == 'REJ') {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('CRITICAL: E-Way Bill is REJECTED by Consignee!'), backgroundColor: Colors.red));
          setState(() => _isSubmitting = false);
          return;
        }
        if (ewbStatus == 'CNL') {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('CRITICAL: E-Way Bill is CANCELLED!'), backgroundColor: Colors.red));
          setState(() => _isSubmitting = false);
          return;
        }
        final rawEwbComp = (_fetchedEwbDetails!['detectedCompany'] ?? _fetchedEwbDetails!['company'] ?? '').toString().toUpperCase();
        if (rawEwbComp.isNotEmpty) {
          final ewbMode = (rawEwbComp == 'B' || rawEwbComp == 'BELL') ? 'B' : 'A';
          if (ewbMode != _companyMode) {
            final ewbLabel = ewbMode == 'A' ? 'AP' : 'BELL';
            final gcLabel = _companyMode == 'A' ? 'AP' : 'BELL';
            setState(() => _isSubmitting = false);
            _showEwbCompanyMismatchDialog(ewbCompany: ewbLabel, targetCompany: gcLabel);
            return;
          }
        }
      }

      final distinctGodowns = goods
          .map((g) => (g['godown'] ?? '').toString().trim())
          .where((g) => g.isNotEmpty)
          .toSet()
          .toList();
      final headerGodownSummary = distinctGodowns.isNotEmpty
          ? distinctGodowns.join(', ')
          : (_defaultGodown.trim().isNotEmpty ? _defaultGodown.trim() : null);

      if (_isTranshipment && _transhipmentHubController.text.trim().isEmpty) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please enter the Transhipment Hub / Via City (e.g. HUBBALLI).'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      final bool includeSenderPhone = _type == 'Retail' || _showSenderPhone;
      final String cleanSenderPhone = includeSenderPhone && _senderPhoneController.text.trim().isNotEmpty
          ? (_normalizeIndianMobile(_senderPhoneController.text.trim()) ?? '')
          : '';
      if (includeSenderPhone && _senderPhoneController.text.trim().isNotEmpty && !_isValidIndianMobile(cleanSenderPhone)) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please enter a valid 10-digit Sender mobile number.'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      final bool includeReceiverPhone = _type == 'Retail' || _showReceiverPhone;
      final String cleanReceiverPhone = includeReceiverPhone && _receiverPhoneController.text.trim().isNotEmpty
          ? (_normalizeIndianMobile(_receiverPhoneController.text.trim()) ?? '')
          : '';
      if (includeReceiverPhone && _receiverPhoneController.text.trim().isNotEmpty && !_isValidIndianMobile(cleanReceiverPhone)) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please enter a valid 10-digit Receiver mobile number.'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      final payload = {
        'gcNumber': fullGc,
        'financialYear': _financialYear,
        'type': _type,
        'date': _date.toIso8601String(),
        'time': '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}',
        'consignorId': _selectedConsignor?.id,
        'senderContactPhone': cleanSenderPhone,
        if (_type == 'Retail') 'senderDisplayName': _ownSenderNameController.text.trim(),
        if (_type == 'Retail' && _ownSenderCityController.text.trim().isNotEmpty)
          'senderCity': _ownSenderCityController.text.trim().toUpperCase(),
        if (_type == 'Retail')
          'consignorGstin': _ownSenderIsUrp ? 'URP' : _ownSenderGstinController.text.trim().toUpperCase(),
        'consigneeId': _selectedConsignee?.id,
        'receiverContactPhone': cleanReceiverPhone,
        if (_type == 'Retail') 'receiverDisplayName': _ownReceiverNameController.text.trim(),
        if (_type == 'Retail' && _ownReceiverCityController.text.trim().isNotEmpty)
          'receiverCity': _ownReceiverCityController.text.trim().toUpperCase(),
        if (_type == 'Retail')
          'consigneeGstin': _ownReceiverHasGstin ? _ownReceiverGstinController.text.trim().toUpperCase() : 'URP',
        'isTranshipment': _isTranshipment,
        'transhipmentHub': _isTranshipment ? _transhipmentHubController.text.trim().toUpperCase() : null,
        'transhipmentTransport': _isTranshipment && _transhipmentTransportController.text.trim().isNotEmpty
            ? _transhipmentTransportController.text.trim()
            : null,
        'invoiceDate': _invoiceDate.toIso8601String(),
        'invoiceNumber': _invoiceNumberController.text,
        'privateMark': _privateMarkController.text,
        'invoiceValue': double.tryParse(_invoiceValueController.text) ?? 0,
        'freightFixed': _freightFixed,
        'freightType': _freightType,
        'freightRate': double.tryParse(_freightController.text) ?? 0,
        'freightTotal': _calculatedTotalFreight,
        'advancePaid': double.tryParse(_advancePaidController.text) ?? 0,
        'balanceFreight': _calculatedBalance,
        'freightNote': _remarksController.text.trim(),
        'ewbNumber': _fetchedEwbDetails != null
            ? (_fetchedEwbDetails!['ewayBillNo'] ?? _fetchedEwbDetails!['ewbNo'])?.toString()
            : (_ewbNumberController.text.isNotEmpty ? _ewbNumberController.text : null),
        'ewbRawData': _fetchedEwbDetails?['rawData'] ?? _fetchedEwbDetails,
        'godown': headerGodownSummary,
        'branch': ApiService.activeBranch,
        'goods': goods,
      };

      final Gc savedGc;
      if (editId != null) {
        savedGc = await ApiService.updateGc(editId, payload);
      } else {
        savedGc = await ApiService.createGc(payload);
      }

      if (cleanSenderPhone.isNotEmpty || cleanReceiverPhone.isNotEmpty || _type == 'Retail') {
        ApiService.clearMasterCache();
        _updatePartyDeliveryPhonesInMemory(
          consignorId: _selectedConsignor?.id,
          senderPhone: cleanSenderPhone,
          consigneeId: _selectedConsignee?.id,
          receiverPhone: cleanReceiverPhone,
        );
        if (_type == 'Retail') {
          _fetchMasterData();
        }
      }

      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _editingGcId = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(editId == null ? 'GC Saved Successfully!' : 'GC Updated Successfully!'),
            backgroundColor: Colors.green,
          ),
        );
        if (widget.initialGc != null) {
          Navigator.pop(context, savedGc);
        } else {
          _showSuccessDialog(savedGc, isUpdated: editId != null);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        final errStr = e.toString();
        if (errStr.contains('already exists') && !_isEditing) {
          _fetchNextGcNumber();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('GC Number was just taken by another desk — fetched the next number automatically. Click Save again.'),
              backgroundColor: Colors.orange,
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to save GC: $e'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  void _showSuccessDialog(Gc createdGc, {bool isUpdated = false}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        Future<void> triggerPrint() async {
          try {
            final gcMap = createdGc.rawJson ??
                {
                  'gcNumber': createdGc.gcNumber,
                  'date': createdGc.date,
                  'consignorName': createdGc.consignorName,
                  'consigneeName': createdGc.consigneeName,
                  'freightTotal': createdGc.freightTotal,
                  'advancePaid': createdGc.advancePaid,
                  'balanceFreight': createdGc.balanceFreight,
                  'freightType': createdGc.paymentType,
                  'freightFixed': _freightFixed,
                  'privateMark': createdGc.privateMark,
                  'goods': createdGc.goods
                      .map((g) => {
                            'articleCount': g.articleCount,
                            'units': g.units,
                            'description': g.description,
                            'weight': g.weight,
                          })
                      .toList(),
                };
            final pdfBytes = await PdfService.generateGcPdf(
              [gcMap],
              ['CONSIGNOR COPY', 'CONSIGNEE COPY'],
              paperMode: 'a5',
            );
            if (!context.mounted) return;
            await PrintHelper.printPdf(
              context,
              pdfBytes: pdfBytes,
              fileName: '${createdGc.gcNumber}.pdf',
              format: PdfPageFormat.a4,
            );
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Print error: $e'), backgroundColor: Colors.red.shade700),
              );
            }
          }
        }

        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          title: Row(
            children: [
              const Icon(Icons.check_circle, color: Color(0xFF10B981), size: 28),
              const SizedBox(width: 10),
              Text(isUpdated ? 'GC Updated' : 'GC Created', style: const TextStyle(fontWeight: FontWeight.bold)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('GC Receipt Number: ${createdGc.gcNumber}\nConsignor: ${createdGc.consignorName}\nConsignee: ${createdGc.consigneeName}'),
              const SizedBox(height: 8),
              const Text('Paper: A5 Landscape (Preview before Print)', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
            ],
          ),
          actions: [
            OutlinedButton.icon(
              icon: const Icon(Icons.print_rounded, size: 16),
              label: const Text('Preview & Print GC'),
              onPressed: triggerPrint,
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
              onPressed: () {
                Navigator.pop(context);
                _clearForm();
              },
              child: const Text('Create Next GC'),
            ),
          ],
        );
      },
    );
  }

  void _showPreviewDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          title: Text('GC Preview: $_gcNumber', style: const TextStyle(fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Financial Year: $_financialYear'),
                Text('Type: ${_type == 'Retail' ? 'Own Use' : (_type ?? 'Unselected')}'),
                Text('Date: ${_formatDate(_date)} ${_time.format(context)}'),
                const Divider(),
                Text('Consignor: ${_selectedConsignor?.name ?? 'N/A'}'),
                Text('Consignee: ${_selectedConsignee?.name ?? 'N/A'}'),
                const Divider(),
                Text('Total Articles: $_calculatedTotalArticles'),
                Text('Total Freight: ₹${_calculatedTotalFreight.toStringAsFixed(2)}'),
                Text('Advance Paid: ₹${double.tryParse(_advancePaidController.text)?.toStringAsFixed(2) ?? '0.00'}'),
                Text('Balance Freight: ₹${_calculatedBalance.toStringAsFixed(2)}'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTallyItem(String label, String value, Color color, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: Color(0xFF64748B)),
          ),
          Text(
            value,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: color, height: 1.15),
          ),
        ],
      ),
    );
  }

  Map<String, Color> _colorForUnit(String? colorName) {
    switch (colorName?.toLowerCase()) {
      case 'emerald':
      case 'green':
        return {'bg': const Color(0xFFD1FAE5), 'text': const Color(0xFF047857), 'border': const Color(0xFFA7F3D0)};
      case 'blue':
        return {'bg': const Color(0xFFDBEAFE), 'text': const Color(0xFF1D4ED8), 'border': const Color(0xFFBFDBFE)};
      case 'amber':
      case 'orange':
        return {'bg': const Color(0xFFFEF3C7), 'text': const Color(0xFFB45309), 'border': const Color(0xFFFDE68A)};
      case 'rose':
      case 'red':
        return {'bg': const Color(0xFFFFE4E6), 'text': const Color(0xFFBE123C), 'border': const Color(0xFFFECDD3)};
      case 'indigo':
      case 'purple':
        return {'bg': const Color(0xFFEEF2FF), 'text': const Color(0xFF4338CA), 'border': const Color(0xFFC7D2FE)};
      default:
        return {'bg': const Color(0xFFF1F5F9), 'text': const Color(0xFF334155), 'border': const Color(0xFFCBD5E1)};
    }
  }

  Widget? _buildUnitBadge(String unitValue) {
    UnitModel? match;
    for (var list in _unitHierarchy.values) {
      for (var u in list) {
        if (u.description.toLowerCase() == unitValue.toLowerCase()) {
          match = u;
          break;
        }
      }
      if (match != null) break;
    }
    if (match == null || match.code.isEmpty) return null;
    final colors = _colorForUnit(match.color);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: colors['bg'],
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors['border']!),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check, size: 10, color: colors['text']),
          const SizedBox(width: 2),
          Text(
            match.code,
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.5,
              color: colors['text'],
            ),
          ),
        ],
      ),
    );
  }

  void _clearInMemoryFields() {
    _formKey.currentState?.reset();
    _invoiceNumberController.clear();
    _privateMarkController.clear();
    _invoiceValueController.clear();
    _freightController.clear();
    _advancePaidController.clear();
    _senderPhoneController.clear();
    _receiverPhoneController.clear();
    _ownSenderNameController.clear();
    _ownSenderCityController.text = 'SIVAKASI';
    _ownSenderGstinController.clear();
    _ownReceiverNameController.clear();
    _ownReceiverCityController.clear();
    _ownReceiverGstinController.clear();
    _transhipmentHubController.clear();
    _transhipmentTransportController.clear();
    _ewbNumberController.clear();
    _remarksController.clear();
    setState(() {
      _editingGcId = null;
      _companyMode = 'A';
      _defaultGodown = '';
      _status = 'Created';
      _type = null;
      _ownSenderIsUrp = false;
      _ownReceiverHasGstin = false;
      _freightFixed = 'Yes';
      _freightType = 'To Pay';
      _draftStatus = '';
      _selectedConsignor = null;
      _selectedConsignee = null;
      _fetchedEwbDetails = null;
      _linkedGdmNumber = null;
      _showSenderPhone = false;
      _showReceiverPhone = false;
      _isTranshipment = false;
      _mobExpandBooking = true;
      _mobExpandParties = true;
      _mobExpandRoute = false;
      _date = DateTime.now();
      _financialYear = FiscalCalendar.currentFinancialYear();
      _time = TimeOfDay.now();
      _invoiceDate = DateTime.now();
      _partyAutocompleteEpoch++;
      for (var row in _itemRows) {
        row.dispose();
      }
      _itemRows.clear();
      _itemRows.add(_createDefaultRow());
    });
  }

  Future<void> _exitToTypeGate() async {
    await _saveDraft();
    if (!mounted) return;
    _clearInMemoryFields();
    await _loadDraft();
    _fetchNextGcNumber();
  }

  Future<void> _clearForm() async {
    final activeType = _type ?? 'Regular';
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_draftKeyForType(activeType));
    if (!mounted) return;
    _clearInMemoryFields();
    await _loadDraft();
    _fetchNextGcNumber();
  }

  Widget _buildEwbBadge(String? status) {
    if (status == 'ACT') {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: Colors.green.shade100, borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.green.shade300)),
        child: Text('✅ ACTIVE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.green.shade800)),
      );
    } else if (status == 'CNL') {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: Colors.red.shade100, borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.red.shade300)),
        child: Text('🚨 CANCELLED', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.red.shade800)),
      );
    } else if (status == 'REJ') {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: Colors.red.shade600, borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.red.shade800)),
        child: const Text('🚨 REJECTED', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white)),
      );
    } else if (status == 'DIS') {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: Colors.orange.shade100, borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.orange.shade300)),
        child: Text('⚠️ EXPIRED', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.orange.shade800)),
      );
    }
    return const SizedBox();
  }

  Widget _buildSectionHeader(String title, IconData icon, Color color, {Widget? trailing}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12.0),
      padding: const EdgeInsets.only(bottom: 8.0),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9), width: 1)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: color),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                  color: Color(0xFF0F172A),
                ),
              ),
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
      surfaceTintColor: Colors.white,
      child: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(16.0),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: kSlate200)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.search, color: kIndigo600, size: 20),
                  const SizedBox(width: 8),
                  const Text('Manage GCs', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: kSlate800)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20, color: kSlate500),
                    onPressed: () => _scaffoldKey.currentState?.closeEndDrawer(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        labelText: 'Search GC No...',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (val) => _searchEditGc = val,
                      onSubmitted: (val) => _loadGcForEdit(val),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () => _loadGcForEdit(_searchEditGc),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kIndigo50,
                      foregroundColor: kIndigo700,
                      elevation: 0,
                    ),
                    child: const Text('Edit'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: kSlate200),
            if (_isLoadingHistory)
              const Expanded(
                child: Center(child: CircularProgressIndicator()),
              )
            else
              Expanded(
                child: _recentGcs.isEmpty
                    ? const Center(
                        child: Text('No recent GCs found.', style: TextStyle(color: kSlate400, fontSize: 13)),
                      )
                    : ListView.builder(
                        itemCount: _recentGcs.length,
                        itemBuilder: (context, index) {
                          final gc = _recentGcs[index];
                          return Container(
                            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: kSlate200),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      gc['gcNumber'] ?? '',
                                      style: const TextStyle(fontWeight: FontWeight.bold, color: kIndigo700, fontSize: 14),
                                    ),
                                    Text(
                                      gc['date'] != null ? gc['date'].toString().split('T')[0] : '',
                                      style: const TextStyle(fontSize: 11, color: kSlate400),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${gc['consignor']?['name'] ?? gc['consignorName'] ?? 'Unknown'} → ${gc['consignee']?['name'] ?? gc['consigneeName'] ?? 'Unknown'}',
                                  style: const TextStyle(fontSize: 12, color: kSlate600),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    TextButton.icon(
                                      icon: const Icon(Icons.visibility_outlined, size: 14, color: Color(0xFF0284C7)),
                                      label: const Text('View', style: TextStyle(fontSize: 12, color: Color(0xFF0284C7), fontWeight: FontWeight.w700)),
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        minimumSize: Size.zero,
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () {
                                        final gcNo = (gc['gcNumber'] ?? '').toString().trim();
                                        if (gcNo.isNotEmpty) _showRecentGcViewDialog(gcNo);
                                      },
                                    ),
                                    const SizedBox(width: 4),
                                    TextButton.icon(
                                      icon: const Icon(Icons.print_outlined, size: 14, color: kSlate600),
                                      label: const Text('Print', style: TextStyle(fontSize: 12, color: kSlate600)),
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        minimumSize: Size.zero,
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () async {
                                        final gcNo = (gc['gcNumber'] ?? '').toString().trim();
                                        if (gcNo.isEmpty) return;
                                        await _printRecentGcByNumber(gcNo);
                                      },
                                    ),
                                    const SizedBox(width: 4),
                                    TextButton.icon(
                                      icon: const Icon(Icons.edit_outlined, size: 14, color: kIndigo600),
                                      label: const Text('Edit', style: TextStyle(fontSize: 12, color: kIndigo600, fontWeight: FontWeight.w700)),
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        minimumSize: Size.zero,
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () => _loadGcForEdit(gc['gcNumber']),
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

  Future<void> _printRecentGcByNumber(String gcNo) async {
    try {
      final full = await ApiService.getGcDetails(gcNo);
      final pdfBytes = await PdfService.generateGcPdf(
        [full],
        ['CONSIGNOR COPY', 'CONSIGNEE COPY'],
        paperMode: 'a5',
      );
      if (!mounted) return;
      await PrintHelper.printPdf(
        context,
        pdfBytes: pdfBytes,
        fileName: '$gcNo.pdf',
        format: PdfPageFormat.a4,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Print failed: ${e.toString().replaceFirst('Exception: ', '')}'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _showRecentGcViewDialog(String gcNo) async {
    Map<String, dynamic>? full;
    String? err;
    try {
      full = await ApiService.getGcDetails(gcNo);
    } catch (e) {
      err = e.toString().replaceFirst('Exception: ', '');
    }
    if (!mounted) return;
    if (err != null || full == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load $gcNo: ${err ?? 'Not found'}'), backgroundColor: Colors.red.shade700),
      );
      return;
    }

    final data = full;
    final cnor = data['consignor'] is Map ? data['consignor'] as Map : const {};
    final cnee = data['consignee'] is Map ? data['consignee'] as Map : const {};
    final gdmNo = data['gdm'] is Map ? data['gdm']['gdmNumber']?.toString() : data['gdmNumber']?.toString();
    final goods = (data['goods'] as List?) ?? const [];
    final dateStr = data['date']?.toString().split('T').first ?? '-';
    final invDateStr = data['invoiceDate']?.toString().split('T').first ?? '-';
    final godownStr = (data['godown'] ?? '').toString().trim();
    final ewbStr = (data['ewbNumber'] ?? '').toString().trim();
    final cnorPhone = (data['senderContactPhone'] ?? cnor['phone'] ?? '').toString().trim();
    final cneePhone = (data['receiverContactPhone'] ?? cnee['phone'] ?? '').toString().trim();
    final freightFixed = (data['freightFixed'] ?? 'Yes').toString();
    final freightType = (data['freightType'] ?? 'To Pay').toString();
    final freightTotal = double.tryParse((data['freightTotal'] ?? '0').toString()) ?? 0;
    final advancePaid = double.tryParse((data['advancePaid'] ?? '0').toString()) ?? 0;
    final balanceFreight = double.tryParse((data['balanceFreight'] ?? '0').toString()) ?? 0;
    final status = (data['status'] ?? 'Created').toString();

    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620, maxHeight: 620),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                  border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFC7D2FE)),
                      ),
                      child: Text(
                        gcNo,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF3730A3),
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(dateStr, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kSlate600)),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFECFDF5),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(status, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF047857))),
                          ),
                          if (gdmNo != null && gdmNo.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEDE9FE),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text('GDM: $gdmNo', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF6D28D9))),
                            ),
                          if (godownStr.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFE0F2FE),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(godownStr, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF0369A1))),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded, size: 20, color: kSlate500),
                    ),
                  ],
                ),
              ),

              // Body
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Parties side-by-side
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.all(11),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: kSlate200),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('CONSIGNOR', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: kSlate500)),
                                  const SizedBox(height: 3),
                                  Text(
                                    (cnor['name'] ?? data['consignorName'] ?? '-').toString(),
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                  ),
                                  if ((cnor['city'] ?? '').toString().isNotEmpty)
                                    Text(cnor['city'].toString(), style: const TextStyle(fontSize: 11.5, color: kSlate600)),
                                  if ((cnor['gstin'] ?? '').toString().isNotEmpty)
                                    Text('GSTIN: ${cnor['gstin']}', style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: kSlate600)),
                                  if (cnorPhone.isNotEmpty)
                                    Text('Ph: $cnorPhone', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kIndigo700)),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.all(11),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: kSlate200),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('CONSIGNEE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: kSlate500)),
                                  const SizedBox(height: 3),
                                  Text(
                                    (cnee['name'] ?? data['consigneeName'] ?? '-').toString(),
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                  ),
                                  if ((cnee['city'] ?? '').toString().isNotEmpty)
                                    Text(cnee['city'].toString(), style: const TextStyle(fontSize: 11.5, color: kSlate600)),
                                  if ((cnee['gstin'] ?? '').toString().isNotEmpty)
                                    Text('GSTIN: ${cnee['gstin']}', style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: kSlate600)),
                                  if (cneePhone.isNotEmpty)
                                    Text('Ph: $cneePhone', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kIndigo700)),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Invoice & EWB strip
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: kSlate200),
                        ),
                        child: Wrap(
                          spacing: 18,
                          runSpacing: 6,
                          children: [
                            Text('Invoice: ${data['invoiceNumber'] ?? '-'} ($invDateStr)', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: kSlate600)),
                            Text('Value: ₹${data['invoiceValue'] ?? '-'}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: kSlate600)),
                            if (ewbStr.isNotEmpty)
                              Text('EWB: $ewbStr', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, fontFamily: 'monospace', color: Color(0xFF047857))),
                            if ((data['privateMark'] ?? '').toString().trim().isNotEmpty)
                              Text('Pvt Mark: ${data['privateMark']}', style: const TextStyle(fontSize: 11.5, color: kSlate600)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Goods Breakdown
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: kSlate200),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            Container(
                              color: const Color(0xFFF1F5F9),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              child: const Row(
                                children: [
                                  SizedBox(width: 48, child: Text('QTY', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: kSlate600))),
                                  Expanded(flex: 2, child: Text('UNIT', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: kSlate600))),
                                  Expanded(flex: 3, child: Text('DESCRIPTION', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: kSlate600))),
                                  SizedBox(width: 60, child: Text('HSN', textAlign: TextAlign.right, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: kSlate600))),
                                ],
                              ),
                            ),
                            if (goods.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(10),
                                child: Text('No goods rows recorded.', style: TextStyle(fontSize: 12, color: kSlate500)),
                              )
                            else
                              ...goods.map((g) {
                                final m = g is Map ? g : const {};
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFF1F5F9)))),
                                  child: Row(
                                    children: [
                                      SizedBox(width: 48, child: Text('${m['articleCount'] ?? m['articles'] ?? 0}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800))),
                                      Expanded(flex: 2, child: Text('${m['units'] ?? '-'}', style: const TextStyle(fontSize: 11.5, color: kSlate600))),
                                      Expanded(flex: 3, child: Text('${m['description'] ?? '-'}', style: const TextStyle(fontSize: 11.5, color: Color(0xFF0F172A)))),
                                      SizedBox(width: 60, child: Text('${m['hsn'] ?? '-'}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: kSlate500))),
                                    ],
                                  ),
                                );
                              }),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Freight Summary
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: kSlate200),
                        ),
                        child: Wrap(
                          spacing: 18,
                          runSpacing: 6,
                          children: [
                            Text('Terms: $freightType (Fixed: $freightFixed)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                            Text('Total: ₹${freightTotal.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF059669))),
                            Text('Advance: ₹${advancePaid.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kSlate600)),
                            Text('Balance: ₹${balanceFreight.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8))),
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
                  border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _printRecentGcByNumber(gcNo);
                      },
                      icon: const Icon(Icons.print_rounded, size: 15),
                      label: const Text('Print'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _loadGcForEdit(gcNo);
                      },
                      icon: const Icon(Icons.edit_outlined, size: 15),
                      label: const Text('Edit This GC'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kIndigo600,
                        foregroundColor: Colors.white,
                      ),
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

  Widget _buildSwissCard({required Widget child, EdgeInsetsGeometry? padding}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: padding ?? const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF4F46E5).withValues(alpha: 0.03),
            blurRadius: 14,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: child,
    );
  }

  static List<String> _mergeDeliveryPhoneFirst(List<String> existing, String phone) {
    final clean = phone.trim();
    if (clean.isEmpty) return existing;
    return [clean, ...existing.where((p) => p.trim() != clean)];
  }

  void _updatePartyDeliveryPhonesInMemory({
    int? consignorId,
    String senderPhone = '',
    int? consigneeId,
    String receiverPhone = '',
  }) {
    if (consignorId != null && senderPhone.isNotEmpty) {
      final idx = _consignors.indexWhere((c) => c.id == consignorId);
      if (idx != -1) {
        final old = _consignors[idx];
        final updated = Consignor.fromJson({
          ...old.toJson(),
          'id': old.id,
          'deliveryPhones': _mergeDeliveryPhoneFirst(old.deliveryPhones, senderPhone),
        });
        _consignors[idx] = updated;
        if (_selectedConsignor?.id == consignorId) _selectedConsignor = updated;
      }
    }
    if (consigneeId != null && receiverPhone.isNotEmpty) {
      final idx = _consignees.indexWhere((c) => c.id == consigneeId);
      if (idx != -1) {
        final old = _consignees[idx];
        final updated = Consignee.fromJson({
          ...old.toJson(),
          'id': old.id,
          'deliveryPhones': _mergeDeliveryPhoneFirst(old.deliveryPhones, receiverPhone),
        });
        _consignees[idx] = updated;
        if (_selectedConsignee?.id == consigneeId) _selectedConsignee = updated;
      }
    }
  }

  Widget _buildPhoneToggleCheckbox({
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: Checkbox(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              'Phone',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: value ? kIndigo600 : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeliveryPhoneChips({
    required List<String> phones,
    required TextEditingController controller,
  }) {
    if (phones.isEmpty) return const SizedBox.shrink();
    final current = controller.text.trim();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (int i = 0; i < phones.length; i++)
            Builder(
              builder: (context) {
                final ph = phones[i];
                final isLast = i == 0;
                final isSelected = current == ph;
                return InkWell(
                  onTap: () => setState(() => controller.text = ph),
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? kIndigo600
                          : (isLast ? const Color(0xFFFEF3C7) : const Color(0xFFF1F5F9)),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isSelected
                            ? kIndigo600
                            : (isLast ? const Color(0xFFF59E0B) : const Color(0xFFCBD5E1)),
                      ),
                    ),
                    child: Text(
                      isLast ? '★ Last: $ph' : 'Ph ${i + 1}: $ph',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: isLast || isSelected ? FontWeight.w700 : FontWeight.w600,
                        color: isSelected
                            ? Colors.white
                            : (isLast ? const Color(0xFF92400E) : const Color(0xFF334155)),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  static String? _normalizeIndianMobile(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return null;
    if (digits.length == 12 && digits.startsWith('91')) return digits.substring(2);
    if (digits.length == 11 && digits.startsWith('0')) return digits.substring(1);
    return digits;
  }

  static bool _isValidIndianMobile(String? normalized) {
    if (normalized == null || normalized.isEmpty) return true; // optional when blank
    return RegExp(r'^[6-9]\d{9}$').hasMatch(normalized);
  }

  static bool _isValidGstinChecksum(String raw) {
    final g = raw.trim().toUpperCase();
    if (!RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$').hasMatch(g)) {
      return false;
    }
    final stateNum = int.tryParse(g.substring(0, 2)) ?? 0;
    if (stateNum < 1 || stateNum > 38) return false;
    const chars = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    int sum = 0;
    for (int i = 0; i < 14; i++) {
      final val = chars.indexOf(g[i]);
      if (val < 0) return false;
      final factor = (i % 2 == 0) ? 1 : 2;
      final prod = val * factor;
      sum += (prod ~/ 36) + (prod % 36);
    }
    final checkIdx = (36 - (sum % 36)) % 36;
    return g[14] == chars[checkIdx];
  }

  Future<void> _openQuickAddPartyDialog({required bool isConsignor}) async {
    final nameCtrl = TextEditingController();
    final gstinCtrl = TextEditingController(text: _type == 'Retail' ? 'URP' : '');
    final cityCtrl = TextEditingController();
    final addrCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    String? detectedState;
    String? detectedStateCode;
    String? detectedPincode;
    String? dialogError;
    String? gstinStatus;
    String lastAutoVerifiedGstin = '';
    bool isGstinVerified = false;
    bool isSaving = false;
    bool isVerifying = false;

    dynamic findDuplicateMatch() {
      final n = nameCtrl.text.trim().toLowerCase();
      final g = gstinCtrl.text.trim().toUpperCase();
      final p = _normalizeIndianMobile(phoneCtrl.text) ?? '';
      final list = isConsignor ? _consignors : _consignees;
      for (final item in list) {
        final itemName = (isConsignor ? (item as Consignor).name : (item as Consignee).name).trim().toLowerCase();
        final itemGstin = (isConsignor ? (item as Consignor).gstin : (item as Consignee).gstin)?.trim().toUpperCase() ?? '';
        final itemPhone = _normalizeIndianMobile((isConsignor ? (item as Consignor).phone : (item as Consignee).phone) ?? '') ?? '';
        if (g.length == 15 && g != 'URP' && itemGstin == g) return item;
        if (p.length == 10 && itemPhone == p) return item;
        if (n.length >= 4 && itemName == n) return item;
      }
      return null;
    }

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final isUrp = gstinCtrl.text.trim().toUpperCase() == 'URP';
          final dup = findDuplicateMatch();

          Future<void> runGstinVerify({bool autoTriggered = false}) async {
            final g = gstinCtrl.text.trim().toUpperCase();
            if (g.length != 15) {
              if (!autoTriggered) {
                setDialogState(() => dialogError = 'Enter a 15-character GSTIN to verify (or tap URP).');
              }
              return;
            }
            if (!_isValidGstinChecksum(g)) {
              setDialogState(() => dialogError = 'Invalid GSTIN format or checksum — check for a typo.');
              return;
            }
            if (isVerifying) return;
            setDialogState(() {
              isVerifying = true;
              dialogError = null;
            });
            try {
              final res = await ApiService.verifyGST(g);
              final info = res['taxpayerInfo'] ?? res;
              final trade = (info['tradeNam'] ?? info['tradeName'] ?? info['lgnm'] ?? '').toString().trim();
              final pradr = info['pradr']?['addr'] ?? {};
              final loc = (pradr['loc'] ?? pradr['dst'] ?? info['city'] ?? '').toString().trim();
              final addr = [pradr['bno'], pradr['bnm'], pradr['st'], pradr['loc']]
                  .where((e) => e != null && e.toString().trim().isNotEmpty)
                  .join(', ');
              if (trade.isNotEmpty) nameCtrl.text = trade;
              if (loc.isNotEmpty) {
                cityCtrl.text = CityAutocompleteField.resolveCanonicalCity(loc) ?? loc;
              }
              if (addr.isNotEmpty) addrCtrl.text = addr;
              detectedState = (pradr['stcd'] ?? info['state'] ?? '').toString().trim();
              detectedStateCode = g.substring(0, 2);
              detectedPincode = (pradr['pncd'] ?? '').toString().trim();
              gstinStatus = (info['sts'] ?? '').toString().trim();
              isGstinVerified = true;
              if (ctx.mounted) {
                setDialogState(() {
                  if (gstinStatus != null &&
                      gstinStatus!.isNotEmpty &&
                      gstinStatus!.toLowerCase() != 'active') {
                    dialogError = 'Warning: GSTIN status is "$gstinStatus" on GST portal.';
                  }
                });
              }
            } catch (e) {
              if (ctx.mounted) {
                setDialogState(() {
                  if (!autoTriggered) {
                    dialogError = 'GST lookup failed: ${e.toString().replaceFirst('Exception: ', '')}';
                  }
                });
              }
            } finally {
              if (ctx.mounted) setDialogState(() => isVerifying = false);
            }
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Row(
              children: [
                Icon(
                  isConsignor ? Icons.factory_outlined : Icons.storefront_outlined,
                  color: const Color(0xFF2563EB),
                ),
                const SizedBox(width: 8),
                Text(
                  isConsignor ? 'Quick Add Consignor' : 'Quick Add Consignee',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ],
            ),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (dialogError != null) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFECACA)),
                        ),
                        child: Text(dialogError!, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ],
                    if (dup != null) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline_rounded, size: 17, color: Color(0xFFB45309)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Already in Master: ${isConsignor ? (dup as Consignor).name : (dup as Consignee).name} (${(isConsignor ? (dup as Consignor).city : (dup as Consignee).city) ?? '-'})',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF92400E)),
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  if (isConsignor) {
                                    _selectedConsignor = dup as Consignor;
                                    _senderPhoneController.text = dup.phone ?? '';
                                  } else {
                                    _selectedConsignee = dup as Consignee;
                                    _receiverPhoneController.text = dup.phone ?? '';
                                  }
                                  _partyAutocompleteEpoch++;
                                });
                                Navigator.of(ctx).pop();
                              },
                              child: const Text('Use Existing', style: TextStyle(fontWeight: FontWeight.w800)),
                            ),
                          ],
                        ),
                      ),
                    ],
                    TextField(
                      controller: nameCtrl,
                      autofocus: true,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => setDialogState(() => dialogError = null),
                      decoration: InputDecoration(
                        labelText: isConsignor ? 'Consignor Name *' : 'Consignee Name *',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: gstinCtrl,
                            maxLength: 15,
                            textCapitalization: TextCapitalization.characters,
                            textInputAction: TextInputAction.next,
                            onChanged: (val) {
                              final g = val.trim().toUpperCase();
                              setDialogState(() {
                                dialogError = null;
                                isGstinVerified = false;
                                gstinStatus = null;
                              });
                              if (g.length == 15 && g != 'URP' && g != lastAutoVerifiedGstin) {
                                lastAutoVerifiedGstin = g;
                                runGstinVerify(autoTriggered: true);
                              }
                            },
                            decoration: InputDecoration(
                              labelText: 'GSTIN (or tap URP)',
                              counterText: '',
                              suffixIcon: isGstinVerified
                                  ? const Icon(Icons.verified_rounded, size: 18, color: Color(0xFF059669))
                                  : null,
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        FilterChip(
                          label: const Text('URP', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                          selected: isUrp,
                          selectedColor: const Color(0xFFFEF3C7),
                          checkmarkColor: const Color(0xFFB45309),
                          onSelected: (sel) {
                            setDialogState(() {
                              dialogError = null;
                              isGstinVerified = false;
                              gstinStatus = null;
                              gstinCtrl.text = sel ? 'URP' : '';
                            });
                          },
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton(
                          onPressed: (isVerifying || isUrp) ? null : () => runGstinVerify(),
                          child: isVerifying
                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                              : Text(isGstinVerified ? 'Verified' : 'Verify'),
                        ),
                      ],
                    ),
                    if (isUrp)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          'Unregistered (URP) — City & 10-digit mobile recommended for delivery/WhatsApp.',
                          style: TextStyle(fontSize: 11, color: Color(0xFFB45309), fontWeight: FontWeight.w600),
                        ),
                      ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: CityAutocompleteField(
                            controller: cityCtrl,
                            textInputAction: TextInputAction.next,
                            labelText: 'City *',
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: phoneCtrl,
                            keyboardType: TextInputType.phone,
                            textInputAction: TextInputAction.next,
                            onChanged: (_) => setDialogState(() => dialogError = null),
                            decoration: const InputDecoration(
                              labelText: 'Mobile (10 digits)',
                              hintText: '98XXXXXXXX',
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
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        labelText: 'Address (Optional)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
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
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
                icon: isSaving
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check_rounded, size: 16),
                label: Text(isSaving ? 'Saving...' : 'Save & Select'),
                onPressed: isSaving
                    ? null
                    : () async {
                        final name = nameCtrl.text.trim();
                        final rawCity = cityCtrl.text.trim();
                        final cleanPhone = _normalizeIndianMobile(phoneCtrl.text);
                        final rawGstin = gstinCtrl.text.trim().toUpperCase();
                        if (name.isEmpty) {
                          setDialogState(() => dialogError = 'Party Name is required.');
                          return;
                        }
                        if (rawGstin.isNotEmpty && rawGstin != 'URP' && !_isValidGstinChecksum(rawGstin)) {
                          setDialogState(() => dialogError = 'Invalid 15-character GSTIN (check state code or typo).');
                          return;
                        }
                        if (rawCity.isEmpty) {
                          setDialogState(() => dialogError = 'City is required so GDM destination is never blank.');
                          return;
                        }
                        String finalCity = rawCity;
                        if (CityAutocompleteField.hasLoadedCities) {
                          final resolved = CityAutocompleteField.resolveCanonicalCity(rawCity);
                          if (resolved == null) {
                            setDialogState(() => dialogError = '"$rawCity" is not in City Master — pick from the dropdown or tap "+ Add to Cities".');
                            return;
                          }
                          finalCity = resolved;
                        }
                        if (!_isValidIndianMobile(cleanPhone)) {
                          setDialogState(() => dialogError = 'Enter a valid 10-digit Indian mobile number (starts with 6–9).');
                          return;
                        }
                        if (rawGstin.length == 15 && rawGstin != 'URP' && !isGstinVerified) {
                          await runGstinVerify(autoTriggered: true);
                          if (gstinStatus != null &&
                              gstinStatus!.isNotEmpty &&
                              gstinStatus!.toLowerCase() != 'active') {
                            return;
                          }
                        }
                        setDialogState(() {
                          isSaving = true;
                          dialogError = null;
                        });
                        try {
                          final branch = ApiService.activeBranch == 'ALL' ? 'MAIN' : ApiService.activeBranch;
                          final effectiveStateCode = (detectedStateCode ?? '').isNotEmpty
                              ? detectedStateCode
                              : (rawGstin.length == 15 && rawGstin != 'URP' ? rawGstin.substring(0, 2) : null);
                          final payload = {
                            'name': name,
                            'gstin': rawGstin.isEmpty ? null : rawGstin,
                            'city': finalCity,
                            if ((detectedState ?? '').isNotEmpty) 'state': detectedState,
                            if ((effectiveStateCode ?? '').isNotEmpty) 'stateCode': effectiveStateCode,
                            if ((detectedPincode ?? '').isNotEmpty) 'pincode': detectedPincode,
                            'address': addrCtrl.text.trim().isEmpty ? null : addrCtrl.text.trim(),
                            'phone': cleanPhone,
                            'branch': branch,
                            'isActive': true,
                          };
                          if (isConsignor) {
                            final created = await ApiService.saveConsignor(payload);
                            if (!mounted) return;
                            setState(() {
                              _consignors.insert(0, created);
                              _selectedConsignor = created;
                              _senderPhoneController.text = created.phone ?? '';
                              _partyAutocompleteEpoch++;
                            });
                          } else {
                            final created = await ApiService.saveConsignee(payload);
                            if (!mounted) return;
                            setState(() {
                              _consignees.insert(0, created);
                              _selectedConsignee = created;
                              _receiverPhoneController.text = created.phone ?? '';
                              if ((created.phone ?? '').isEmpty) _showReceiverPhone = true;
                              _partyAutocompleteEpoch++;
                            });
                          }
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Added & selected "$name"'),
                                backgroundColor: const Color(0xFF059669),
                              ),
                            );
                          }
                        } catch (e) {
                          if (ctx.mounted) {
                            setDialogState(() {
                              isSaving = false;
                              dialogError = e.toString().replaceFirst('Exception: ', '');
                            });
                          }
                        }
                      },
              ),
            ],
          );
        },
      ),
    );
    nameCtrl.dispose();
    gstinCtrl.dispose();
    cityCtrl.dispose();
    addrCtrl.dispose();
    phoneCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoadingMasters) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final double screenWidth = MediaQuery.of(context).size.width;
    final bool isMobile = screenWidth < 750;
    final double autocompleteMaxWidth = isMobile ? (screenWidth - 48).clamp(240.0, 380.0) : 380.0;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          if (!_isSubmitting) _saveGC();
        },
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () {
          if (!_isSubmitting) _saveGC();
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
      key: _scaffoldKey,
      backgroundColor: kSlate50,
      endDrawer: _buildHistoryDrawer(),
      body: (_type == null && !_isEditing)
          ? _buildGcTypeGate(isMobile)
          : (_type == 'Retail')
              ? _buildOwnUseScreen(isMobile)
              : Column(
        children: [
          // 1. Header Ribbon (E2 Compact Top Bar on mobile, full ribbon on desktop)
          if (isMobile)
            _buildMobileE2Header()
          else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              border: const Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.03),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: MediaQuery.of(context).size.width > 40 ? MediaQuery.of(context).size.width - 40 : 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                // Left: Title, draft status, toggle, EWB input
                Row(
                  children: [
                    if (!_isEditing) ...[
                      InkWell(
                        onTap: _exitToTypeGate,
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.arrow_back_rounded, size: 15, color: Color(0xFF475569)),
                              SizedBox(width: 4),
                              Text('Change', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    const Text(
                      'New GC',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.4,
                        color: kIndigo600,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: kIndigo50,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: kIndigo100),
                      ),
                      child: Text('FY $_financialYear', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: kIndigo700)),
                    ),
                    if (widget.initialGc == null && _draftStatus.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Text(
                          _draftStatus,
                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                        ),
                      ),
                    ],
                    const SizedBox(width: 16),
                    if (!_isEditing)
                      Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        padding: const EdgeInsets.all(3),
                        child: Row(
                          children: [
                            InkWell(
                              onTap: () {
                                if (_companyMode == 'A') return;
                                if (_fetchedEwbDetails != null) {
                                  _showEwbCompanyMismatchDialog(ewbCompany: 'BELL', targetCompany: 'AP');
                                  return;
                                }
                                setState(() {
                                  _companyMode = 'A';
                                  _fetchNextGcNumber();
                                });
                              },
                              borderRadius: BorderRadius.circular(7),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                decoration: BoxDecoration(
                                  color: _companyMode == 'A' ? Colors.white : Colors.transparent,
                                  borderRadius: BorderRadius.circular(7),
                                  boxShadow: _companyMode == 'A'
                                      ? [BoxShadow(color: const Color(0xFF0F172A).withValues(alpha: 0.08), blurRadius: 4, offset: const Offset(0, 1))]
                                      : null,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'AP',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: _companyMode == 'A' ? kIndigo700 : const Color(0xFF64748B),
                                      ),
                                    ),
                                    if (_companyMode == 'A' && _fetchedEwbDetails != null) ...[
                                      const SizedBox(width: 4),
                                      const Icon(Icons.lock_outline_rounded, size: 11, color: kIndigo700),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            InkWell(
                              onTap: () {
                                if (_companyMode == 'B') return;
                                if (_fetchedEwbDetails != null) {
                                  _showEwbCompanyMismatchDialog(ewbCompany: 'AP', targetCompany: 'BELL');
                                  return;
                                }
                                setState(() {
                                  _companyMode = 'B';
                                  _fetchNextGcNumber();
                                });
                              },
                              borderRadius: BorderRadius.circular(7),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                decoration: BoxDecoration(
                                  color: _companyMode == 'B' ? Colors.white : Colors.transparent,
                                  borderRadius: BorderRadius.circular(7),
                                  boxShadow: _companyMode == 'B'
                                      ? [BoxShadow(color: const Color(0xFF0F172A).withValues(alpha: 0.08), blurRadius: 4, offset: const Offset(0, 1))]
                                      : null,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'BELL',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: _companyMode == 'B' ? const Color(0xFF047857) : const Color(0xFF64748B),
                                      ),
                                    ),
                                    if (_companyMode == 'B' && _fetchedEwbDetails != null) ...[
                                      const SizedBox(width: 4),
                                      const Icon(Icons.lock_outline_rounded, size: 11, color: Color(0xFF047857)),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(width: 16),
                    if (_type == 'Retail')
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFA7F3D0)),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.inventory_2_rounded, size: 15, color: Color(0xFF059669)),
                            SizedBox(width: 6),
                            Text(
                              'OWN USE MODE',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: Color(0xFF065F46), letterSpacing: 0.4),
                            ),
                          ],
                        ),
                      )
                    else
                    // EWB Pill
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFCBD5E1), width: 1.2),
                        boxShadow: [
                          BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 4, offset: const Offset(0, 1)),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(left: 8, right: 6),
                            child: Icon(Icons.flash_on_rounded, size: 16, color: Color(0xFF2563EB)),
                          ),
                          SizedBox(
                            width: 155,
                            height: 32,
                            child: TextFormField(
                              controller: _ewbNumberController,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                              decoration: const InputDecoration(
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                                hintText: 'Enter E-Way Bill No',
                                hintStyle: TextStyle(fontSize: 12, color: Color(0xFF94A3B8), fontWeight: FontWeight.normal),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                              ),
                              onChanged: (val) {
                                final fetchedNo = (_fetchedEwbDetails?['ewayBillNo'] ?? _fetchedEwbDetails?['ewbNo'])?.toString().trim() ?? '';
                                if (_fetchedEwbDetails != null && val.trim() != fetchedNo) {
                                  setState(() => _fetchedEwbDetails = null);
                                }
                              },
                              onFieldSubmitted: (_) => _fetchEwbDetails(),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'Scan E-Way Bill QR / Barcode',
                            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                            padding: const EdgeInsets.all(4),
                            icon: const Icon(Icons.qr_code_scanner_rounded, size: 18, color: Color(0xFF2563EB)),
                            onPressed: () async {
                              final scanned = await BarcodeScannerModal.show(
                                context,
                                title: 'Scan E-Way Bill',
                                subtitle: 'Scan 12-digit EWB barcode or QR code',
                              );
                              if (scanned != null && scanned.isNotEmpty) {
                                _ewbNumberController.text = scanned;
                                _fetchEwbDetails();
                              }
                            },
                          ),
                          Container(
                            height: 32,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFF3B82F6), Color(0xFF2563EB)],
                              ),
                              borderRadius: BorderRadius.circular(9),
                              boxShadow: [
                                BoxShadow(color: const Color(0xFF2563EB).withValues(alpha: 0.35), blurRadius: 8, offset: const Offset(0, 2)),
                              ],
                            ),
                            child: ElevatedButton(
                              onPressed: _fetchEwbDetails,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.transparent,
                                shadowColor: Colors.transparent,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                minimumSize: const Size(0, 32),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                              ),
                              child: const Text('Fetch EWB', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                            ),
                          ),
                          if (_fetchedEwbDetails != null) ...[
                            const SizedBox(width: 6),
                            _buildEwbBadge(_fetchedEwbDetails!['status']),
                            if (_fetchedEwbDetails!['detectedCompany'] != null || _fetchedEwbDetails!['company'] != null) ...[
                              const SizedBox(width: 6),
                              OutlinedButton(
                                onPressed: _isReassigning ? null : _handleReassignTransporter,
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: kAmber50,
                                  foregroundColor: kAmber600,
                                  side: const BorderSide(color: kAmber500),
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  minimumSize: const Size(0, 30),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                child: Text(
                                  _isReassigning
                                      ? 'Reassigning...'
                                      : 'Reassign to ${(_fetchedEwbDetails!['detectedCompany'] == 'B' || _fetchedEwbDetails!['company'] == 'BELL') ? 'AP' : 'BELL'}',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                // Right: GC Number & Manage GCs button
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: _companyMode == 'A'
                              ? [const Color(0xFFEEF2FF), const Color(0xFFE0E7FF)]
                              : [const Color(0xFFECFDF5), const Color(0xFFD1FAE5)],
                        ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _companyMode == 'A' ? const Color(0xFFC7D2FE) : const Color(0xFFA7F3D0),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: (_companyMode == 'A' ? const Color(0xFF2563EB) : const Color(0xFF059669)).withValues(alpha: 0.15),
                            blurRadius: 10,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _companyMode == 'A' ? const Color(0xFF2563EB) : const Color(0xFF059669),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _companyMode == 'A' ? 'AP' : 'BELL',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                              color: _companyMode == 'A' ? const Color(0xFF1D4ED8) : const Color(0xFF047857),
                            ),
                          ),
                          Text(
                            ' • $_gcNumber',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
                              color: _companyMode == 'A' ? const Color(0xFF1E3A8A) : const Color(0xFF065F46),
                              letterSpacing: 0.2,
                            ),
                          ),
                          if (_status.isNotEmpty && _status != 'Created') ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: _status == 'Delivered'
                                    ? const Color(0xFFDCFCE7)
                                    : const Color(0xFFFEF3C7),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                _status.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: _status == 'Delivered'
                                      ? const Color(0xFF15803D)
                                      : const Color(0xFFB45309),
                                ),
                              ),
                            ),
                          ],
                          if (_linkedGdmNumber != null && _linkedGdmNumber!.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEDE9FE),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'GDM: $_linkedGdmNumber',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF6D28D9),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.history_rounded, size: 16, color: kIndigo600),
                      label: const Text('Recent GCs', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.white,
                        side: const BorderSide(color: Color(0xFFCBD5E1), width: 1.2),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        elevation: 0,
                      ),
                      onPressed: () {
                        _loadRecentGcs();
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
          // 2. Main Scrollable Form Content (max-w-6xl mx-auto)
          Expanded(
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFFF8FAFC), Color(0xFFF1F5F9), Color(0xFFEEF2F6)],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
              child: SmoothMouseScroll(
                controller: _pageScrollController,
                child: SingleChildScrollView(
                  controller: _pageScrollController,
                  padding: EdgeInsets.all(isMobile ? 10 : 16),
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
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(color: Color(0xFFCBD5E1), width: 1),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0), width: 1),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(color: kIndigo600, width: 1.6),
                          ),
                          labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: Color(0xFF64748B)),
                          floatingLabelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: kIndigo600),
                        ),
                      ),
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (isMobile && _type != 'Retail') ...[
                              _buildMobileE2EwbHero(),
                              const SizedBox(height: 12),
                            ],

                        // Card 1: Compact Booking Strip (Smart Accordion on mobile, full strip on desktop)
                        Builder(
                          builder: (_) {
                            final bookingCard = _buildSwissCard(
                          padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 14, vertical: 10),
                          child: Builder(
                            builder: (_) {
                              final headerOptions = <String>[
                                ..._godownNames,
                                if (_defaultGodown.isNotEmpty && !_godownNames.contains(_defaultGodown)) _defaultGodown,
                              ];
                              final godownField = DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: headerOptions.contains(_defaultGodown) ? _defaultGodown : null,
                                hint: const Text('Select Godown *', overflow: TextOverflow.ellipsis),
                                decoration: const InputDecoration(
                                  labelText: 'Godown (Default) *',
                                  border: OutlineInputBorder(),
                                  filled: true,
                                  fillColor: kIndigo50,
                                  prefixIcon: Icon(Icons.warehouse_outlined, size: 16, color: kIndigo600),
                                ),
                                validator: (v) {
                                  final allRowsSet = _itemRows.isNotEmpty &&
                                      _itemRows.every((r) => r.godownController.text.trim().isNotEmpty);
                                  if ((v == null || v.trim().isEmpty) && !allRowsSet) {
                                    return 'Select Godown';
                                  }
                                  return null;
                                },
                                items: headerOptions
                                    .map((g) => DropdownMenuItem(
                                          value: g,
                                          child: Text(
                                            g,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontWeight: FontWeight.w700),
                                          ),
                                        ))
                                    .toList(),
                                onChanged: (v) {
                                  final next = v ?? '';
                                  final prev = _defaultGodown;
                                  setState(() {
                                    _defaultGodown = next;
                                    if (next.trim().isNotEmpty) _mobExpandBooking = false;
                                    for (final row in _itemRows) {
                                      final cur = row.godownController.text.trim();
                                      if (cur.isEmpty || cur == prev) {
                                        row.godownController.text = next;
                                      }
                                    }
                                  });
                                },
                              );
                              final dateField = InkWell(
                                onTap: () async {
                                  final picked = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2025), lastDate: DateTime(2030));
                                  if (picked != null) {
                                    final nextFy = FiscalCalendar.financialYearForDate(picked);
                                    final fyChanged = nextFy != _financialYear;
                                    setState(() {
                                      _date = picked;
                                      _financialYear = nextFy;
                                    });
                                    if (fyChanged && !_isEditing) {
                                      _fetchNextGcNumber();
                                    }
                                  }
                                },
                                child: InputDecorator(
                                  decoration: const InputDecoration(labelText: 'Booking Date *', border: OutlineInputBorder()),
                                  child: Text(_formatDate(_date)),
                                ),
                              );
                              final timeField = InkWell(
                                onTap: () async {
                                  final picked = await showTimePicker(context: context, initialTime: _time);
                                  if (picked != null) setState(() => _time = picked);
                                },
                                child: InputDecorator(
                                  decoration: const InputDecoration(labelText: 'Time *', border: OutlineInputBorder()),
                                  child: Text(_time.format(context)),
                                ),
                              );
                              final typeField = InputDecorator(
                                decoration: const InputDecoration(labelText: 'Type *', border: OutlineInputBorder()),
                                child: const Text('Regular', style: TextStyle(fontWeight: FontWeight.w700)),
                              );
                              final fyField = DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _financialYear,
                                decoration: const InputDecoration(labelText: 'Fin. Year *', border: OutlineInputBorder()),
                                items: {
                                  ...FiscalCalendar.recentFinancialYears(count: 3),
                                  if (_financialYear.isNotEmpty) _financialYear,
                                }.map((y) => DropdownMenuItem(value: y, child: Text(y))).toList(),
                                onChanged: (v) {
                                  if (v == null) return;
                                  final changed = v != _financialYear;
                                  setState(() => _financialYear = v);
                                  if (changed && !_isEditing) {
                                    _fetchNextGcNumber();
                                  }
                                },
                              );

                              if (isMobile) {
                                return Column(
                                  children: [
                                    godownField,
                                    const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        Expanded(child: dateField),
                                        const SizedBox(width: 10),
                                        Expanded(child: timeField),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        Expanded(child: typeField),
                                        const SizedBox(width: 10),
                                        Expanded(child: fyField),
                                      ],
                                    ),
                                  ],
                                );
                              }

                              return Row(
                                children: [
                                  Expanded(flex: 2, child: godownField),
                                  const SizedBox(width: 10),
                                  Expanded(child: dateField),
                                  const SizedBox(width: 10),
                                  Expanded(child: timeField),
                                  const SizedBox(width: 10),
                                  Expanded(child: typeField),
                                  const SizedBox(width: 10),
                                  Expanded(child: fyField),
                                ],
                              );
                            },
                          ),
                        );
                            if (!isMobile) return bookingCard;
                            final hasGodown = _defaultGodown.trim().isNotEmpty;
                            return _buildMobileAccordionSection(
                              title: 'BOOKING & GODOWN',
                              summary: hasGodown
                                  ? '${_defaultGodown.trim()} · ${_formatDate(_date)} · ${_type == 'Retail' ? 'Own Use' : (_type ?? 'Select Type')}'
                                  : 'Select Godown & Date (${_formatDate(_date)})',
                              isComplete: hasGodown,
                              isExpanded: _mobExpandBooking,
                              onToggle: () => setState(() => _mobExpandBooking = !_mobExpandBooking),
                              child: bookingCard,
                            );
                          },
                        ),

                        // Card 2: Consignor & Consignee (Smart Accordion on mobile, Side-by-Side on desktop)
                        Builder(
                          builder: (_) {
                            final consignorCard = _buildSwissCard(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _buildSectionHeader(
                                      'Consignor',
                                      Icons.business_outlined,
                                      kIndigo600,
                                      trailing: _buildPhoneToggleCheckbox(
                                        value: _showSenderPhone,
                                        onChanged: (v) => setState(() {
                                          _showSenderPhone = v;
                                          if (!v) _senderPhoneController.clear();
                                        }),
                                      ),
                                    ),
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: KeyedSubtree(
                                            key: ValueKey('cnor_auto_$_partyAutocompleteEpoch'),
                                            child: Autocomplete<Consignor>(
                                            displayStringForOption: (c) => c.name,
                                            initialValue: _selectedConsignor != null ? TextEditingValue(text: _selectedConsignor!.name) : TextEditingValue.empty,
                                            optionsBuilder: (TextEditingValue textEditingValue) {
                                              final q = textEditingValue.text.trim().toLowerCase();
                                              if (q.isEmpty) {
                                                return const Iterable<Consignor>.empty();
                                              }
                                              return _consignors.where((c) =>
                                                  c.group?.toUpperCase() != 'OWN_USE' &&
                                                  (c.name.toLowerCase().contains(q) ||
                                                      (c.gstin?.toLowerCase().contains(q) ?? false)));
                                            },
                                            onSelected: (Consignor selection) {
                                              setState(() {
                                                _selectedConsignor = selection;
                                                _senderPhoneController.clear();
                                                if (_selectedConsignee != null) _mobExpandParties = false;
                                              });
                                            },
                                            fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
                                              return TextFormField(
                                                controller: controller,
                                                focusNode: focusNode,
                                                autofocus: _selectedConsignor == null,
                                                textInputAction: TextInputAction.next,
                                                onFieldSubmitted: (_) => onFieldSubmitted(),
                                                decoration: const InputDecoration(
                                                  labelText: 'Search Consignor *',
                                                  border: OutlineInputBorder(),
                                                  prefixIcon: Icon(Icons.search, size: 18),
                                                  hintText: 'Type name or GSTIN (↑↓ + Enter)...',
                                                ),
                                                onChanged: (val) {
                                                  if (_selectedConsignor != null && val != _selectedConsignor!.name) {
                                                    setState(() => _selectedConsignor = null);
                                                  }
                                                },
                                              );
                                            },
                                            optionsViewBuilder: (context, onSelected, options) {
                                        final highlightedIndex = AutocompleteHighlightedOption.of(context);
                                        return Align(
                                          alignment: Alignment.topLeft,
                                          child: Material(
                                            elevation: 6.0,
                                            borderRadius: BorderRadius.circular(10),
                                            color: Colors.white,
                                            child: ConstrainedBox(
                                              constraints: BoxConstraints(maxHeight: 260, maxWidth: autocompleteMaxWidth),
                                              child: ListView.builder(
                                                padding: const EdgeInsets.symmetric(vertical: 4),
                                                shrinkWrap: true,
                                                itemCount: options.length,
                                                itemBuilder: (BuildContext context, int index) {
                                                  final Consignor option = options.elementAt(index);
                                                  final isHighlighted = index == highlightedIndex;
                                                  if (isHighlighted) {
                                                    WidgetsBinding.instance.addPostFrameCallback((_) {
                                                      if (context.mounted) {
                                                        Scrollable.ensureVisible(context, alignment: 0.5);
                                                      }
                                                    });
                                                  }
                                                  return InkWell(
                                                    onTap: () => onSelected(option),
                                                    child: Container(
                                                      color: isHighlighted ? kIndigo50 : Colors.transparent,
                                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                                      child: Column(
                                                        crossAxisAlignment: CrossAxisAlignment.start,
                                                        mainAxisSize: MainAxisSize.min,
                                                        children: [
                                                          Text(
                                                            option.name,
                                                            style: TextStyle(
                                                              fontSize: 13,
                                                              fontWeight: isHighlighted ? FontWeight.w800 : FontWeight.w600,
                                                              color: isHighlighted ? kIndigo700 : kSlate800,
                                                            ),
                                                          ),
                                                          if ((option.city?.isNotEmpty ?? false) || (option.gstin?.isNotEmpty ?? false))
                                                            Text(
                                                              [if (option.city?.isNotEmpty ?? false) option.city!, if (option.gstin?.isNotEmpty ?? false) option.gstin!].join(' • '),
                                                              style: const TextStyle(fontSize: 11, color: kSlate500),
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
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
                                          message: 'Quick Add Consignor',
                                          child: SizedBox(
                                            height: 50,
                                            child: OutlinedButton(
                                              onPressed: () => _openQuickAddPartyDialog(isConsignor: true),
                                              style: OutlinedButton.styleFrom(
                                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                                minimumSize: const Size(44, 50),
                                                foregroundColor: kIndigo700,
                                                backgroundColor: kIndigo50,
                                                side: const BorderSide(color: Color(0xFFC7D2FE)),
                                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                              ),
                                              child: const Icon(Icons.person_add_alt_1_rounded, size: 20),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (_showSenderPhone) ...[
                                      const SizedBox(height: 10),
                                      TextFormField(
                                        controller: _senderPhoneController,
                                        onChanged: (_) => setState(() {}),
                                        decoration: const InputDecoration(
                                          labelText: 'Sender Delivery Phone',
                                          hintText: 'Enter delivery mobile number',
                                          border: OutlineInputBorder(),
                                          prefixIcon: Icon(Icons.phone, size: 16),
                                        ),
                                        keyboardType: TextInputType.phone,
                                      ),
                                      if (_selectedConsignor != null)
                                        _buildDeliveryPhoneChips(
                                          phones: _selectedConsignor!.deliveryPhones,
                                          controller: _senderPhoneController,
                                        ),
                                    ],
                                    if (_selectedConsignor != null) ...[
                                      const SizedBox(height: 8),
                                      Container(
                                        width: double.infinity,
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF8FAFC),
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: const Color(0xFFE2E8F0)),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 6,
                                              crossAxisAlignment: WrapCrossAlignment.center,
                                              children: [
                                                if (_selectedConsignor?.city?.trim().isNotEmpty == true)
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                    decoration: BoxDecoration(
                                                      color: kIndigo50,
                                                      borderRadius: BorderRadius.circular(6),
                                                      border: Border.all(color: const Color(0xFFC7D2FE)),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        const Icon(Icons.location_city_rounded, size: 13, color: kIndigo600),
                                                        const SizedBox(width: 4),
                                                        Text(
                                                          _selectedConsignor!.city!.trim().toUpperCase(),
                                                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: kIndigo700),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                if (_selectedConsignor?.gstin?.trim().isNotEmpty == true)
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                                    decoration: BoxDecoration(
                                                      color: const Color(0xFFECFDF5),
                                                      borderRadius: BorderRadius.circular(6),
                                                      border: Border.all(color: const Color(0xFFA7F3D0)),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        const Icon(Icons.verified_rounded, size: 14, color: Color(0xFF059669)),
                                                        const SizedBox(width: 5),
                                                        Text(
                                                          _selectedConsignor!.gstin!.trim(),
                                                          style: const TextStyle(
                                                            fontSize: 13,
                                                            fontWeight: FontWeight.w800,
                                                            color: Color(0xFF047857),
                                                            fontFamily: 'monospace',
                                                            letterSpacing: 0.4,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  )
                                                else
                                                  const Text(
                                                    'No GSTIN',
                                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF94A3B8)),
                                                  ),
                                              ],
                                            ),
                                            if (_selectedConsignor?.address?.trim().isNotEmpty == true) ...[
                                              const SizedBox(height: 5),
                                              Row(
                                                children: [
                                                  const Icon(Icons.place_outlined, size: 14, color: Color(0xFF94A3B8)),
                                                  const SizedBox(width: 5),
                                                  Expanded(
                                                    child: Text(
                                                      _selectedConsignor!.address!.trim(),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569)),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            final consigneeCard = _buildSwissCard(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _buildSectionHeader(
                                      'Consignee',
                                      Icons.location_on_outlined,
                                      const Color(0xFF059669),
                                      trailing: _buildPhoneToggleCheckbox(
                                        value: _showReceiverPhone,
                                        onChanged: (v) => setState(() {
                                          _showReceiverPhone = v;
                                          if (!v) _receiverPhoneController.clear();
                                        }),
                                      ),
                                    ),
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: KeyedSubtree(
                                            key: ValueKey('cnee_auto_$_partyAutocompleteEpoch'),
                                            child: Autocomplete<Consignee>(
                                            displayStringForOption: (c) => c.name,
                                            initialValue: _selectedConsignee != null ? TextEditingValue(text: _selectedConsignee!.name) : TextEditingValue.empty,
                                            optionsBuilder: (TextEditingValue textEditingValue) {
                                              final q = textEditingValue.text.trim().toLowerCase();
                                              if (q.isEmpty) {
                                                return const Iterable<Consignee>.empty();
                                              }
                                              return _consignees.where((c) =>
                                                  c.group?.toUpperCase() != 'OWN_USE' &&
                                                  (c.name.toLowerCase().contains(q) ||
                                                      (c.gstin?.toLowerCase().contains(q) ?? false)));
                                            },
                                            onSelected: (Consignee selection) {
                                              setState(() {
                                                _selectedConsignee = selection;
                                                _receiverPhoneController.clear();
                                                if (_selectedConsignor != null) _mobExpandParties = false;
                                              });
                                            },
                                            fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
                                              return TextFormField(
                                                controller: controller,
                                                focusNode: focusNode,
                                                textInputAction: TextInputAction.next,
                                                onFieldSubmitted: (_) => onFieldSubmitted(),
                                                decoration: const InputDecoration(
                                                  labelText: 'Search Consignee *',
                                                  border: OutlineInputBorder(),
                                                  prefixIcon: Icon(Icons.search, size: 18),
                                                  hintText: 'Type name or GSTIN (↑↓ + Enter)...',
                                                ),
                                                onChanged: (val) {
                                                  if (_selectedConsignee != null && val != _selectedConsignee!.name) {
                                                    setState(() => _selectedConsignee = null);
                                                  }
                                                },
                                              );
                                            },
                                            optionsViewBuilder: (context, onSelected, options) {
                                        final highlightedIndex = AutocompleteHighlightedOption.of(context);
                                        return Align(
                                          alignment: Alignment.topLeft,
                                          child: Material(
                                            elevation: 6.0,
                                            borderRadius: BorderRadius.circular(10),
                                            color: Colors.white,
                                            child: ConstrainedBox(
                                              constraints: BoxConstraints(maxHeight: 260, maxWidth: autocompleteMaxWidth),
                                              child: ListView.builder(
                                                padding: const EdgeInsets.symmetric(vertical: 4),
                                                shrinkWrap: true,
                                                itemCount: options.length,
                                                itemBuilder: (BuildContext context, int index) {
                                                  final Consignee option = options.elementAt(index);
                                                  final isHighlighted = index == highlightedIndex;
                                                  if (isHighlighted) {
                                                    WidgetsBinding.instance.addPostFrameCallback((_) {
                                                      if (context.mounted) {
                                                        Scrollable.ensureVisible(context, alignment: 0.5);
                                                      }
                                                    });
                                                  }
                                                  return InkWell(
                                                    onTap: () => onSelected(option),
                                                    child: Container(
                                                      color: isHighlighted ? const Color(0xFFECFDF5) : Colors.transparent,
                                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                                      child: Column(
                                                        crossAxisAlignment: CrossAxisAlignment.start,
                                                        mainAxisSize: MainAxisSize.min,
                                                        children: [
                                                          Text(
                                                            option.name,
                                                            style: TextStyle(
                                                              fontSize: 13,
                                                              fontWeight: isHighlighted ? FontWeight.w800 : FontWeight.w600,
                                                              color: isHighlighted ? const Color(0xFF047857) : kSlate800,
                                                            ),
                                                          ),
                                                          if ((option.city?.isNotEmpty ?? false) || (option.gstin?.isNotEmpty ?? false))
                                                            Text(
                                                              [if (option.city?.isNotEmpty ?? false) option.city!, if (option.gstin?.isNotEmpty ?? false) option.gstin!].join(' • '),
                                                              style: const TextStyle(fontSize: 11, color: kSlate500),
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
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
                                          message: 'Quick Add Consignee',
                                          child: SizedBox(
                                            height: 50,
                                            child: OutlinedButton(
                                              onPressed: () => _openQuickAddPartyDialog(isConsignor: false),
                                              style: OutlinedButton.styleFrom(
                                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                                minimumSize: const Size(44, 50),
                                                foregroundColor: const Color(0xFF047857),
                                                backgroundColor: const Color(0xFFECFDF5),
                                                side: const BorderSide(color: Color(0xFFA7F3D0)),
                                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                              ),
                                              child: const Icon(Icons.person_add_alt_1_rounded, size: 20),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (_showReceiverPhone) ...[
                                      const SizedBox(height: 10),
                                      TextFormField(
                                        controller: _receiverPhoneController,
                                        onChanged: (_) => setState(() {}),
                                        decoration: const InputDecoration(
                                          labelText: 'Receiver Delivery Phone',
                                          hintText: 'Enter delivery mobile number',
                                          border: OutlineInputBorder(),
                                          prefixIcon: Icon(Icons.phone, size: 16),
                                        ),
                                        keyboardType: TextInputType.phone,
                                      ),
                                      if (_selectedConsignee != null)
                                        _buildDeliveryPhoneChips(
                                          phones: _selectedConsignee!.deliveryPhones,
                                          controller: _receiverPhoneController,
                                        ),
                                    ],
                                    if (_selectedConsignee != null) ...[
                                      const SizedBox(height: 8),
                                      Container(
                                        width: double.infinity,
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF8FAFC),
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: const Color(0xFFE2E8F0)),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 6,
                                              crossAxisAlignment: WrapCrossAlignment.center,
                                              children: [
                                                if (_selectedConsignee?.city?.trim().isNotEmpty == true)
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                    decoration: BoxDecoration(
                                                      color: const Color(0xFFECFDF5),
                                                      borderRadius: BorderRadius.circular(6),
                                                      border: Border.all(color: const Color(0xFFA7F3D0)),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        const Icon(Icons.location_city_rounded, size: 13, color: Color(0xFF059669)),
                                                        const SizedBox(width: 4),
                                                        Text(
                                                          _selectedConsignee!.city!.trim().toUpperCase(),
                                                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF047857)),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                if (_selectedConsignee?.gstin?.trim().isNotEmpty == true)
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                                    decoration: BoxDecoration(
                                                      color: const Color(0xFFECFDF5),
                                                      borderRadius: BorderRadius.circular(6),
                                                      border: Border.all(color: const Color(0xFFA7F3D0)),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        const Icon(Icons.verified_rounded, size: 14, color: Color(0xFF059669)),
                                                        const SizedBox(width: 5),
                                                        Text(
                                                          _selectedConsignee!.gstin!.trim(),
                                                          style: const TextStyle(
                                                            fontSize: 13,
                                                            fontWeight: FontWeight.w800,
                                                            color: Color(0xFF047857),
                                                            fontFamily: 'monospace',
                                                            letterSpacing: 0.4,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  )
                                                else
                                                  const Text(
                                                    'No GSTIN',
                                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF94A3B8)),
                                                  ),
                                              ],
                                            ),
                                            if (_selectedConsignee?.address?.trim().isNotEmpty == true) ...[
                                              const SizedBox(height: 5),
                                              Row(
                                                children: [
                                                  const Icon(Icons.place_outlined, size: 14, color: Color(0xFF94A3B8)),
                                                  const SizedBox(width: 5),
                                                  Expanded(
                                                    child: Text(
                                                      _selectedConsignee!.address!.trim(),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569)),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            if (isMobile) {
                              final bothSelected = _selectedConsignor != null && _selectedConsignee != null;
                              final partySummary = bothSelected
                                  ? '${_selectedConsignor!.name} → ${_selectedConsignee!.name}'
                                  : _selectedConsignor != null
                                      ? '${_selectedConsignor!.name} → Select Consignee'
                                      : 'Select Consignor & Consignee';
                              return _buildMobileAccordionSection(
                                title: bothSelected ? 'PARTIES (READY)' : 'PARTIES',
                                summary: partySummary,
                                isComplete: bothSelected,
                                isExpanded: _mobExpandParties,
                                onToggle: () => setState(() => _mobExpandParties = !_mobExpandParties),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    consignorCard,
                                    consigneeCard,
                                  ],
                                ),
                              );
                            }
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: consignorCard),
                                const SizedBox(width: 16),
                                Expanded(child: consigneeCard),
                              ],
                            );
                          },
                        ),

                        // Full-Width Visual Route & Transhipment Strip (Option 2)
                        Builder(
                          builder: (context) {
                            final fromCity = (_selectedConsignor?.city?.trim().isNotEmpty == true)
                                ? _selectedConsignor!.city!.trim().toUpperCase()
                                : 'SIVAKASI';
                            final toCity = (_selectedConsignee?.city?.trim().isNotEmpty == true)
                                ? _selectedConsignee!.city!.trim().toUpperCase()
                                : 'DESTINATION';
                            final hubText = _transhipmentHubController.text.trim().toUpperCase();
                            final freightUpto = _isTranshipment
                                ? (hubText.isNotEmpty ? hubText : 'ENTER HUB')
                                : toCity;

                            final routeStrip = Container(
                              width: double.infinity,
                              margin: const EdgeInsets.only(bottom: 14),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: _isTranshipment
                                    ? const Color(0xFFFFFBEB)
                                    : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: _isTranshipment
                                      ? const Color(0xFFF59E0B)
                                      : const Color(0xFFCBD5E1),
                                ),
                              ),
                              child: Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                alignment: WrapAlignment.spaceBetween,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      // FROM Node
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: const Color(0xFFCBD5E1)),
                                        ),
                                        child: Text(
                                          'FROM: $fromCity',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                      ),
                                      const Icon(Icons.arrow_forward_rounded, size: 16, color: Color(0xFF94A3B8)),
                                      // Segmented Direct | Via Hub Toggle
                                      Container(
                                        padding: const EdgeInsets.all(3),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFE2E8F0),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            InkWell(
                                              borderRadius: BorderRadius.circular(6),
                                              onTap: () => setState(() => _isTranshipment = false),
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                                                decoration: BoxDecoration(
                                                  color: !_isTranshipment ? const Color(0xFF059669) : Colors.transparent,
                                                  borderRadius: BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  'Direct',
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: !_isTranshipment ? Colors.white : const Color(0xFF475569),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 3),
                                            InkWell(
                                              borderRadius: BorderRadius.circular(6),
                                              onTap: () => setState(() => _isTranshipment = true),
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                                                decoration: BoxDecoration(
                                                  color: _isTranshipment ? const Color(0xFFD97706) : Colors.transparent,
                                                  borderRadius: BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  'Via Hub',
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: _isTranshipment ? Colors.white : const Color(0xFF475569),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (_isTranshipment) ...[
                                        const Icon(Icons.arrow_forward_rounded, size: 16, color: Color(0xFFD97706)),
                                        SizedBox(
                                          width: 190,
                                          child: CityAutocompleteField(
                                            controller: _transhipmentHubController,
                                            hubsFirst: true,
                                            onChanged: (_) => setState(() {}),
                                            onSelected: (_) => setState(() {}),
                                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                                            decoration: const InputDecoration(
                                              hintText: 'Via Hub * (e.g. HUBBALLI)',
                                              isDense: true,
                                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                              filled: true,
                                              fillColor: Colors.white,
                                              border: OutlineInputBorder(),
                                              prefixIcon: Icon(Icons.hub_outlined, size: 15, color: Color(0xFFD97706)),
                                            ),
                                          ),
                                        ),
                                        SizedBox(
                                          width: 195,
                                          child: TextFormField(
                                            controller: _transhipmentTransportController,
                                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                                            decoration: const InputDecoration(
                                              hintText: 'Onward Transport (Opt)',
                                              isDense: true,
                                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                              filled: true,
                                              fillColor: Colors.white,
                                              border: OutlineInputBorder(),
                                              prefixIcon: Icon(Icons.local_shipping_outlined, size: 15, color: Color(0xFF64748B)),
                                            ),
                                          ),
                                        ),
                                      ],
                                      const Icon(Icons.arrow_forward_rounded, size: 16, color: Color(0xFF94A3B8)),
                                      // TO Node
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: const Color(0xFFCBD5E1)),
                                        ),
                                        child: Text(
                                          'TO: $toCity',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  // Right Live Freight Upto Pill
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: _isTranshipment
                                          ? const Color(0xFFFEF3C7)
                                          : const Color(0xFFE2E8F0).withValues(alpha: 0.65),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: _isTranshipment
                                            ? const Color(0xFFF59E0B)
                                            : const Color(0xFFCBD5E1),
                                      ),
                                    ),
                                    child: Text(
                                      'Freight Upto: $freightUpto',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                        color: _isTranshipment
                                            ? const Color(0xFF92400E)
                                            : const Color(0xFF334155),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                            if (!isMobile) return routeStrip;
                            final routeComplete = _selectedConsignee != null &&
                                (!_isTranshipment || hubText.isNotEmpty);
                            return _buildMobileAccordionSection(
                              title: 'ROUTE & HUB',
                              summary: _isTranshipment
                                  ? '$fromCity → $toCity (VIA ${hubText.isNotEmpty ? hubText : 'HUB'})'
                                  : '$fromCity → $toCity (Direct)',
                              isComplete: routeComplete,
                              isExpanded: _mobExpandRoute,
                              onToggle: () => setState(() => _mobExpandRoute = !_mobExpandRoute),
                              child: routeStrip,
                            );
                          },
                        ),

                        // Card 3: Goods & Invoice Details (Left-to-Right flow + optional Split Godowns)
                        _buildSwissCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Row(
                                    children: [
                                      Icon(Icons.inventory_2_outlined, size: 16, color: kAmber600),
                                      SizedBox(width: 6),
                                      Text(
                                        'Goods & Invoice Details',
                                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: kSlate800),
                                      ),
                                    ],
                                  ),
                                  ExcludeFocusTraversal(
                                    child: InkWell(
                                      onTap: () => setState(() => _splitGodowns = !_splitGodowns),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: _splitGodowns ? kIndigo50 : const Color(0xFFF8FAFC),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: _splitGodowns ? const Color(0xFFC7D2FE) : const Color(0xFFE2E8F0)),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              _splitGodowns ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                              size: 14,
                                              color: _splitGodowns ? kIndigo600 : const Color(0xFF64748B),
                                            ),
                                            const SizedBox(width: 5),
                                            Text(
                                              'Split Godowns per Row',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: _splitGodowns ? kIndigo700 : const Color(0xFF64748B),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              // Left-aligned Invoice Row (2x2 on mobile, 4-col on desktop)
                              Builder(
                                builder: (_) {
                                  final invNoField = TextFormField(
                                    controller: _invoiceNumberController,
                                    textInputAction: TextInputAction.next,
                                    decoration: const InputDecoration(labelText: 'Invoice No', border: OutlineInputBorder()),
                                  );
                                  final invDateField = InkWell(
                                    onTap: () async {
                                      final picked = await showDatePicker(context: context, initialDate: _invoiceDate, firstDate: DateTime(2025), lastDate: DateTime(2030));
                                      if (picked != null) setState(() => _invoiceDate = picked);
                                    },
                                    child: InputDecorator(
                                      decoration: const InputDecoration(labelText: 'Invoice Date', border: OutlineInputBorder()),
                                      child: Text(_formatDate(_invoiceDate)),
                                    ),
                                  );
                                  final invValField = TextFormField(
                                    controller: _invoiceValueController,
                                    textInputAction: TextInputAction.next,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Invoice Value ₹',
                                      border: OutlineInputBorder(),
                                      filled: true,
                                      fillColor: kAmber50,
                                    ),
                                  );
                                  final pvtMarkField = TextFormField(
                                    controller: _privateMarkController,
                                    textInputAction: TextInputAction.next,
                                    decoration: const InputDecoration(labelText: 'Weight / Private Mark', border: OutlineInputBorder()),
                                  );

                                  if (isMobile) {
                                    return Column(
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(child: invNoField),
                                            const SizedBox(width: 10),
                                            Expanded(child: invDateField),
                                          ],
                                        ),
                                        const SizedBox(height: 10),
                                        Row(
                                          children: [
                                            Expanded(child: invValField),
                                            const SizedBox(width: 10),
                                            Expanded(child: pvtMarkField),
                                          ],
                                        ),
                                      ],
                                    );
                                  }

                                  return Row(
                                    children: [
                                      Expanded(flex: 2, child: invNoField),
                                      const SizedBox(width: 10),
                                      Expanded(flex: 2, child: invDateField),
                                      const SizedBox(width: 10),
                                      Expanded(flex: 2, child: invValField),
                                      const SizedBox(width: 10),
                                      Expanded(flex: 2, child: pvtMarkField),
                                    ],
                                  );
                                },
                              ),
                              const SizedBox(height: 10),
                              Builder(
                                builder: (context) {
                                  final dynamic rawItems = _fetchedEwbDetails?['itemList'] ??
                                      (_fetchedEwbDetails?['rawData'] is Map
                                          ? (_fetchedEwbDetails!['rawData'] as Map)['itemList']
                                          : null);
                                  final List<dynamic> ewbItems = rawItems is List ? rawItems : const [];
                                  if (ewbItems.isEmpty) return const SizedBox.shrink();
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 10),
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(colors: [kIndigo50, kViolet50]),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: kIndigo100),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                              decoration: BoxDecoration(
                                                gradient: const LinearGradient(colors: [kIndigo600, Color(0xFF7C3AED)]),
                                                borderRadius: BorderRadius.circular(5),
                                              ),
                                              child: const Text(
                                                '✨ EWB DATA AUTO-FILLED',
                                                style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 0.4),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            const Text(
                                              'Type actual physical packages below.',
                                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: kIndigo700),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        ...ewbItems.asMap().entries.map((entry) {
                                          final idx = entry.key;
                                          final item = entry.value is Map ? entry.value as Map : const {};
                                          final qty = (item['quantity'] ?? '').toString().trim();
                                          final unit = (item['qtyUnit'] ?? '').toString().trim();
                                          final name = (item['productName'] ?? item['productDesc'] ?? '-').toString().trim();
                                          final hsn = (item['hsnCode'] ?? '').toString().trim();
                                          return Padding(
                                            padding: const EdgeInsets.only(top: 3),
                                            child: Row(
                                              children: [
                                                Text(
                                                  '• EWB Item ${idx + 1}: ',
                                                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: kIndigo700),
                                                ),
                                                if (qty.isNotEmpty || unit.isNotEmpty) ...[
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                                    decoration: BoxDecoration(
                                                      color: Colors.white.withValues(alpha: 0.8),
                                                      borderRadius: BorderRadius.circular(4),
                                                      border: Border.all(color: kIndigo100),
                                                    ),
                                                    child: Text(
                                                      '$qty $unit'.trim(),
                                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kIndigo700),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                ],
                                                Expanded(
                                                  child: Text(
                                                    name,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: kIndigo600),
                                                  ),
                                                ),
                                                if (hsn.isNotEmpty) ...[
                                                  const SizedBox(width: 8),
                                                  Text(
                                                    '(HSN: $hsn)',
                                                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: kSlate500),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          );
                                        }),
                                      ],
                                    ),
                                  );
                                },
                              ),
                              // Grid Table Header (Desktop only; mobile uses stacked item cards)
                              if (!isMobile)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                  margin: const EdgeInsets.only(bottom: 8),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: const Color(0xFFE2E8F0)),
                                  ),
                                  child: Row(
                                    children: [
                                      const Expanded(flex: 1, child: Text('QTY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF475569), letterSpacing: 0.5))),
                                      const SizedBox(width: 8),
                                      const Expanded(flex: 2, child: Text('UNIT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF475569), letterSpacing: 0.5))),
                                      const SizedBox(width: 8),
                                      const Expanded(flex: 3, child: Text('UNIT DESC', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF475569), letterSpacing: 0.5))),
                                      const SizedBox(width: 8),
                                      const Expanded(flex: 1, child: Text('HSN', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF475569), letterSpacing: 0.5))),
                                      if (_splitGodowns) ...[
                                        const SizedBox(width: 8),
                                        const Expanded(flex: 2, child: Text('GODOWN *', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF475569), letterSpacing: 0.5))),
                                      ],
                                      const SizedBox(width: 8),
                                      const Expanded(flex: 4, child: Text('DESCRIPTION OF GOODS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF475569), letterSpacing: 0.5))),
                                      const SizedBox(width: 72),
                                    ],
                                  ),
                                ),
                              // Grid Rows (Mobile Cards vs Desktop Row)
                              ..._itemRows.asMap().entries.map((entry) {
                                final index = entry.key;
                                final row = entry.value;
                                final availableCategories = _unitHierarchy.keys.toList();
                                final availableSubUnits = _unitHierarchy[row.unitCategory] ?? [];
                                final unitBadge = _buildUnitBadge(row.units);

                                final qtyField = TextFormField(
                                  controller: row.articlesController,
                                  decoration: InputDecoration(
                                    labelText: isMobile ? 'Qty *' : null,
                                    hintText: '0',
                                    border: const OutlineInputBorder(),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                                  ),
                                  keyboardType: TextInputType.number,
                                  onChanged: (_) => setState(() {}),
                                );
                                final unitCatField = DropdownButtonFormField<String>(
                                  isExpanded: true,
                                  value: availableCategories.contains(row.unitCategory)
                                      ? row.unitCategory
                                      : (availableCategories.isNotEmpty ? availableCategories.first : null),
                                  decoration: InputDecoration(
                                    labelText: isMobile ? 'Unit' : null,
                                    border: const OutlineInputBorder(),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                                  ),
                                  items: availableCategories.map((cat) => DropdownMenuItem(
                                    value: cat,
                                    child: Text(cat, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                                  )).toList(),
                                  onChanged: (newCat) {
                                    if (newCat == null) return;
                                    setState(() {
                                      row.unitCategory = newCat;
                                      final subOptions = _unitHierarchy[newCat] ?? [];
                                      final defaultItem = subOptions.isNotEmpty ? subOptions.first : null;
                                      if (defaultItem != null) {
                                        row.units = defaultItem.description;
                                        row.hsnController.text = defaultItem.hsn ?? '';
                                        row.descriptionController.text = defaultItem.goodsDesc ?? '';
                                      }
                                    });
                                  },
                                );
                                final subUnitField = DropdownButtonFormField<String>(
                                  isExpanded: true,
                                  value: availableSubUnits.any((u) => u.description == row.units)
                                      ? row.units
                                      : (availableSubUnits.isNotEmpty ? availableSubUnits.first.description : null),
                                  decoration: InputDecoration(
                                    labelText: isMobile ? 'Unit Desc' : null,
                                    border: const OutlineInputBorder(),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                                  ),
                                  items: availableSubUnits.map((u) => DropdownMenuItem(
                                    value: u.description,
                                    child: Text(u.description, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                                  )).toList(),
                                  onChanged: (newUnit) {
                                    if (newUnit == null) return;
                                    setState(() {
                                      row.units = newUnit;
                                      final match = availableSubUnits.firstWhere(
                                        (u) => u.description == newUnit,
                                        orElse: () => availableSubUnits.first,
                                      );
                                      row.hsnController.text = match.hsn ?? '';
                                      row.descriptionController.text = match.goodsDesc ?? '';
                                    });
                                  },
                                );
                                final hsnField = TextFormField(
                                  controller: row.hsnController,
                                  decoration: InputDecoration(
                                    labelText: isMobile ? 'HSN' : null,
                                    border: const OutlineInputBorder(),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                                  ),
                                );
                                final splitGodownField = Builder(
                                  builder: (_) {
                                    final rowVal = row.godownController.text.trim();
                                    final rowOptions = <String>[
                                      ..._godownNames,
                                      if (rowVal.isNotEmpty && !_godownNames.contains(rowVal)) rowVal,
                                    ];
                                    return DropdownButtonFormField<String>(
                                      isExpanded: true,
                                      value: rowOptions.contains(rowVal) ? rowVal : null,
                                      hint: const Text(
                                        'Bay *',
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 12, color: Color(0xFFDC2626)),
                                      ),
                                      decoration: InputDecoration(
                                        labelText: isMobile ? 'Godown *' : null,
                                        border: const OutlineInputBorder(),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                                      ),
                                      validator: (val) =>
                                          (val == null || val.trim().isEmpty) ? 'Required' : null,
                                      items: rowOptions
                                          .map((g) => DropdownMenuItem(
                                                value: g,
                                                child: Text(
                                                  g,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontSize: 12),
                                                ),
                                              ))
                                          .toList(),
                                      onChanged: (val) {
                                        setState(() {
                                          row.godownController.text = val ?? '';
                                        });
                                      },
                                    );
                                  },
                                );
                                final descField = Row(
                                  children: [
                                    Expanded(
                                      child: TextFormField(
                                        controller: row.descriptionController,
                                        decoration: InputDecoration(
                                          labelText: isMobile ? 'Description of Goods' : null,
                                          border: const OutlineInputBorder(),
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                                        ),
                                      ),
                                    ),
                                    if (unitBadge != null) ...[
                                      const SizedBox(width: 6),
                                      unitBadge,
                                    ],
                                  ],
                                );
                                final actionIcons = Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      icon: const Icon(Icons.add_circle, color: kIndigo600, size: 26),
                                      onPressed: _addItemRow,
                                    ),
                                    const SizedBox(width: 8),
                                    IconButton(
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      icon: Icon(Icons.remove_circle, color: _itemRows.length > 1 ? kRose600 : kSlate300, size: 26),
                                      onPressed: _itemRows.length > 1 ? () => _removeItemRow(index) : null,
                                    ),
                                  ],
                                );

                                if (isMobile) {
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 10),
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: const Color(0xFFE2E8F0)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(
                                              'Item #${index + 1}',
                                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF475569)),
                                            ),
                                            actionIcons,
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Expanded(flex: 2, child: qtyField),
                                            const SizedBox(width: 8),
                                            Expanded(flex: 3, child: unitCatField),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Expanded(flex: 3, child: subUnitField),
                                            const SizedBox(width: 8),
                                            Expanded(flex: 2, child: hsnField),
                                          ],
                                        ),
                                        if (_splitGodowns) ...[
                                          const SizedBox(height: 8),
                                          splitGodownField,
                                        ],
                                        const SizedBox(height: 8),
                                        descField,
                                      ],
                                    ),
                                  );
                                }

                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8.0),
                                  child: Row(
                                    children: [
                                      Expanded(flex: 1, child: qtyField),
                                      const SizedBox(width: 8),
                                      Expanded(flex: 2, child: unitCatField),
                                      const SizedBox(width: 8),
                                      Expanded(flex: 3, child: subUnitField),
                                      const SizedBox(width: 8),
                                      Expanded(flex: 1, child: hsnField),
                                      if (_splitGodowns) ...[
                                        const SizedBox(width: 8),
                                        Expanded(flex: 2, child: splitGodownField),
                                      ],
                                      const SizedBox(width: 8),
                                      Expanded(flex: 4, child: descField),
                                      const SizedBox(width: 8),
                                      SizedBox(width: 72, child: actionIcons),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),

                        // Card 4: Freight Details
                        _buildSwissCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildSectionHeader('Freight Details', Icons.local_shipping_outlined, Colors.teal),
                              Builder(
                                builder: (_) {
                                  final fixedField = DropdownButtonFormField<String>(
                                    isExpanded: true,
                                    value: _freightFixed,
                                    decoration: const InputDecoration(labelText: 'Freight Fixed *', border: OutlineInputBorder()),
                                    items: ['Yes', 'No'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                                    onChanged: (val) => setState(() {
                                      _freightFixed = val!;
                                      if (!_showRateBox) _freightController.clear();
                                      if (_freightFixed == 'Yes') _advancePaidController.clear();
                                    }),
                                  );
                                  final typeField = DropdownButtonFormField<String>(
                                    isExpanded: true,
                                    value: _freightType,
                                    decoration: const InputDecoration(labelText: 'Freight Type *', border: OutlineInputBorder()),
                                    items: {
                                      'To Pay',
                                      'Paid',
                                      'T.B.B.',
                                      if (_freightType.isNotEmpty) _freightType,
                                    }.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                                    onChanged: (val) => setState(() {
                                      _freightType = val!;
                                      if (!_showRateBox) _freightController.clear();
                                      if (_freightFixed == 'Yes') _advancePaidController.clear();
                                    }),
                                  );
                                  final rateField = TextFormField(
                                    controller: _freightController,
                                    decoration: InputDecoration(labelText: _freightLabel, border: const OutlineInputBorder()),
                                    keyboardType: TextInputType.number,
                                    onChanged: (_) => setState(() {}),
                                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                  );
                                  final totalField = TextFormField(
                                    key: ValueKey('tf_$_calculatedTotalFreight'),
                                    initialValue: _calculatedTotalFreight.toStringAsFixed(2),
                                    decoration: const InputDecoration(
                                      labelText: 'Total Freight',
                                      prefixText: '₹ ',
                                      border: OutlineInputBorder(),
                                      fillColor: Color(0xFFF8FAFC),
                                      filled: true,
                                    ),
                                    style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                                    readOnly: true,
                                  );
                                  final advField = TextFormField(
                                    controller: _advancePaidController,
                                    decoration: const InputDecoration(
                                      labelText: 'Advance Paid',
                                      prefixText: '₹ ',
                                      border: OutlineInputBorder(),
                                    ),
                                    keyboardType: TextInputType.number,
                                    onChanged: (_) => setState(() {}),
                                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                    validator: (v) {
                                      final adv = double.tryParse(v ?? '') ?? 0;
                                      if (adv > _calculatedTotalFreight) return 'Exceeds total';
                                      return null;
                                    },
                                  );
                                  final balField = TextFormField(
                                    key: ValueKey('bal_$_calculatedBalance'),
                                    initialValue: _calculatedBalance.toStringAsFixed(2),
                                    decoration: const InputDecoration(
                                      labelText: 'Balance Freight',
                                      prefixText: '₹ ',
                                      border: OutlineInputBorder(),
                                      fillColor: Color(0xFFEFF6FF),
                                      filled: true,
                                    ),
                                    style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF2563EB)),
                                    readOnly: true,
                                  );

                                  if (isMobile) {
                                    return Column(
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(child: fixedField),
                                            const SizedBox(width: 10),
                                            Expanded(child: typeField),
                                          ],
                                        ),
                                        if (_showRateBox) ...[
                                          const SizedBox(height: 10),
                                          rateField,
                                        ],
                                        if (_showTotalAdvBalBox) ...[
                                          const SizedBox(height: 10),
                                          Row(
                                            children: [
                                              Expanded(child: totalField),
                                              const SizedBox(width: 10),
                                              Expanded(child: advField),
                                            ],
                                          ),
                                          const SizedBox(height: 10),
                                          balField,
                                        ],
                                      ],
                                    );
                                  }

                                  return Row(
                                    children: [
                                      Expanded(child: fixedField),
                                      const SizedBox(width: 16),
                                      Expanded(child: typeField),
                                      const SizedBox(width: 16),
                                      if (_showRateBox) Expanded(child: rateField),
                                      if (_showRateBox) const SizedBox(width: 16),
                                      if (_showTotalAdvBalBox) ...[
                                        Expanded(child: totalField),
                                        const SizedBox(width: 16),
                                        Expanded(child: advField),
                                        const SizedBox(width: 16),
                                        Expanded(child: balField),
                                      ],
                                    ],
                                  );
                                },
                              ),
                              const SizedBox(height: 8),
                              Text(_freightNote, style: const TextStyle(color: kSlate500, fontStyle: FontStyle.italic, fontSize: 12)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        ),
      ),

          // 3. Action Footer Sticky (2-row thumb-friendly on mobile, single row on desktop)
          Container(
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 20, vertical: isMobile ? 8 : 10),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
              boxShadow: [
                BoxShadow(color: Color(0x0A0F172A), blurRadius: 10, offset: Offset(0, -3)),
              ],
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Builder(
                  builder: (_) {
                    final remarksField = TextFormField(
                      controller: _remarksController,
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: 'Remarks / Freight Note',
                        labelStyle: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        prefixIcon: const Icon(Icons.note_alt_outlined, size: 16, color: Color(0xFF94A3B8)),
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: kIndigo600, width: 1.5)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      ),
                    );
                    final clearBtn = OutlinedButton(
                      onPressed: _clearForm,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF64748B),
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                        padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 14, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      child: const Text('Clear', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                    );
                    final previewBtn = OutlinedButton.icon(
                      icon: const Icon(Icons.visibility_outlined, size: 15, color: kIndigo600),
                      label: const Text('Preview', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F172A))),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF0F172A),
                        backgroundColor: const Color(0xFFF8FAFC),
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                        padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 12, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: _showPreviewDialog,
                    );
                    final isOwnUse = _type == 'Retail';
                    final saveBtn = Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: isOwnUse
                              ? const [Color(0xFF059669), Color(0xFF047857)]
                              : const [kIndigo600, kIndigo700],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: [
                          BoxShadow(
                            color: (isOwnUse ? const Color(0xFF059669) : kIndigo600).withValues(alpha: 0.35),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.check_circle_outline_rounded, size: 17, color: Colors.white),
                        label: Text(
                          _isEditing
                              ? (isOwnUse ? 'Update Own Use' : 'Update GC')
                              : (isOwnUse ? 'Save Own Use' : 'Save Regular GC'),
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          shadowColor: Colors.transparent,
                          padding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 18, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: _isSubmitting ? null : _saveGC,
                      ),
                    );

                    if (isMobile) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          remarksField,
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'TOTAL (${_freightType.toUpperCase()}) · $_tallyTotal PKGS',
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF64748B),
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                  Text(
                                    '₹${_calculatedTotalFreight.toStringAsFixed(0)}',
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                onPressed: _clearForm,
                                tooltip: 'Clear Form',
                                style: IconButton.styleFrom(
                                  backgroundColor: const Color(0xFFF1F5F9),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                icon: const Icon(Icons.refresh_rounded, size: 19, color: Color(0xFF64748B)),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                onPressed: _showPreviewDialog,
                                tooltip: 'Preview GC',
                                style: IconButton.styleFrom(
                                  backgroundColor: const Color(0xFFEEF2FF),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                icon: const Icon(Icons.visibility_outlined, size: 19, color: kIndigo600),
                              ),
                              const SizedBox(width: 8),
                              Expanded(child: saveBtn),
                            ],
                          ),
                        ],
                      );
                    }

                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(flex: 3, child: remarksField),
                        const SizedBox(width: 14),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildTallyItem('TOTAL', _tallyTotal.toString(), kIndigo600, Icons.inventory_2_rounded),
                            const SizedBox(width: 6),
                            _buildTallyItem('BOXES', _tallyBoxes.toString(), const Color(0xFF059669), Icons.all_inbox_rounded),
                            const SizedBox(width: 6),
                            _buildTallyItem('BUNDLES', _tallyBundles.toString(), const Color(0xFFD97706), Icons.layers_rounded),
                            const SizedBox(width: 6),
                            _buildTallyItem('BAGS', _tallyBags.toString(), const Color(0xFFE11D48), Icons.shopping_bag_rounded),
                          ],
                        ),
                        const SizedBox(width: 14),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            clearBtn,
                            const SizedBox(width: 8),
                            previewBtn,
                            const SizedBox(width: 8),
                            saveBtn,
                          ],
                        ),
                      ],
                    );
                  },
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

  // ===========================================================================
  // MOBILE E2: SMART ACCORDION HEADER, EWB HERO & COLLAPSIBLE SECTIONS
  // ===========================================================================
  Widget _buildMobileE2Header() {
    final bool isAp = _companyMode == 'A';
    final String prefix = isAp ? 'AP-' : 'BELL-';
    final String displayGc = (_gcNumber.startsWith('AP-') ||
            _gcNumber.startsWith('BELL-') ||
            _gcNumber.startsWith('RET-') ||
            _gcNumber == 'Loading...' ||
            _gcNumber == 'ERROR')
        ? _gcNumber
        : '$prefix$_gcNumber';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Row(
        children: [
          if (!_isEditing) ...[
            InkWell(
              onTap: _exitToTypeGate,
              borderRadius: BorderRadius.circular(8),
              child: const Padding(
                padding: EdgeInsets.all(6),
                child: Icon(Icons.arrow_back_rounded, size: 19, color: Color(0xFF334155)),
              ),
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      displayGc,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: isAp ? kIndigo700 : const Color(0xFF047857),
                        fontFamily: 'monospace',
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: isAp ? kIndigo50 : const Color(0xFFD1FAE5),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        isAp ? 'AP' : 'BELL',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: isAp ? kIndigo700 : const Color(0xFF047857),
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  '${_formatDate(_date)} · FY $_financialYear',
                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
          if (!_isEditing)
            Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final opt in const [('A', 'AP'), ('B', 'BELL')])
                    InkWell(
                      onTap: () {
                        if (_companyMode == opt.$1) return;
                        if (_fetchedEwbDetails != null) {
                          _showEwbCompanyMismatchDialog(
                            ewbCompany: opt.$1 == 'A' ? 'BELL' : 'AP',
                            targetCompany: opt.$2,
                          );
                          return;
                        }
                        setState(() {
                          _companyMode = opt.$1;
                          _fetchNextGcNumber();
                        });
                      },
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: _companyMode == opt.$1 ? Colors.white : Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          opt.$2,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: _companyMode == opt.$1 ? kIndigo700 : const Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Recent GCs',
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            padding: const EdgeInsets.all(6),
            style: IconButton.styleFrom(
              backgroundColor: const Color(0xFFF8FAFC),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            icon: const Icon(Icons.history_rounded, size: 17, color: kIndigo600),
            onPressed: () {
              _loadRecentGcs();
              _scaffoldKey.currentState?.openEndDrawer();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMobileE2EwbHero() {
    final bool hasEwb = _fetchedEwbDetails != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1E1B4B), Color(0xFF312E81), Color(0xFF4338CA)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF312E81).withValues(alpha: 0.22),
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
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.qr_code_scanner_rounded, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasEwb ? 'E-Way Bill Applied ✓' : 'Scan / Fetch E-Way Bill',
                      style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w900),
                    ),
                    Text(
                      hasEwb
                          ? 'EWB ${_ewbNumberController.text.trim()} · Parties auto-filled'
                          : 'Auto-fills Parties, Route & Invoice',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFFC7D2FE), fontSize: 10.5, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              InkWell(
                onTap: () async {
                  final scanned = await BarcodeScannerModal.show(
                    context,
                    title: 'Scan E-Way Bill',
                    subtitle: 'Scan 12-digit EWB barcode or QR code',
                  );
                  if (scanned != null && scanned.isNotEmpty && mounted) {
                    _ewbNumberController.text = scanned;
                    _fetchEwbDetails();
                  }
                },
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'SCAN',
                    style: TextStyle(color: Color(0xFF312E81), fontSize: 11, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 36,
                  child: TextFormField(
                    controller: _ewbNumberController,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      hintText: 'Enter 12-digit EWB No…',
                      hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                    ),
                    onChanged: (val) {
                      final fetchedNo = (_fetchedEwbDetails?['ewayBillNo'] ?? _fetchedEwbDetails?['ewbNo'])?.toString().trim() ?? '';
                      if (_fetchedEwbDetails != null && val.trim() != fetchedNo) {
                        setState(() => _fetchedEwbDetails = null);
                      }
                    },
                    onFieldSubmitted: (_) => _fetchEwbDetails(),
                  ),
                ),
              ),
              const SizedBox(width: 7),
              SizedBox(
                height: 36,
                child: ElevatedButton(
                  onPressed: _fetchEwbDetails,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF38BDF8),
                    foregroundColor: const Color(0xFF0F172A),
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: const Text('Fetch', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMobileAccordionSection({
    required String title,
    required String summary,
    required bool isComplete,
    required bool isExpanded,
    required VoidCallback onToggle,
    required Widget child,
  }) {
    if (!isExpanded) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: isComplete ? const Color(0xFFF0FDF4) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isComplete ? const Color(0xFFBBF7D0) : const Color(0xFFE2E8F0),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isComplete ? '✓ $title' : title,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                            color: isComplete ? const Color(0xFF059669) : const Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: const Text(
                      'Edit',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: kIndigo600),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isComplete ? '✓ $title' : title,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: isComplete ? const Color(0xFF059669) : kIndigo600,
                      letterSpacing: 0.6,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: isComplete ? const Color(0xFFECFDF5) : const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      isComplete ? 'Done ▴' : 'Hide ▴',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: isComplete ? const Color(0xFF059669) : kIndigo600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }

  void _selectGcType(String type) {
    final bool switchToBell = type == 'Retail' && !_isEditing && _fetchedEwbDetails == null && _companyMode != 'B';
    final bool switchToAp = type == 'Regular' && !_isEditing && _fetchedEwbDetails == null && _companyMode != 'A';
    setState(() {
      _type = type;
      if (type == 'Retail') {
        _showSenderPhone = true;
        _showReceiverPhone = true;
        const ownUnits = ['Case', 'Box', 'Bundle', 'Bag', 'Parcel'];
        for (final r in _itemRows) {
          if (!ownUnits.contains(r.units)) r.units = 'Case';
        }
        if (switchToBell) {
          _companyMode = 'B';
        }
      } else {
        _showSenderPhone = false;
        _showReceiverPhone = false;
        if (switchToAp) {
          _companyMode = 'A';
        }
      }
    });
    if (switchToBell || switchToAp) {
      _fetchNextGcNumber();
    }
  }

  String _formatDraftPreview(Map<String, dynamic> draft, String type) {
    if (type == 'Retail') {
      final s = (draft['ownSenderName'] ?? '').toString().trim();
      final r = (draft['ownReceiverName'] ?? '').toString().trim();
      final c = (draft['ownReceiverCity'] ?? '').toString().trim();
      if (s.isNotEmpty || r.isNotEmpty) {
        final target = [r, if (c.isNotEmpty) '($c)'].where((x) => x.isNotEmpty).join(' ');
        return '${s.isNotEmpty ? s : 'Sender'} → ${target.isNotEmpty ? target : 'Receiver'}';
      }
      return 'Unsaved Own Use draft';
    }
    final cnor = (draft['consignorName'] ?? '').toString().trim();
    final cnee = (draft['consigneeName'] ?? '').toString().trim();
    if (cnor.isNotEmpty || cnee.isNotEmpty) {
      return '${cnor.isNotEmpty ? cnor : 'Consignor'} → ${cnee.isNotEmpty ? cnee : 'Consignee'}';
    }
    final ewb = (draft['ewbNumber'] ?? '').toString().trim();
    if (ewb.isNotEmpty) return 'EWB $ewb';
    final inv = (draft['invoiceNumber'] ?? '').toString().trim();
    if (inv.isNotEmpty) return 'Inv $inv';
    return 'Unsaved Regular GC draft';
  }

  Widget _buildCardDraftPill({
    required Map<String, dynamic>? draft,
    required String type,
    required Color accent,
  }) {
    if (draft == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFCD34D)),
      ),
      child: Row(
        children: [
          const Icon(Icons.restore_rounded, size: 16, color: Color(0xFFD97706)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _formatDraftPreview(draft, type),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF78350F)),
            ),
          ),
          TextButton(
            onPressed: () => _discardPendingDraft(type),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Discard', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF92400E))),
          ),
          const SizedBox(width: 4),
          ElevatedButton(
            onPressed: () => _applyPendingDraft(type),
            style: ElevatedButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              elevation: 0,
            ),
            child: const Text('Resume', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  Widget _buildGcTypeGate(bool isMobile) {
    Widget gateCard({
      required String title,
      required String badge,
      required String desc,
      required IconData icon,
      required Color accent,
      required Color softBg,
      required VoidCallback onTap,
    }) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: EdgeInsets.all(isMobile ? 20 : 28),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: accent.withValues(alpha: 0.35), width: 1.6),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.08),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: softBg, borderRadius: BorderRadius.circular(14)),
                    child: Icon(icon, size: 30, color: accent),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: softBg, borderRadius: BorderRadius.circular(20)),
                    child: Text(badge, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: accent)),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
              const SizedBox(height: 6),
              Text(desc, style: const TextStyle(fontSize: 13, color: Color(0xFF64748B), height: 1.4, fontWeight: FontWeight.w500)),
              const SizedBox(height: 18),
              Row(
                children: [
                  Text('Start $title', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: accent)),
                  const SizedBox(width: 6),
                  Icon(Icons.arrow_forward_rounded, size: 17, color: accent),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final cards = [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          gateCard(
            title: 'Regular GC',
            badge: 'AP / BELL',
            desc: 'Commercial & Fireworks B2B shipments with GST parties and E-Way Bill auto-fetch.',
            icon: Icons.business_rounded,
            accent: const Color(0xFF2563EB),
            softBg: const Color(0xFFEFF6FF),
            onTap: () => _selectGcType('Regular'),
          ),
          _buildCardDraftPill(
            draft: _pendingRegularDraft,
            type: 'Regular',
            accent: const Color(0xFF2563EB),
          ),
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          gateCard(
            title: 'Own Use',
            badge: 'AUTO BELL-',
            desc: 'Counter & personal parcels. Automatically selects BELL- and shows Receiver Phone.',
            icon: Icons.inventory_2_rounded,
            accent: const Color(0xFF059669),
            softBg: const Color(0xFFECFDF5),
            onTap: () => _selectGcType('Retail'),
          ),
          _buildCardDraftPill(
            draft: _pendingOwnUseDraft,
            type: 'Retail',
            accent: const Color(0xFF059669),
          ),
        ],
      ),
    ];

    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(horizontal: isMobile ? 16 : 32, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.history_rounded, size: 16, color: kIndigo600),
                    label: const Text('Recent GCs', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () {
                      _loadRecentGcs();
                      _scaffoldKey.currentState?.openEndDrawer();
                    },
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'New GC Booking',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Choose Regular GC or Own Use to open the booking screen',
                  style: TextStyle(fontSize: 13.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 28),
                if (isMobile) ...[
                  cards[0],
                  const SizedBox(height: 14),
                  cards[1],
                ] else
                  Row(
                    children: [
                      Expanded(child: cards[0]),
                      const SizedBox(width: 20),
                      Expanded(child: cards[1]),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOwnUseScreen(bool isMobile) {
    final headerGodownOptions = [
      ..._godownNames,
      if (_defaultGodown.isNotEmpty && !_godownNames.contains(_defaultGodown)) _defaultGodown,
    ];
    final totalCases = _itemRows.fold<int>(
      0,
      (sum, r) => sum + (int.tryParse(r.articlesController.text.trim()) ?? 0),
    );
    final prefix = _companyMode == 'A' ? 'AP-' : 'BELL-';
    final displayGc = (_gcNumber.startsWith('AP-') || _gcNumber.startsWith('BELL-') || _gcNumber.startsWith('RET-'))
        ? _gcNumber
        : '$prefix$_gcNumber';
    final freightVal = double.tryParse(_freightController.text) ?? 0;

    return Form(
      key: _formKey,
      child: FocusTraversalGroup(
        child: Container(
          color: const Color(0xFFF0FDF4),
          child: Column(
          children: [
            // Distinct Emerald Header
            Container(
              padding: EdgeInsets.fromLTRB(isMobile ? 14 : 24, 14, isMobile ? 14 : 24, 14),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF047857), Color(0xFF059669)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: SafeArea(
                bottom: false,
                child: Row(
                  children: [
                    if (!_isEditing)
                      InkWell(
                        onTap: _exitToTypeGate,
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.arrow_back_rounded, size: 16, color: Colors.white),
                              SizedBox(width: 4),
                              Text('Change', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
                            ],
                          ),
                        ),
                      ),
                    if (!_isEditing) const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isEditing ? 'Edit Own Use • $displayGc' : 'Own Use Express Entry',
                            style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900),
                          ),
                          Text(
                            'Personal / Counter Parcel • Auto BELL- • No E-Way Bill clutter',
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.88), fontSize: 11.5, fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        displayGc,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w900,
                          fontSize: 14,
                          color: Color(0xFF047857),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Recent GCs',
                      onPressed: () {
                        _loadRecentGcs();
                        _scaffoldKey.currentState?.openEndDrawer();
                      },
                      icon: const Icon(Icons.history_rounded, color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),

            // Body
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(isMobile ? 12 : 20),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 980),
                    child: Column(
                      children: [
                        // Card 1: Sender & Receiver
                        _buildSwissCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.people_alt_rounded, size: 17, color: Color(0xFF059669)),
                                  SizedBox(width: 8),
                                  Text(
                                    '1. SENDER & RECEIVER (URP READY)',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFF047857), letterSpacing: 0.6),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              if (isMobile) ...[
                                _buildOwnUsePartyField(isConsignor: true),
                                const SizedBox(height: 12),
                                _buildOwnUsePartyField(isConsignor: false),
                              ] else
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: _buildOwnUsePartyField(isConsignor: true)),
                                    const SizedBox(width: 16),
                                    Expanded(child: _buildOwnUsePartyField(isConsignor: false)),
                                  ],
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Card 2: Godown, Parcel & Freight
                        _buildSwissCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Row(
                                    children: [
                                      Icon(Icons.inventory_2_rounded, size: 17, color: Color(0xFF059669)),
                                      SizedBox(width: 8),
                                      Text(
                                        '2. GODOWN, PARCEL & FREIGHT',
                                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFF047857), letterSpacing: 0.6),
                                      ),
                                    ],
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFEF3C7),
                                          borderRadius: BorderRadius.circular(99),
                                        ),
                                        child: Text(
                                          'Total: $totalCases ${totalCases == 1 ? 'Case' : 'Cases'}${_itemRows.length > 1 ? ' (${_itemRows.length} items)' : ''}',
                                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF92400E)),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      OutlinedButton.icon(
                                        onPressed: () => setState(() {
                                          final row = _createDefaultRow();
                                          row.units = 'Case';
                                          _itemRows.add(row);
                                        }),
                                        icon: const Icon(Icons.add_rounded, size: 15),
                                        label: const Text('Add Item', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: const Color(0xFF047857),
                                          backgroundColor: const Color(0xFFF0FDF4),
                                          side: const BorderSide(color: Color(0xFF10B981)),
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                          minimumSize: Size.zero,
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              SizedBox(
                                width: isMobile ? double.infinity : 240,
                                child: DropdownButtonFormField<String>(
                                  key: ValueKey('own-godown-$_defaultGodown'),
                                  initialValue: headerGodownOptions.contains(_defaultGodown) ? _defaultGodown : null,
                                  hint: const Text('Select Godown *'),
                                  decoration: const InputDecoration(labelText: 'Default Godown *', border: OutlineInputBorder(), isDense: true),
                                  items: headerGodownOptions.map((g) => DropdownMenuItem(value: g, child: Text(g))).toList(),
                                  onChanged: (v) {
                                    if (v == null) return;
                                    setState(() {
                                      _defaultGodown = v;
                                      for (final r in _itemRows) {
                                        r.godownController.text = v;
                                      }
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(height: 12),
                              for (int idx = 0; idx < _itemRows.length; idx++) ...[
                                Builder(
                                  builder: (context) {
                                    final itemRow = _itemRows[idx];
                                    final rowGodown = itemRow.godownController.text.trim();
                                    final rowGodownOptions = [
                                      ...headerGodownOptions,
                                      if (rowGodown.isNotEmpty && !headerGodownOptions.contains(rowGodown)) rowGodown,
                                    ];
                                    return Container(
                                      margin: EdgeInsets.only(bottom: idx == _itemRows.length - 1 ? 0 : 8),
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF8FAFC),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(color: const Color(0xFFE2E8F0)),
                                      ),
                                      child: Wrap(
                                        spacing: 10,
                                        runSpacing: 10,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          if (_itemRows.length > 1)
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFE2E8F0),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                '#${idx + 1}',
                                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF334155)),
                                              ),
                                            ),
                                          SizedBox(
                                            width: isMobile ? double.infinity : 250,
                                            child: TextFormField(
                                              controller: itemRow.descriptionController,
                                              textInputAction: TextInputAction.next,
                                              onFieldSubmitted: (_) => FocusScope.of(context).nextFocus(),
                                              decoration: const InputDecoration(
                                                labelText: 'Item / Parcel Description',
                                                border: OutlineInputBorder(),
                                                isDense: true,
                                                filled: true,
                                                fillColor: Colors.white,
                                              ),
                                            ),
                                          ),
                                          SizedBox(
                                            width: isMobile ? 130 : 120,
                                            child: TextFormField(
                                              controller: itemRow.articlesController,
                                              keyboardType: TextInputType.number,
                                              textInputAction: TextInputAction.next,
                                              onChanged: (_) => setState(() {}),
                                              onFieldSubmitted: (_) => FocusScope.of(context).nextFocus(),
                                              decoration: const InputDecoration(
                                                labelText: 'Cases / Pkgs *',
                                                border: OutlineInputBorder(),
                                                isDense: true,
                                                filled: true,
                                                fillColor: Colors.white,
                                              ),
                                            ),
                                          ),
                                          SizedBox(
                                            width: isMobile ? 140 : 130,
                                            child: DropdownButtonFormField<String>(
                                              key: ValueKey('own-unit-$idx-${itemRow.units}'),
                                              initialValue: const ['Case', 'Box', 'Bundle', 'Bag', 'Parcel'].contains(itemRow.units) ? itemRow.units : 'Case',
                                              decoration: const InputDecoration(
                                                labelText: 'Units',
                                                border: OutlineInputBorder(),
                                                isDense: true,
                                                filled: true,
                                                fillColor: Colors.white,
                                              ),
                                              items: const ['Case', 'Box', 'Bundle', 'Bag', 'Parcel']
                                                  .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                                                  .toList(),
                                              onChanged: (v) => setState(() => itemRow.units = v ?? 'Case'),
                                            ),
                                          ),
                                          if (_itemRows.length > 1)
                                            SizedBox(
                                              width: isMobile ? double.infinity : 170,
                                              child: DropdownButtonFormField<String>(
                                                key: ValueKey('own-row-godown-$idx-$rowGodown'),
                                                initialValue: rowGodownOptions.contains(rowGodown) ? rowGodown : null,
                                                hint: const Text('Godown *'),
                                                decoration: const InputDecoration(
                                                  labelText: 'Row Godown *',
                                                  border: OutlineInputBorder(),
                                                  isDense: true,
                                                  filled: true,
                                                  fillColor: Colors.white,
                                                ),
                                                items: rowGodownOptions.map((g) => DropdownMenuItem(value: g, child: Text(g))).toList(),
                                                onChanged: (v) {
                                                  if (v == null) return;
                                                  setState(() => itemRow.godownController.text = v);
                                                },
                                              ),
                                            ),
                                          if (_itemRows.length > 1)
                                            IconButton(
                                              tooltip: 'Remove Item',
                                              onPressed: () {
                                                setState(() {
                                                  final removed = _itemRows.removeAt(idx);
                                                  removed.dispose();
                                                });
                                              },
                                              icon: const Icon(Icons.delete_outline_rounded, size: 19, color: Color(0xFFE11D48)),
                                              padding: EdgeInsets.zero,
                                              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ],
                              const SizedBox(height: 14),
                              Wrap(
                                spacing: 12,
                                runSpacing: 12,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  SizedBox(
                                    width: isMobile ? double.infinity : 210,
                                    child: DropdownButtonFormField<String>(
                                      key: ValueKey('own-ftype-$_freightType'),
                                      initialValue: _freightType,
                                      decoration: const InputDecoration(labelText: 'Payment Type *', border: OutlineInputBorder(), isDense: true),
                                      items: const ['To Pay', 'Paid']
                                          .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                                          .toList(),
                                      onChanged: (v) => setState(() => _freightType = v ?? 'To Pay'),
                                    ),
                                  ),
                                  SizedBox(
                                    width: isMobile ? double.infinity : 200,
                                    child: TextFormField(
                                      controller: _freightController,
                                      keyboardType: TextInputType.number,
                                      textInputAction: TextInputAction.next,
                                      onChanged: (_) => setState(() {}),
                                      onFieldSubmitted: (_) => FocusScope.of(context).nextFocus(),
                                      decoration: const InputDecoration(
                                        labelText: 'Freight Amount (₹)',
                                        prefixText: '₹ ',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: isMobile ? double.infinity : 360,
                                    child: TextFormField(
                                      controller: _remarksController,
                                      textInputAction: TextInputAction.done,
                                      onFieldSubmitted: (_) {
                                        if (!_isSubmitting) _saveGC();
                                      },
                                      decoration: const InputDecoration(labelText: 'Remarks (Enter to Save)', border: OutlineInputBorder(), isDense: true),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Emerald Footer Bar
            Container(
              padding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 24, vertical: 12),
              color: const Color(0xFF064E3B),
              child: SafeArea(
                top: false,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '$displayGc • $_freightType',
                          style: const TextStyle(color: Color(0xFFA7F3D0), fontSize: 11, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '₹${freightVal.toStringAsFixed(0)}',
                          style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900),
                        ),
                      ],
                    ),
                    ElevatedButton.icon(
                      onPressed: _isSubmitting ? null : _saveGC,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                        elevation: 0,
                      ),
                      icon: _isSubmitting
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                          : const Icon(Icons.check_circle_rounded, size: 18),
                      label: Text(
                        _isEditing ? 'Update Own Use' : 'Save Own Use ($displayGc)',
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                      ),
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
  }

  Widget _buildOwnUsePartyField({required bool isConsignor}) {
    final phoneCtrl = isConsignor ? _senderPhoneController : _receiverPhoneController;
    final nameCtrl = isConsignor ? _ownSenderNameController : _ownReceiverNameController;
    final cityCtrl = isConsignor ? _ownSenderCityController : _ownReceiverCityController;
    final deliveryPhones = isConsignor
        ? (_selectedConsignor?.deliveryPhones ?? const <String>[])
        : (_selectedConsignee?.deliveryPhones ?? const <String>[]);
    final String? linkedMasterName = isConsignor ? _selectedConsignor?.name : _selectedConsignee?.name;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFAFAF9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                isConsignor ? 'SENDER (FROM)' : 'RECEIVER (TO)',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF64748B), letterSpacing: 0.5),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: () => setState(() {
                      if (isConsignor) {
                        _ownSenderIsUrp = !_ownSenderIsUrp;
                        if (_ownSenderIsUrp) _ownSenderGstinController.clear();
                      } else {
                        _ownReceiverHasGstin = !_ownReceiverHasGstin;
                        if (!_ownReceiverHasGstin) _ownReceiverGstinController.clear();
                      }
                    }),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: Checkbox(
                              value: isConsignor ? _ownSenderIsUrp : _ownReceiverHasGstin,
                              onChanged: (v) => setState(() {
                                if (isConsignor) {
                                  _ownSenderIsUrp = v ?? false;
                                  if (_ownSenderIsUrp) _ownSenderGstinController.clear();
                                } else {
                                  _ownReceiverHasGstin = v ?? false;
                                  if (!_ownReceiverHasGstin) _ownReceiverGstinController.clear();
                                }
                              }),
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isConsignor ? 'URP' : 'GSTIN',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: (isConsignor ? _ownSenderIsUrp : _ownReceiverHasGstin)
                                  ? const Color(0xFF047857)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: linkedMasterName != null ? const Color(0xFFD1FAE5) : const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          linkedMasterName != null ? 'Master: $linkedMasterName' : 'Walk-In (Auto-Save)',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: linkedMasterName != null ? const Color(0xFF065F46) : kIndigo600,
                          ),
                        ),
                        if (linkedMasterName != null) ...[
                          const SizedBox(width: 4),
                          InkWell(
                            onTap: () => setState(() {
                              if (isConsignor) {
                                _selectedConsignor = null;
                              } else {
                                _selectedConsignee = null;
                              }
                            }),
                            child: const Icon(Icons.close, size: 12, color: Color(0xFF64748B)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 13,
                child: KeyedSubtree(
                  key: ValueKey('own-${isConsignor ? 'cnor' : 'cnee'}-$_partyAutocompleteEpoch'),
                  child: isConsignor
                      ? Autocomplete<Consignor>(
                          displayStringForOption: (c) => c.name,
                          initialValue: TextEditingValue(text: nameCtrl.text),
                          optionsBuilder: (v) {
                            final q = v.text.trim().toLowerCase();
                            if (q.isEmpty) return const Iterable<Consignor>.empty();
                            return _consignors.where((c) =>
                                c.name.toLowerCase().contains(q) ||
                                (c.phone?.contains(q) ?? false) ||
                                c.deliveryPhones.any((p) => p.contains(q)) ||
                                c.tradeNames.any((t) => t.toLowerCase().contains(q)));
                          },
                          onSelected: (sel) => setState(() {
                            _selectedConsignor = sel;
                            _ownSenderNameController.text = sel.name;
                            if ((sel.city ?? '').trim().isNotEmpty) {
                              _ownSenderCityController.text = sel.city!.trim().toUpperCase();
                            }
                            final g = (sel.gstin ?? '').trim().toUpperCase();
                            if (g.isNotEmpty && g != 'URP') {
                              _ownSenderGstinController.text = g;
                              _ownSenderIsUrp = false;
                            } else {
                              _ownSenderGstinController.clear();
                              _ownSenderIsUrp = true;
                            }
                            _senderPhoneController.clear();
                          }),
                          fieldViewBuilder: (ctx, ctrl, focus, onSub) => TextFormField(
                            controller: ctrl,
                            focusNode: focus,
                            autofocus: _ownSenderNameController.text.trim().isEmpty,
                            textInputAction: TextInputAction.next,
                            onFieldSubmitted: (_) {
                              onSub();
                              FocusScope.of(ctx).nextFocus();
                            },
                            onChanged: (val) {
                              _ownSenderNameController.text = val;
                              if (_selectedConsignor != null &&
                                  val.trim().toUpperCase() != _selectedConsignor!.name.trim().toUpperCase()) {
                                setState(() => _selectedConsignor = null);
                              }
                            },
                            decoration: const InputDecoration(
                              labelText: 'Sender Name (Search or Type) *',
                              border: OutlineInputBorder(),
                              isDense: true,
                              filled: true,
                              fillColor: Colors.white,
                            ),
                          ),
                        )
                      : Autocomplete<Consignee>(
                          displayStringForOption: (c) => c.name,
                          initialValue: TextEditingValue(text: nameCtrl.text),
                          optionsBuilder: (v) {
                            final q = v.text.trim().toLowerCase();
                            if (q.isEmpty) return const Iterable<Consignee>.empty();
                            return _consignees.where((c) =>
                                c.name.toLowerCase().contains(q) ||
                                (c.city?.toLowerCase().contains(q) ?? false) ||
                                (c.phone?.contains(q) ?? false) ||
                                c.deliveryPhones.any((p) => p.contains(q)) ||
                                c.tradeNames.any((t) => t.toLowerCase().contains(q)));
                          },
                          onSelected: (sel) => setState(() {
                            _selectedConsignee = sel;
                            _ownReceiverNameController.text = sel.name;
                            if ((sel.city ?? '').trim().isNotEmpty) {
                              _ownReceiverCityController.text = sel.city!.trim().toUpperCase();
                            }
                            final g = (sel.gstin ?? '').trim().toUpperCase();
                            if (g.isNotEmpty && g != 'URP') {
                              _ownReceiverGstinController.text = g;
                              _ownReceiverHasGstin = true;
                            } else {
                              _ownReceiverGstinController.clear();
                              _ownReceiverHasGstin = false;
                            }
                            _receiverPhoneController.clear();
                          }),
                          fieldViewBuilder: (ctx, ctrl, focus, onSub) => TextFormField(
                            controller: ctrl,
                            focusNode: focus,
                            textInputAction: TextInputAction.next,
                            onFieldSubmitted: (_) {
                              onSub();
                              FocusScope.of(ctx).nextFocus();
                            },
                            onChanged: (val) {
                              _ownReceiverNameController.text = val;
                              if (_selectedConsignee != null &&
                                  val.trim().toUpperCase() != _selectedConsignee!.name.trim().toUpperCase()) {
                                setState(() => _selectedConsignee = null);
                              }
                            },
                            decoration: const InputDecoration(
                              labelText: 'Receiver Name (Search or Type) *',
                              border: OutlineInputBorder(),
                              isDense: true,
                              filled: true,
                              fillColor: Colors.white,
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 10,
                child: CityAutocompleteField(
                  controller: cityCtrl,
                  labelText: isConsignor ? 'From City' : 'Receiver City (To) *',
                  hintText: isConsignor ? 'SIVAKASI' : 'Any city/town',
                  isDense: true,
                  textInputAction: TextInputAction.next,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: phoneCtrl,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.next,
            onFieldSubmitted: (_) => FocusScope.of(context).nextFocus(),
            decoration: InputDecoration(
              labelText: isConsignor ? 'Sender Mobile' : 'Receiver Mobile',
              hintText: '10-digit mobile',
              prefixIcon: const Icon(Icons.phone_outlined, size: 17),
              border: const OutlineInputBorder(),
              isDense: true,
              filled: true,
              fillColor: Colors.white,
            ),
          ),
          if (isConsignor ? !_ownSenderIsUrp : _ownReceiverHasGstin) ...[
            const SizedBox(height: 8),
            TextFormField(
              controller: isConsignor ? _ownSenderGstinController : _ownReceiverGstinController,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.next,
              onFieldSubmitted: (_) => FocusScope.of(context).nextFocus(),
              decoration: InputDecoration(
                labelText: isConsignor ? 'Sender GSTIN *' : 'Receiver GSTIN *',
                hintText: '15-character GSTIN (e.g. 33AAA...)',
                prefixIcon: const Icon(Icons.verified_user_outlined, size: 17),
                border: const OutlineInputBorder(),
                isDense: true,
                filled: true,
                fillColor: Colors.white,
              ),
            ),
          ],
          if (deliveryPhones.isNotEmpty)
            _buildDeliveryPhoneChips(phones: deliveryPhones, controller: phoneCtrl),
          if (!isConsignor) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: () => setState(() => _isTranshipment = !_isTranshipment),
              borderRadius: BorderRadius.circular(9),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: _isTranshipment ? const Color(0xFFECFDF5) : Colors.white,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: _isTranshipment ? const Color(0xFF10B981) : const Color(0xFFCBD5E1),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.alt_route_rounded,
                      size: 17,
                      color: _isTranshipment ? const Color(0xFF047857) : const Color(0xFF64748B),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Via Nearby Hub / Transhipment?',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF334155)),
                          ),
                          Text(
                            'Enable when our lorry drops at a nearby hub',
                            style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: _isTranshipment,
                      activeTrackColor: const Color(0xFF059669),
                      onChanged: (v) => setState(() => _isTranshipment = v),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ],
                ),
              ),
            ),
            if (_isTranshipment) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: CityAutocompleteField(
                      controller: _transhipmentHubController,
                      hubsFirst: true,
                      labelText: 'Lorry / Hub City *',
                      hintText: 'e.g. HUBBALLI',
                      isDense: true,
                      textInputAction: TextInputAction.next,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _transhipmentTransportController,
                      textInputAction: TextInputAction.next,
                      onFieldSubmitted: (_) => FocusScope.of(context).nextFocus(),
                      decoration: const InputDecoration(
                        labelText: 'Connecting Transport',
                        hintText: 'e.g. VRL / Self Pickup',
                        border: OutlineInputBorder(),
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}
