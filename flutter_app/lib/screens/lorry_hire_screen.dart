import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../models/gdm.dart';
import '../models/trip.dart';
import '../models/vehicle.dart';
import '../services/api_service.dart';
import '../services/print_helper.dart';

class _LorryGdmGroup {
  final String key;
  final int? vehicleId;
  final String vehicleNumber;
  final String? driverName;
  final String? driverPhone;
  final String? supplierName;
  final String? transportThrough;
  final List<Gdm> gdms;

  _LorryGdmGroup({
    required this.key,
    required this.vehicleId,
    required this.vehicleNumber,
    this.driverName,
    this.driverPhone,
    this.supplierName,
    this.transportThrough,
    required this.gdms,
  });
}

class LorryHireScreen extends StatefulWidget {
  const LorryHireScreen({super.key});

  @override
  State<LorryHireScreen> createState() => _LorryHireScreenState();
}

class _LorryHireScreenState extends State<LorryHireScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  bool _isSaving = false;

  List<Vehicle> _vehicles = [];
  List<Gdm> _unassignedGdms = [];
  List<Trip> _trips = [];

  List<_LorryGdmGroup> _lorryGroups = [];
  String? _selectedGroupKey; // null when manual mode or editing
  bool _manualMode = false;
  final Set<int> _checkedGdmIds = {};

  Trip? _editingTrip;
  Vehicle? _selectedVehicle;
  String _tripNumber = 'AUTO';
  String _sourcedBy = 'Direct';
  String _loadingPayer = 'Transport';

  String _regSearch = '';
  String _regStatusFilter = 'All';

  final TextEditingController _driverNameController = TextEditingController();
  final TextEditingController _driverPhoneController = TextEditingController();
  final TextEditingController _lorryHireController = TextEditingController();
  final TextEditingController _advancePaidController = TextEditingController();
  final TextEditingController _brokerNameController = TextEditingController();
  final TextEditingController _loadingChargeController = TextEditingController();
  final TextEditingController _commissionAmountController = TextEditingController();
  final TextEditingController _commissionDetailsController = TextEditingController();
  final TextEditingController _additionsController = TextEditingController();
  final TextEditingController _deductionsController = TextEditingController();
  final TextEditingController _remarksController = TextEditingController();

  static const List<Color> _themeGradient = [Color(0xFFD97706), Color(0xFFB45309)];
  static const Color _themePrimary = Color(0xFFD97706);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadAllData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _driverNameController.dispose();
    _driverPhoneController.dispose();
    _lorryHireController.dispose();
    _advancePaidController.dispose();
    _brokerNameController.dispose();
    _loadingChargeController.dispose();
    _commissionAmountController.dispose();
    _commissionDetailsController.dispose();
    _additionsController.dispose();
    _deductionsController.dispose();
    _remarksController.dispose();
    super.dispose();
  }

  Future<void> _loadAllData() async {
    setState(() => _isLoading = true);
    try {
      final results = await Future.wait([
        ApiService.getVehicles(),
        ApiService.getGdmsUnassigned(all: true),
        ApiService.getTrips(),
        ApiService.getNextTripNumber(),
      ]);
      if (!mounted) return;
      final vehicles = results[0] as List<Vehicle>;
      final rawGdms = results[1] as List<dynamic>;
      final rawTrips = results[2] as List<dynamic>;
      final nextTripNo = results[3] as String;

      final gdms = rawGdms.map((e) => Gdm.fromJson(Map<String, dynamic>.from(e))).toList();
      final trips = rawTrips.map((e) => Trip.fromJson(Map<String, dynamic>.from(e))).toList();
      final groups = _groupGdmsByLorry(gdms, vehicles);

      setState(() {
        _vehicles = vehicles;
        _unassignedGdms = gdms;
        _trips = trips;
        _lorryGroups = groups;
        if (_editingTrip == null) {
          _tripNumber = nextTripNo;
          if (groups.isNotEmpty && _selectedGroupKey == null && !_manualMode) {
            _applyGroupSelection(groups.first);
          } else if (groups.isEmpty) {
            _manualMode = true;
          }
        }
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load Lorry Hire data: $e'), backgroundColor: const Color(0xFFDC2626)),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  List<_LorryGdmGroup> _groupGdmsByLorry(List<Gdm> gdms, List<Vehicle> vehicles) {
    final Map<String, List<Gdm>> byKey = {};
    for (final g in gdms) {
      final vMap = g.vehicle is Map ? g.vehicle as Map : null;
      final vNum = (vMap?['vehicleNumber'] ?? '').toString().trim().toUpperCase();
      final key = vNum.isNotEmpty
          ? vNum
          : (g.vehicleId != null ? 'VID-${g.vehicleId}' : 'UNASSIGNED-${g.id}');
      byKey.putIfAbsent(key, () => []).add(g);
    }

    final List<_LorryGdmGroup> out = [];
    byKey.forEach((key, list) {
      final first = list.first;
      final vMap = first.vehicle is Map ? first.vehicle as Map : null;
      String vNum = (vMap?['vehicleNumber'] ?? '').toString().trim();
      if (vNum.isEmpty && first.vehicleId != null) {
        final match = vehicles.where((v) => v.id == first.vehicleId).firstOrNull;
        vNum = match?.vehicleNumber ?? 'Vehicle #${first.vehicleId}';
      }
      if (vNum.isEmpty) vNum = key;

      final supplier = list
          .map((e) => (e.supplierName ?? '').trim())
          .firstWhere((s) => s.isNotEmpty, orElse: () => '');
      final through = list
          .map((e) => (e.transportThrough ?? '').trim())
          .firstWhere((s) => s.isNotEmpty, orElse: () => 'Direct');

      out.add(_LorryGdmGroup(
        key: key,
        vehicleId: first.vehicleId,
        vehicleNumber: vNum,
        driverName: list.map((e) => (e.driverName ?? '').trim()).firstWhere((s) => s.isNotEmpty, orElse: () => ''),
        driverPhone: list.map((e) => (e.driverPhone ?? '').trim()).firstWhere((s) => s.isNotEmpty, orElse: () => ''),
        supplierName: supplier,
        transportThrough: through,
        gdms: list,
      ));
    });
    return out;
  }

  void _applyGroupSelection(_LorryGdmGroup group) {
    _manualMode = false;
    _selectedGroupKey = group.key;
    _checkedGdmIds
      ..clear()
      ..addAll(group.gdms.where((g) => g.id != null).map((g) => g.id!));

    _selectedVehicle = _vehicles.where((v) => v.id == group.vehicleId).firstOrNull ??
        _vehicles.where((v) => v.vehicleNumber.toUpperCase() == group.vehicleNumber.toUpperCase()).firstOrNull;
    _driverNameController.text = group.driverName ?? '';
    _driverPhoneController.text = group.driverPhone ?? '';

    final hasSupplier = (group.supplierName ?? '').isNotEmpty ||
        (group.transportThrough ?? '').toLowerCase().contains('supplier') ||
        (group.transportThrough ?? '').toLowerCase().contains('broker');
    _sourcedBy = hasSupplier ? 'Broker' : 'Direct';
    _brokerNameController.text = group.supplierName ?? '';

    _recalculateFromCheckedGdms(group);
  }

  void _recalculateFromCheckedGdms(_LorryGdmGroup group) {
    final chosen = group.gdms.where((g) => g.id != null && _checkedGdmIds.contains(g.id)).toList();
    double hireSum = 0;
    double advSum = 0;
    final notes = <String>[];
    for (final g in chosen) {
      hireSum += g.memoAmount;
      advSum += g.advanceAmount;
      final dest = (g.deliveryAt ?? g.toName ?? '').trim();
      notes.add('${g.gdmNumber}${dest.isNotEmpty ? ' ($dest)' : ''}');
    }
    _lorryHireController.text = hireSum > 0 ? hireSum.toStringAsFixed(0) : '';
    _advancePaidController.text = advSum > 0 ? advSum.toStringAsFixed(0) : '';
    _remarksController.text = notes.isNotEmpty ? 'GDMs: ${notes.join(' + ')}' : '';
  }

  void _enterManualMode() {
    setState(() {
      _manualMode = true;
      _selectedGroupKey = null;
      _checkedGdmIds.clear();
      _editingTrip = null;
      _tripNumber = 'AUTO';
      _selectedVehicle = null;
      _driverNameController.clear();
      _driverPhoneController.clear();
      _sourcedBy = 'Direct';
      _brokerNameController.clear();
      _lorryHireController.clear();
      _advancePaidController.clear();
      _loadingChargeController.clear();
      _commissionAmountController.clear();
      _commissionDetailsController.clear();
      _additionsController.clear();
      _deductionsController.clear();
      _remarksController.clear();
    });
  }

  void _startEditingTrip(Trip trip) {
    setState(() {
      _editingTrip = trip;
      _tripNumber = trip.tripNumber;
      _manualMode = true;
      _selectedGroupKey = null;
      _checkedGdmIds.clear();
      _selectedVehicle = _vehicles.where((v) => v.id == trip.vehicleId).firstOrNull;
      _driverNameController.text = trip.driverName ?? '';
      _driverPhoneController.text = trip.driverPhone ?? '';
      final rawSourced = (trip.sourcedBy ?? 'Direct').trim();
      _sourcedBy = const ['Direct', 'Broker'].contains(rawSourced) ? rawSourced : 'Direct';
      _brokerNameController.text = trip.brokerName ?? '';
      final rawPayer = (trip.loadingPayer ?? 'Transport').trim();
      _loadingPayer = const ['Transport', 'Lorry Owner', 'Consignor'].contains(rawPayer) ? rawPayer : 'Transport';
      _lorryHireController.text = (trip.lorryHire ?? 0) > 0 ? trip.lorryHire!.toStringAsFixed(0) : '';
      _advancePaidController.text = (trip.advancePaid ?? 0) > 0 ? trip.advancePaid!.toStringAsFixed(0) : '';
      _loadingChargeController.text = (trip.loadingCharge ?? 0) > 0 ? trip.loadingCharge!.toStringAsFixed(0) : '';
      _commissionAmountController.text = (trip.commissionAmount ?? 0) > 0 ? trip.commissionAmount!.toStringAsFixed(0) : '';
      _commissionDetailsController.text = trip.commissionDetails ?? '';
      _additionsController.text = (trip.additions ?? 0) > 0 ? trip.additions!.toStringAsFixed(0) : '';
      _deductionsController.text = (trip.deductions ?? 0) > 0 ? trip.deductions!.toStringAsFixed(0) : '';
      _remarksController.text = trip.remarks ?? '';
      _tabController.animateTo(0);
    });
  }

  double get _grossHire =>
      (double.tryParse(_lorryHireController.text) ?? 0) +
      (double.tryParse(_additionsController.text) ?? 0);

  double get _advanceVal => double.tryParse(_advancePaidController.text) ?? 0;

  double get _deductionsAndComm =>
      (double.tryParse(_commissionAmountController.text) ?? 0) +
      (double.tryParse(_deductionsController.text) ?? 0);

  double get _balancePayable =>
      (_grossHire - _advanceVal - _deductionsAndComm).clamp(0, double.infinity);

  Future<void> _handleSaveHire() async {
    if (_selectedVehicle == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a Lorry / Vehicle'), backgroundColor: Color(0xFFDC2626)),
      );
      return;
    }
    if (_lorryHireController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter the Lorry Hire amount'), backgroundColor: Color(0xFFDC2626)),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final hire = double.tryParse(_lorryHireController.text) ?? 0;
      final adv = double.tryParse(_advancePaidController.text) ?? 0;
      final comm = double.tryParse(_commissionAmountController.text) ?? 0;
      final loadChg = double.tryParse(_loadingChargeController.text) ?? 0;
      final add = double.tryParse(_additionsController.text) ?? 0;
      final ded = double.tryParse(_deductionsController.text) ?? 0;

      final payload = {
        'tripNumber': _tripNumber,
        'branch': ApiService.activeBranch.isNotEmpty ? ApiService.activeBranch : 'MAIN',
        'vehicleId': _selectedVehicle!.id,
        'driverName': _driverNameController.text.trim(),
        'driverPhone': _driverPhoneController.text.trim(),
        'lorryHire': hire,
        'advancePaid': adv,
        'additions': add,
        'deductions': ded,
        'balanceAmount': _balancePayable,
        'sourcedBy': _sourcedBy,
        'brokerName': _brokerNameController.text.trim(),
        'loadingPayer': _loadingPayer,
        'loadingCharge': loadChg,
        'commissionAmount': comm,
        'commissionDetails': _commissionDetailsController.text.trim(),
        'remarks': _remarksController.text.trim(),
        if (_editingTrip == null) 'gdmIds': _checkedGdmIds.toList(),
      };

      if (_editingTrip != null) {
        await ApiService.updateTrip(_editingTrip!.id, payload);
      } else {
        await ApiService.saveTrip(payload);
      }

      if (!mounted) return;
      final msg = _editingTrip != null
          ? 'Updated $_tripNumber!'
          : 'Saved $_tripNumber${_checkedGdmIds.isNotEmpty ? ' & linked ${_checkedGdmIds.length} GDM(s)' : ''}!';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(msg)),
            ],
          ),
          backgroundColor: const Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
        ),
      );

      _editingTrip = null;
      _selectedGroupKey = null;
      _manualMode = false;
      _checkedGdmIds.clear();
      _lorryHireController.clear();
      _advancePaidController.clear();
      _loadingChargeController.clear();
      _commissionAmountController.clear();
      _commissionDetailsController.clear();
      _additionsController.clear();
      _deductionsController.clear();
      _remarksController.clear();
      await _loadAllData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save Lorry Hire: $e'), backgroundColor: const Color(0xFFDC2626)),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _deleteTrip(Trip trip) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Delete Active Trip?', style: TextStyle(fontWeight: FontWeight.w800)),
        content: Text('Delete ${trip.tripNumber}? Any linked GDMs will be unlinked back to Pending GDMs.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ApiService.deleteTrip(trip.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${trip.tripNumber} deleted & GDMs unlinked'), backgroundColor: const Color(0xFF059669)),
        );
        _loadAllData();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Delete failed: $e'), backgroundColor: const Color(0xFFDC2626)),
        );
      }
    }
  }

  Future<void> _printTripMemo(Trip trip) async {
    final bytes = await _buildTripMemoPdf(trip);
    if (mounted) {
      await PrintHelper.printPdf(
        context,
        pdfBytes: bytes,
        fileName: 'LorryHire_${trip.tripNumber}.pdf',
        format: PdfPageFormat.a4,
      );
    }
  }

  static String _fmtDate(DateTime d) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day.toString().padLeft(2, '0')} ${months[d.month - 1]} ${d.year}';
  }

  Future<Uint8List> _buildTripMemoPdf(Trip trip) async {
    final doc = pw.Document();
    final dateStr = _fmtDate(trip.date ?? DateTime.now());
    final vNum = trip.vehicle?.vehicleNumber ?? 'N/A';
    final hire = trip.lorryHire ?? 0;
    final add = trip.additions ?? 0;
    final ded = trip.deductions ?? 0;
    final comm = trip.commissionAmount ?? 0;
    final adv = trip.advancePaid ?? 0;
    final bal = (hire + add - ded - comm - adv).clamp(0, double.infinity);

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.all(14),
              decoration: pw.BoxDecoration(
                color: PdfColors.amber50,
                border: pw.Border.all(color: PdfColors.amber700, width: 1.5),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('LORRY HIRE MEMO', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColors.amber900)),
                      pw.SizedBox(height: 2),
                      pw.Text('A.P. / The Bell Lorry Agencies • Sivakasi', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(trip.tripNumber, style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
                      pw.Text('Date: $dateStr', style: const pw.TextStyle(fontSize: 10)),
                    ],
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 16),
            pw.Row(
              children: [
                pw.Expanded(child: _pdfInfoCell('Lorry Number', vNum)),
                pw.SizedBox(width: 10),
                pw.Expanded(child: _pdfInfoCell('Driver', '${trip.driverName ?? '-'} (${trip.driverPhone ?? '-'})')),
                pw.SizedBox(width: 10),
                pw.Expanded(child: _pdfInfoCell('Sourcing / Broker', (trip.brokerName ?? '').isNotEmpty ? '${trip.sourcedBy}: ${trip.brokerName}' : (trip.sourcedBy ?? 'Direct'))),
              ],
            ),
            pw.SizedBox(height: 16),
            pw.Text('LINKED GDMs (${trip.gdms?.length ?? 0})', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 6),
            if (trip.gdms != null && trip.gdms!.isNotEmpty)
              pw.TableHelper.fromTextArray(
                headerStyle: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
                headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFF1E293B)),
                cellStyle: const pw.TextStyle(fontSize: 9.5),
                headers: ['GDM No.', 'Branch', 'Route / Delivery At', 'Memo Amt'],
                data: trip.gdms!.map((g) => [
                  g.gdmNumber,
                  g.branch,
                  '${g.fromLocation ?? 'Sivakasi'} -> ${g.deliveryAt ?? g.toName ?? '-'}',
                  'Rs. ${g.memoAmount.toStringAsFixed(0)}',
                ]).toList(),
              )
            else
              pw.Text('No GDMs linked yet.', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey600)),
            pw.SizedBox(height: 18),
            pw.Container(
              padding: const pw.EdgeInsets.all(12),
              decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400), borderRadius: pw.BorderRadius.circular(6)),
              child: pw.Column(
                children: [
                  _pdfMoneyRow('Negotiated Lorry Hire', hire),
                  if (add > 0) _pdfMoneyRow('Halting / Additions (+)', add),
                  if (comm > 0) _pdfMoneyRow('Broker Commission (-)', -comm),
                  if (ded > 0) _pdfMoneyRow('Deductions (-)', -ded),
                  _pdfMoneyRow('Advance Paid (-)', -adv),
                  pw.Divider(),
                  _pdfMoneyRow('NET BALANCE PAYABLE', bal.toDouble(), bold: true),
                  pw.SizedBox(height: 4),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Loading Charge: Rs. ${(trip.loadingCharge ?? 0).toStringAsFixed(0)} (${trip.loadingPayer ?? 'Transport'})', style: const pw.TextStyle(fontSize: 9.5)),
                      pw.Text('Status: ${trip.status ?? 'Active'}', style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                ],
              ),
            ),
            if ((trip.remarks ?? '').isNotEmpty) ...[
              pw.SizedBox(height: 10),
              pw.Text('Remarks: ${trip.remarks}', style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700)),
            ],
            pw.Spacer(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('Driver / Lorry Owner Signature', style: const pw.TextStyle(fontSize: 10)),
                pw.Text('Authorized Signatory', style: const pw.TextStyle(fontSize: 10)),
              ],
            ),
          ],
        ),
      ),
    );
    return doc.save();
  }

  pw.Widget _pdfInfoCell(String label, String value) => pw.Container(
        padding: const pw.EdgeInsets.all(8),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey300), borderRadius: pw.BorderRadius.circular(4)),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(label.toUpperCase(), style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
            pw.SizedBox(height: 2),
            pw.Text(value, style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold)),
          ],
        ),
      );

  pw.Widget _pdfMoneyRow(String label, double amount, {bool bold = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 2.5),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(label, style: pw.TextStyle(fontSize: bold ? 11 : 10, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
            pw.Text('Rs. ${amount.toStringAsFixed(0)}', style: pw.TextStyle(fontSize: bold ? 12 : 10, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
          ],
        ),
      );

  Widget _buildCard({required Widget child, Color? borderColor}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor ?? const Color(0xFFE2E8F0), width: 1.2),
        boxShadow: [
          BoxShadow(color: const Color(0xFF0F172A).withValues(alpha: 0.04), blurRadius: 14, offset: const Offset(0, 4)),
        ],
      ),
      child: child,
    );
  }

  InputDecoration _inputDeco({required String label, String? hint, String? prefixText, IconData? prefixIcon}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
      hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
      prefixText: prefixText,
      prefixStyle: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
      prefixIcon: prefixIcon != null ? Icon(prefixIcon, size: 18, color: const Color(0xFF64748B)) : null,
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(11), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(11), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(11), borderSide: const BorderSide(color: _themePrimary, width: 1.6)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 960;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: Column(
        children: [
          // Header + Tabs
          Container(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 14),
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: _themeGradient, begin: Alignment.topLeft, end: Alignment.bottomRight),
            ),
            child: SafeArea(
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(12)),
                        child: const Icon(Icons.local_shipping_rounded, color: Colors.white, size: 22),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Lorry Hire & Trip Dispatch', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900)),
                            Text(
                              'Auto-groups pending GDMs by Lorry Number • ${_lorryGroups.length} truck(s) pending',
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 12, fontWeight: FontWeight.w500),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: _loadAllData,
                        icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.all(4),
                    child: TabBar(
                      controller: _tabController,
                      indicator: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(9)),
                      indicatorSize: TabBarIndicatorSize.tab,
                      dividerColor: Colors.transparent,
                      labelColor: const Color(0xFFB45309),
                      unselectedLabelColor: Colors.white,
                      labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                      tabs: [
                        Tab(text: _editingTrip != null ? 'Edit ${_editingTrip!.tripNumber}' : '+ New Lorry Hire'),
                        Tab(text: 'Trips Register (${_trips.length})'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: _themePrimary))
                : TabBarView(
                    controller: _tabController,
                    children: [
                      _buildNewHireTab(isWide),
                      _buildRegisterTab(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildNewHireTab(bool isWide) {
    final leftPane = _buildLorryGroupsCard();
    final rightPane = _buildHireFormCard();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: isWide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_editingTrip == null) ...[
                      Expanded(flex: 10, child: leftPane),
                      const SizedBox(width: 20),
                    ],
                    Expanded(flex: 12, child: rightPane),
                  ],
                )
              : Column(
                  children: [
                    if (_editingTrip == null) leftPane,
                    rightPane,
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildLorryGroupsCard() {
    return _buildCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                '1. PENDING GDMs BY LORRY',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: _themePrimary, letterSpacing: 0.7),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: const Color(0xFFFEF3C7), borderRadius: BorderRadius.circular(20)),
                child: Text('${_unassignedGdms.length} GDM(s)', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFFB45309))),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_lorryGroups.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text('No pending unassigned GDMs right now. Use Manual Entry below.', style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
            )
          else
            ..._lorryGroups.map((grp) {
              final isSelected = !_manualMode && _selectedGroupKey == grp.key;
              return GestureDetector(
                onTap: () => setState(() => _applyGroupSelection(grp)),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isSelected ? const Color(0xFFFFFBEB) : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: isSelected ? _themePrimary : const Color(0xFFE2E8F0), width: isSelected ? 2 : 1),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(grp.vehicleNumber, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, fontFamily: 'monospace')),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(color: const Color(0xFFFEF3C7), borderRadius: BorderRadius.circular(20)),
                            child: Text('${grp.gdms.length} GDM${grp.gdms.length == 1 ? '' : 's'}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFFB45309))),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          if ((grp.driverName ?? '').isNotEmpty) 'Driver: ${grp.driverName}${(grp.driverPhone ?? '').isNotEmpty ? ' (${grp.driverPhone})' : ''}',
                          if ((grp.supplierName ?? '').isNotEmpty) 'Via: ${grp.supplierName}' else 'Direct',
                        ].join(' • '),
                        style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569), fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      ...grp.gdms.map((g) {
                        final gid = g.id ?? -1;
                        final checked = isSelected && _checkedGdmIds.contains(gid);
                        final dest = (g.deliveryAt ?? g.toName ?? '-').trim();
                        final dShort = g.date.length >= 10 ? g.date.substring(0, 10) : g.date;
                        return InkWell(
                          onTap: () {
                            setState(() {
                              if (!isSelected) {
                                _applyGroupSelection(grp);
                              } else {
                                if (_checkedGdmIds.contains(gid)) {
                                  _checkedGdmIds.remove(gid);
                                } else {
                                  _checkedGdmIds.add(gid);
                                }
                                _recalculateFromCheckedGdms(grp);
                              }
                            });
                          },
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 5),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: checked ? _themePrimary.withValues(alpha: 0.6) : const Color(0xFFE2E8F0)),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  checked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                  size: 18,
                                  color: checked ? _themePrimary : const Color(0xFF94A3B8),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${g.gdmNumber} • $dShort • $dest',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(color: const Color(0xFFDBEAFE), borderRadius: BorderRadius.circular(6)),
                                  child: Text('₹${g.memoAmount.toStringAsFixed(0)}', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF1D4ED8))),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              );
            }),
          InkWell(
            onTap: _enterManualMode,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _manualMode ? const Color(0xFFFFFBEB) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _manualMode ? _themePrimary : const Color(0xFFCBD5E1)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.edit_note_rounded, color: _themePrimary),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('+ Manual / No GDM Yet', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                        Text('Pick any vehicle manually before GDM dispatch', style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
                      ],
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

  Widget _buildHireFormCard() {
    return _buildCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _editingTrip != null ? 'EDIT TRIP ${_editingTrip!.tripNumber}' : '2. LORRY HIRE DETAILS',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: _themePrimary, letterSpacing: 0.7),
              ),
              Row(
                children: [
                  if (_editingTrip != null)
                    TextButton(
                      onPressed: _enterManualMode,
                      child: const Text('Cancel Edit', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(color: const Color(0xFFD1FAE5), borderRadius: BorderRadius.circular(20)),
                    child: Text(
                      _editingTrip != null
                          ? 'Editing Active Trip'
                          : (_checkedGdmIds.isNotEmpty ? '${_checkedGdmIds.length} GDM(s) Linked' : 'Manual Trip'),
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF065F46)),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: InputDecorator(
                  decoration: _inputDeco(label: 'Trip Number (Auto)'),
                  child: Text(_tripNumber, style: const TextStyle(fontWeight: FontWeight.w900, fontFamily: 'monospace')),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<Vehicle>(
                  key: ValueKey('veh-${_selectedVehicle?.id}'),
                  initialValue: _selectedVehicle,
                  decoration: _inputDeco(label: 'Lorry / Vehicle', prefixIcon: Icons.local_shipping_outlined),
                  items: _vehicles.map((v) => DropdownMenuItem(value: v, child: Text(v.vehicleNumber, style: const TextStyle(fontWeight: FontWeight.w700)))).toList(),
                  onChanged: (v) => setState(() => _selectedVehicle = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _driverNameController,
                  decoration: _inputDeco(label: 'Driver Name', prefixIcon: Icons.person_outline_rounded),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _driverPhoneController,
                  keyboardType: TextInputType.phone,
                  decoration: _inputDeco(label: 'Driver Phone', prefixIcon: Icons.phone_outlined),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey('src-$_sourcedBy'),
                  initialValue: _sourcedBy,
                  decoration: _inputDeco(label: 'Sourced By'),
                  items: const [
                    DropdownMenuItem(value: 'Direct', child: Text('Direct (Own / Attached)')),
                    DropdownMenuItem(value: 'Broker', child: Text('Lorry Supplier / Broker')),
                  ],
                  onChanged: (v) => setState(() => _sourcedBy = v ?? 'Direct'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _brokerNameController,
                  decoration: _inputDeco(label: 'Broker / Supplier Name'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _lorryHireController,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: _inputDeco(label: 'Total Lorry Hire', prefixText: '₹ '),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _advancePaidController,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: _inputDeco(label: 'Advance Paid', prefixText: '₹ '),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _loadingChargeController,
                  keyboardType: TextInputType.number,
                  decoration: _inputDeco(label: 'Loading Charge', prefixText: '₹ '),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey('payer-$_loadingPayer'),
                  initialValue: _loadingPayer,
                  decoration: _inputDeco(label: 'Loading Payer'),
                  items: const [
                    DropdownMenuItem(value: 'Transport', child: Text('Transport')),
                    DropdownMenuItem(value: 'Lorry Owner', child: Text('Lorry Owner')),
                    DropdownMenuItem(value: 'Consignor', child: Text('Consignor')),
                  ],
                  onChanged: (v) => setState(() => _loadingPayer = v ?? 'Transport'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _commissionAmountController,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: _inputDeco(label: 'Commission (-)', prefixText: '₹ '),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _additionsController,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: _inputDeco(label: 'Halting / Add (+)', prefixText: '₹ '),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _deductionsController,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: _inputDeco(label: 'Deductions (-)', prefixText: '₹ '),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _remarksController,
            decoration: _inputDeco(label: 'Remarks / Route Notes'),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(14)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _summaryCol('GROSS + HALTING', '₹${_grossHire.toStringAsFixed(0)}', Colors.white),
                _summaryCol('ADVANCE PAID', '₹${_advanceVal.toStringAsFixed(0)}', const Color(0xFFFBBF24)),
                _summaryCol('BALANCE PAYABLE', '₹${_balancePayable.toStringAsFixed(0)}', const Color(0xFF34D399)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: _isSaving ? null : _handleSaveHire,
              style: ElevatedButton.styleFrom(
                backgroundColor: _themePrimary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                elevation: 0,
              ),
              icon: _isSaving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.save_rounded),
              label: Text(
                _editingTrip != null
                    ? 'Update ${_editingTrip!.tripNumber}'
                    : (_checkedGdmIds.isNotEmpty
                        ? 'Save Lorry Hire & Link ${_checkedGdmIds.length} GDM(s)'
                        : 'Save Lorry Hire'),
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryCol(String label, String value, Color color) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF94A3B8))),
          const SizedBox(height: 2),
          Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: color)),
        ],
      );

  Widget _buildRegisterTab() {
    final filtered = _trips.where((t) {
      if (_regStatusFilter != 'All' && (t.status ?? 'Active') != _regStatusFilter) return false;
      if (_regSearch.isEmpty) return true;
      final q = _regSearch.toLowerCase();
      final gdmNos = (t.gdms ?? []).map((g) => g.gdmNumber.toLowerCase()).join(' ');
      return t.tripNumber.toLowerCase().contains(q) ||
          (t.vehicle?.vehicleNumber ?? '').toLowerCase().contains(q) ||
          (t.driverName ?? '').toLowerCase().contains(q) ||
          (t.brokerName ?? '').toLowerCase().contains(q) ||
          gdmNos.contains(q);
    }).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: _buildCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 280,
                      child: TextField(
                        decoration: _inputDeco(label: 'Search Trip, Lorry, Driver or GDM', prefixIcon: Icons.search_rounded),
                        onChanged: (v) => setState(() => _regSearch = v.trim()),
                      ),
                    ),
                    ChoiceChip(
                      label: const Text('All'),
                      selected: _regStatusFilter == 'All',
                      onSelected: (_) => setState(() => _regStatusFilter = 'All'),
                    ),
                    ChoiceChip(
                      label: const Text('Active'),
                      selected: _regStatusFilter == 'Active',
                      onSelected: (_) => setState(() => _regStatusFilter = 'Active'),
                    ),
                    ChoiceChip(
                      label: const Text('Settled'),
                      selected: _regStatusFilter == 'Settled',
                      onSelected: (_) => setState(() => _regStatusFilter = 'Settled'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (filtered.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(30),
                    child: Center(child: Text('No trips found matching your filter.', style: TextStyle(color: Color(0xFF64748B)))),
                  )
                else
                  ...filtered.map((t) {
                    final isSettled = t.status == 'Settled';
                    final vNum = t.vehicle?.vehicleNumber ?? 'Manual';
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(t.tripNumber, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5, fontFamily: 'monospace')),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: isSettled ? const Color(0xFFD1FAE5) : const Color(0xFFFEF3C7),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  t.status ?? 'Active',
                                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: isSettled ? const Color(0xFF065F46) : const Color(0xFFB45309)),
                                ),
                              ),
                              const Spacer(),
                              Text(t.date != null ? _fmtDate(t.date!) : '', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '$vNum • ${(t.driverName ?? '').isNotEmpty ? t.driverName : 'No driver'}${(t.brokerName ?? '').isNotEmpty ? ' • Via ${t.brokerName}' : ''}',
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                          ),
                          if (t.gdms != null && t.gdms!.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: t.gdms!.map((g) => Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: const Color(0xFFDBEAFE), borderRadius: BorderRadius.circular(6)),
                                child: Text('${g.gdmNumber} (${g.deliveryAt ?? g.toName ?? '-'})', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF1D4ED8))),
                              )).toList(),
                            ),
                          ],
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Hire: ₹${(t.lorryHire ?? 0).toStringAsFixed(0)}  •  Adv: ₹${(t.advancePaid ?? 0).toStringAsFixed(0)}  •  Bal: ₹${(t.balanceAmount ?? 0).toStringAsFixed(0)}',
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => _printTripMemo(t),
                                icon: const Icon(Icons.print_rounded, size: 15),
                                label: const Text('Print Memo', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                              ),
                              if (!isSettled) ...[
                                OutlinedButton.icon(
                                  onPressed: () => _startEditingTrip(t),
                                  icon: const Icon(Icons.edit_rounded, size: 15),
                                  label: const Text('Edit', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                ),
                                IconButton(
                                  tooltip: 'Delete Trip',
                                  onPressed: () => _deleteTrip(t),
                                  icon: const Icon(Icons.delete_outline_rounded, size: 19, color: Color(0xFFDC2626)),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
