import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/api_service.dart';
import '../services/pdf_service.dart';
import '../services/print_helper.dart';
import '../widgets/desktop_scroll_widgets.dart';

class PrintHubScreen extends StatefulWidget {
  const PrintHubScreen({super.key});

  @override
  State<PrintHubScreen> createState() => _PrintHubScreenState();
}

class _PrintHubScreenState extends State<PrintHubScreen> {
  static const Color _slate50 = Color(0xFFF8FAFC);
  static const Color _slate100 = Color(0xFFF1F5F9);
  static const Color _slate200 = Color(0xFFE2E8F0);
  static const Color _slate500 = Color(0xFF64748B);
  static const Color _slate700 = Color(0xFF334155);
  static const Color _slate900 = Color(0xFF0F172A);

  // Top Card Controllers
  final TextEditingController _gcInputController = TextEditingController();
  final TextEditingController _gdmInputController = TextEditingController();

  String _gcSearchMode = 'gc'; // 'gc' or 'gdm'
  String _gcPrefix = 'AP';
  String _gdmPrefix = 'AP';
  String _gdmPrintType = 'gdm'; // 'gdm', 'cewb', 'gdm-combined'

  // Batch Printing Section
  String _activeTab = 'GC'; // 'GC' or 'GDM'
  String _companyFilter = 'ALL'; // 'ALL', 'AP', 'BELL'
  final TextEditingController _gcSearchController = TextEditingController();
  final TextEditingController _gdmSearchController = TextEditingController();

  List<dynamic> _recentGcs = [];
  List<dynamic> _recentGdms = [];
  final List<String> _selectedGcs = [];
  final List<String> _selectedGdms = [];

  bool _isLoading = false;
  bool _hasMoreGcs = true;
  bool _hasMoreGdms = true;
  int _gcPage = 1;
  int _gdmPage = 1;
  Timer? _debounce;

  final ScrollController _pageScrollController = ScrollController();
  final ScrollController _gcScrollController = ScrollController();
  final ScrollController _gdmScrollController = ScrollController();

  // Print state
  bool _isPrinting = false;
  String _gcPaperMode = 'a5'; // 'a5' (default) or 'a4_half'

  @override
  void initState() {
    super.initState();
    _loadPaperMode();
    _fetchGcs(1);
    _fetchGdms(1);

    _gcScrollController.addListener(() {
      if (_gcScrollController.position.pixels >=
              _gcScrollController.position.maxScrollExtent - 200 &&
          !_isLoading &&
          _hasMoreGcs) {
        _gcPage++;
        _fetchGcs(_gcPage);
      }
    });

    _gdmScrollController.addListener(() {
      if (_gdmScrollController.position.pixels >=
              _gdmScrollController.position.maxScrollExtent - 200 &&
          !_isLoading &&
          _hasMoreGdms) {
        _gdmPage++;
        _fetchGdms(_gdmPage);
      }
    });
  }

  @override
  void dispose() {
    _gcInputController.dispose();
    _gdmInputController.dispose();
    _gcSearchController.dispose();
    _gdmSearchController.dispose();
    _pageScrollController.dispose();
    _gcScrollController.dispose();
    _gdmScrollController.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onGcSearchChanged(String query) {
    if (_debounce?.isActive ?? false) _debounce!.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () {
      _gcPage = 1;
      _recentGcs.clear();
      _selectedGcs.clear();
      _hasMoreGcs = true;
      _fetchGcs(_gcPage);
    });
  }

  void _onGdmSearchChanged(String query) {
    if (_debounce?.isActive ?? false) _debounce!.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () {
      _gdmPage = 1;
      _recentGdms.clear();
      _selectedGdms.clear();
      _hasMoreGdms = true;
      _fetchGdms(_gdmPage);
    });
  }

  Future<void> _fetchGcs(int page) async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final res = await ApiService.getGcsRaw(
        page: page,
        limit: 25,
        query: _gcSearchController.text,
      );
      if (mounted) {
        setState(() {
          if (page == 1) {
            _recentGcs = res;
          } else {
            final existingIds = _recentGcs.map((g) => g['id']).toSet();
            _recentGcs.addAll(res.where((g) => !existingIds.contains(g['id'])));
          }
          _hasMoreGcs = res.length >= 25;
        });
      }
    } catch (e) {
      debugPrint('Error fetching GCs: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _fetchGdms(int page) async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final res = await ApiService.getRecentGdms(
        page: page,
        limit: 25,
        query: _gdmSearchController.text,
      );
      if (mounted) {
        setState(() {
          if (page == 1) {
            _recentGdms = res;
          } else {
            final existingIds = _recentGdms.map((g) => g['id']).toSet();
            _recentGdms.addAll(res.where((g) => !existingIds.contains(g['id'])));
          }
          _hasMoreGdms = res.length >= 25;
        });
      }
    } catch (e) {
      debugPrint('Error fetching GDMs: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _loadPaperMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('gc_print_paper_mode');
      if (mounted && (saved == 'a5' || saved == 'a4_half')) {
        setState(() => _gcPaperMode = saved!);
      }
    } catch (_) {}
  }

  Future<void> _savePaperMode(String mode) async {
    setState(() => _gcPaperMode = mode);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('gc_print_paper_mode', mode);
    } catch (_) {}
  }

  List<dynamic> get _visibleGcs {
    if (_companyFilter == 'ALL') return _recentGcs;
    final pfx = _companyFilter == 'AP' ? 'AP-' : 'BELL-';
    return _recentGcs
        .where((g) => (g['gcNumber'] ?? '').toString().toUpperCase().startsWith(pfx))
        .toList();
  }

  List<dynamic> get _visibleGdms {
    if (_companyFilter == 'ALL') return _recentGdms;
    final pfx = _companyFilter == 'AP' ? 'AP-' : 'BELL-';
    return _recentGdms
        .where((g) => (g['gdmNumber'] ?? '').toString().toUpperCase().startsWith(pfx))
        .toList();
  }

  Future<void> _triggerQuickGcPrint() async {
    final rawIn = _gcInputController.text.trim().toUpperCase();
    if (rawIn.isEmpty || _isPrinting) return;
    final gcOrGdmNo = (rawIn.startsWith('AP-') ||
            rawIn.startsWith('BELL-') ||
            rawIn.startsWith('RET-'))
        ? rawIn
        : '$_gcPrefix-$rawIn';

    if (_gcSearchMode == 'gdm') {
      setState(() => _isPrinting = true);
      try {
        final gdm = await ApiService.getGdmDetails(gcOrGdmNo);
        final attachedGcs = (gdm['gcs'] as List? ?? [])
            .map((g) => g['gcNumber']?.toString() ?? '')
            .where((s) => s.isNotEmpty)
            .toList();
        if (!mounted) return;
        setState(() => _isPrinting = false);
        if (attachedGcs.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('No GCs attached to GDM $gcOrGdmNo')),
          );
          return;
        }
        _showGcCopiesModal(attachedGcs, initialCopies: ['LORRY COPY']);
      } catch (e) {
        if (mounted) {
          setState(() => _isPrinting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to load GDM $gcOrGdmNo: $e')),
          );
        }
      }
    } else {
      _showGcCopiesModal([gcOrGdmNo]);
    }
  }

  void _triggerQuickGdmPrint() {
    final rawIn = _gdmInputController.text.trim().toUpperCase();
    if (rawIn.isEmpty || _isPrinting) return;
    final gdmNo = (rawIn.startsWith('AP-') || rawIn.startsWith('BELL-'))
        ? rawIn
        : '$_gdmPrefix-$rawIn';
    _showGdmFormatModal([gdmNo]);
  }

  void _showGcCopiesModal(List<String> gcNumbers, {List<String>? initialCopies}) {
    final List<String> selectedCopies =
        List<String>.from(initialCopies ?? ['CONSIGNOR COPY', 'CONSIGNEE COPY']);
    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Text(
                gcNumbers.length == 1
                    ? 'Print ${gcNumbers.first}'
                    : 'Print ${gcNumbers.length} GCs',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16.5),
              ),
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Select copies to include in this print job.',
                      style: TextStyle(fontSize: 12.5, color: _slate500),
                    ),
                    const SizedBox(height: 14),
                    ...['CONSIGNOR COPY', 'CONSIGNEE COPY', 'LORRY COPY'].map((copy) {
                      final isSelected = selectedCopies.contains(copy);
                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () {
                          setModalState(() {
                            if (isSelected) {
                              selectedCopies.remove(copy);
                            } else {
                              selectedCopies.add(copy);
                            }
                          });
                        },
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 7),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: isSelected ? const Color(0xFFEEF2FF) : Colors.transparent,
                            border: Border.all(
                              color: isSelected ? const Color(0xFF4F46E5) : _slate200,
                              width: isSelected ? 1.6 : 1,
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isSelected ? Icons.check_box : Icons.check_box_outline_blank,
                                size: 19,
                                color: isSelected ? const Color(0xFF4F46E5) : _slate500,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                copy,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: isSelected ? const Color(0xFF312E81) : _slate700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 8),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'PAPER LOADED IN PRINTER',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: _slate500,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () {
                              _savePaperMode('a5');
                              setModalState(() {});
                            },
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                              decoration: BoxDecoration(
                                color: _gcPaperMode == 'a5' ? const Color(0xFFEEF2FF) : Colors.transparent,
                                border: Border.all(
                                  color: _gcPaperMode == 'a5' ? const Color(0xFF4F46E5) : _slate200,
                                  width: _gcPaperMode == 'a5' ? 1.6 : 1,
                                ),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    'A5 Paper',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: _gcPaperMode == 'a5' ? const Color(0xFF312E81) : _slate700,
                                    ),
                                  ),
                                  const Text('Pre-cut A5 sheet', style: TextStyle(fontSize: 10, color: _slate500)),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: InkWell(
                            onTap: () {
                              _savePaperMode('a4_half');
                              setModalState(() {});
                            },
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                              decoration: BoxDecoration(
                                color: _gcPaperMode == 'a4_half' ? const Color(0xFFECFDF5) : Colors.transparent,
                                border: Border.all(
                                  color: _gcPaperMode == 'a4_half' ? const Color(0xFF059669) : _slate200,
                                  width: _gcPaperMode == 'a4_half' ? 1.6 : 1,
                                ),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    'A4 (2-in-1)',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: _gcPaperMode == 'a4_half' ? const Color(0xFF065F46) : _slate700,
                                    ),
                                  ),
                                  const Text('2 copies per A4 sheet', style: TextStyle(fontSize: 10, color: _slate500)),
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
              actionsAlignment: MainAxisAlignment.end,
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel', style: TextStyle(color: _slate500, fontWeight: FontWeight.w700)),
                ),
                ElevatedButton.icon(
                  onPressed: selectedCopies.isEmpty
                      ? null
                      : () async {
                          Navigator.pop(ctx);
                          await _printGcs(gcNumbers, selectedCopies, directPrint: false);
                        },
                  icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                  label: const Text('Preview / PDF'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF4F46E5),
                    foregroundColor: Colors.white,
                  ),
                ),
                if (PrintHelper.isDesktop)
                  ElevatedButton.icon(
                    onPressed: selectedCopies.isEmpty
                        ? null
                        : () async {
                            Navigator.pop(ctx);
                            await _printGcs(gcNumbers, selectedCopies, directPrint: true);
                          },
                    icon: const Icon(Icons.bolt_rounded, size: 16),
                    label: const Text('Direct Print'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _dispatchPdfBytes(
    Uint8List pdfBytes, {
    required bool directPrint,
    PdfPageFormat format = PdfPageFormat.a4,
    String fileName = 'TransportERP_Print.pdf',
  }) async {
    if (!mounted) return;
    await PrintHelper.printPdf(
      context,
      pdfBytes: pdfBytes,
      fileName: fileName,
      format: format,
      directPrint: directPrint,
    );
  }

  Future<void> _printGcs(
    List<String> gcNumbers,
    List<String> copies, {
    required bool directPrint,
  }) async {
    setState(() => _isPrinting = true);
    try {
      if (gcNumbers.isEmpty) return;

      final gcFutures = gcNumbers.map((id) => ApiService.fetchGcRaw(id));
      final gcs = await Future.wait(gcFutures);

      final pdfBytes = await PdfService.generateGcPdf(
        gcs,
        copies,
        paperMode: _gcPaperMode,
      );
      final targetFormat = _gcPaperMode == 'a4_half'
          ? PdfPageFormat.a4
          : PdfPageFormat.a5.landscape;
      final fileName = gcNumbers.length == 1
          ? '${gcNumbers.first}.pdf'
          : 'Batch_${gcNumbers.length}_GCs.pdf';
      await _dispatchPdfBytes(
        pdfBytes,
        directPrint: directPrint,
        format: targetFormat,
        fileName: fileName,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error printing GC: $e'), backgroundColor: Colors.red.shade700),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  void _showGdmFormatModal(List<String> gdmNumbers) {
    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Text(
                gdmNumbers.length == 1
                    ? 'Print GDM ${gdmNumbers.first}'
                    : 'Print ${gdmNumbers.length} GDMs',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16.5),
              ),
              content: SizedBox(
                width: 340,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Choose the format for your Delivery Memo.',
                      style: TextStyle(fontSize: 12.5, color: _slate500),
                    ),
                    const SizedBox(height: 14),
                    ...[
                      {'id': 'gdm', 'label': 'Standard GDM'},
                      {'id': 'cewb', 'label': 'CEWB Format'},
                      {'id': 'gdm-combined', 'label': 'Combined (GDM + CEWB)'},
                    ].map((format) {
                      final isSelected = _gdmPrintType == format['id'];
                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () {
                          setModalState(() => _gdmPrintType = format['id']!);
                          setState(() {});
                        },
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 7),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: isSelected ? const Color(0xFFECFDF5) : Colors.transparent,
                            border: Border.all(
                              color: isSelected ? const Color(0xFF059669) : _slate200,
                              width: isSelected ? 1.6 : 1,
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                                size: 19,
                                color: isSelected ? const Color(0xFF059669) : _slate500,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                format['label']!,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: isSelected ? const Color(0xFF065F46) : _slate700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
              actionsAlignment: MainAxisAlignment.end,
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel', style: TextStyle(color: _slate500, fontWeight: FontWeight.w700)),
                ),
                ElevatedButton.icon(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    await _printGdms(gdmNumbers, directPrint: false);
                  },
                  icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                  label: const Text('Preview / PDF'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F766E),
                    foregroundColor: Colors.white,
                  ),
                ),
                if (PrintHelper.isDesktop)
                  ElevatedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _printGdms(gdmNumbers, directPrint: true);
                    },
                    icon: const Icon(Icons.bolt_rounded, size: 16),
                    label: const Text('Direct Print'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _printGdms(List<String> gdmNumbers, {required bool directPrint}) async {
    setState(() => _isPrinting = true);
    try {
      if (gdmNumbers.isEmpty) return;
      final gdmFutures = gdmNumbers.map((gdmNo) => ApiService.getGdmDetails(gdmNo));
      final gdms = await Future.wait(gdmFutures);
      final pdfBytes = await PdfService.generateGdmsPdf(gdms, format: _gdmPrintType);
      final fileName = gdmNumbers.length == 1
          ? 'GDM_${gdmNumbers.first}_$_gdmPrintType.pdf'
          : 'Batch_${gdmNumbers.length}_GDMs_$_gdmPrintType.pdf';
      await _dispatchPdfBytes(pdfBytes, directPrint: directPrint, fileName: fileName);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error printing GDM: $e'), backgroundColor: Colors.red.shade700),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  Widget _buildQuickPrintCard({
    required IconData icon,
    required Color color,
    required List<Color> gradient,
    required String title,
    required String subtitle,
    required String prefix,
    required ValueChanged<String> onPrefixChange,
    required TextEditingController controller,
    required String hintText,
    required VoidCallback onPrint,
    Widget? headerTrailing,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _slate200),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Compact Header Row
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: gradient,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 19, color: Colors.white),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.2,
                        color: _slate900,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(fontSize: 11.5, color: _slate500, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
              if (headerTrailing != null) headerTrailing,
            ],
          ),
          const SizedBox(height: 14),
          // Input + Enter-to-Print Row
          Row(
            children: [
              Container(
                height: 40,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: _slate100,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: _slate200),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildPrefixBtn('AP', prefix == 'AP', color, () => onPrefixChange('AP')),
                    _buildPrefixBtn('BELL', prefix == 'BELL', color, () => onPrefixChange('BELL')),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: TextField(
                    controller: controller,
                    textAlignVertical: TextAlignVertical.center,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      fontFamily: 'monospace',
                    ),
                    onSubmitted: (_) => onPrint(),
                    decoration: InputDecoration(
                      isDense: false,
                      constraints: const BoxConstraints.tightFor(height: 40),
                      hintText: hintText,
                      hintStyle: const TextStyle(
                        fontSize: 12.5,
                        fontFamily: '',
                        fontWeight: FontWeight.w500,
                        color: _slate500,
                      ),
                      filled: true,
                      fillColor: _slate50,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: const BorderSide(color: _slate200),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: const BorderSide(color: _slate200),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide(color: color, width: 1.6),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 40,
                child: ElevatedButton.icon(
                  onPressed: _isPrinting ? null : onPrint,
                  icon: _isPrinting
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.print_rounded, size: 17),
                  label: Text(
                    _isPrinting ? 'Loading...' : 'Print',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: color,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                    elevation: 0,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPrefixBtn(String text, bool isSelected, Color activeColor, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          boxShadow: isSelected
              ? [BoxShadow(color: _slate900.withValues(alpha: 0.08), blurRadius: 3)]
              : null,
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w900,
            color: isSelected ? activeColor : _slate500,
          ),
        ),
      ),
    );
  }

  Widget _buildMiniModeChip(String label, bool active, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          boxShadow: active
              ? [BoxShadow(color: _slate900.withValues(alpha: 0.08), blurRadius: 3)]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: active ? color : _slate500,
          ),
        ),
      ),
    );
  }

  int _totalPkgsForRawGc(Map<dynamic, dynamic> gc) {
    final goods = gc['goods'] as List?;
    if (goods == null || goods.isEmpty) {
      return int.tryParse((gc['totalArticles'] ?? '0').toString()) ?? 0;
    }
    int sum = 0;
    for (final item in goods) {
      if (item is Map) {
        sum += int.tryParse((item['articleCount'] ?? item['articles'] ?? '0').toString()) ?? 0;
      }
    }
    return sum;
  }

  Widget _buildBatchSection() {
    final isGc = _activeTab == 'GC';
    final accent = isGc ? const Color(0xFF4F46E5) : const Color(0xFF0F766E);
    final visibleList = isGc ? _visibleGcs : _visibleGdms;
    final selectedCount = isGc ? _selectedGcs.length : _selectedGdms.length;
    final allVisibleChecked = visibleList.isNotEmpty &&
        visibleList.every((row) {
          final key = (isGc ? row['gcNumber'] : row['gdmNumber'])?.toString() ?? '';
          return isGc ? _selectedGcs.contains(key) : _selectedGdms.contains(key);
        });

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _slate200),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // Unified Tab + Filter + Search + Print Selected Toolbar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: _slate50,
              border: Border(bottom: BorderSide(color: _slate200)),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 8,
              children: [
                // Left: GC/GDM Tabs + ALL/AP/BELL Company Pills
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: _slate100,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: _slate200),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildMiniModeChip(
                            'All GCs (${_recentGcs.length})',
                            isGc,
                            const Color(0xFF4F46E5),
                            () => setState(() => _activeTab = 'GC'),
                          ),
                          _buildMiniModeChip(
                            'All GDMs (${_recentGdms.length})',
                            !isGc,
                            const Color(0xFF0F766E),
                            () => setState(() => _activeTab = 'GDM'),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: _slate100,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: _slate200),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: ['ALL', 'AP', 'BELL'].map((c) {
                          final active = _companyFilter == c;
                          return _buildMiniModeChip(
                            c,
                            active,
                            const Color(0xFF1D4ED8),
                            () => setState(() => _companyFilter = c),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),

                // Right: Search + Print Selected Button
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 240,
                      height: 36,
                      child: TextField(
                        controller: isGc ? _gcSearchController : _gdmSearchController,
                        onChanged: isGc ? _onGcSearchChanged : _onGdmSearchChanged,
                        textAlignVertical: TextAlignVertical.center,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        decoration: InputDecoration(
                          isDense: false,
                          constraints: const BoxConstraints.tightFor(height: 36),
                          hintText: isGc ? 'Search GC #, Party...' : 'Search GDM #, Vehicle...',
                          hintStyle: const TextStyle(fontSize: 12, color: _slate500),
                          prefixIcon: const Icon(Icons.search_rounded, size: 16, color: _slate500),
                          filled: true,
                          fillColor: Colors.white,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(color: _slate200),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(color: _slate200),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 36,
                      child: ElevatedButton.icon(
                        onPressed: selectedCount == 0 || _isPrinting
                            ? null
                            : () {
                                if (isGc) {
                                  _showGcCopiesModal(_selectedGcs);
                                } else {
                                  _showGdmFormatModal(_selectedGdms);
                                }
                              },
                        icon: const Icon(Icons.print_rounded, size: 15),
                        label: Text(
                          'Print Selected ($selectedCount)',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          elevation: 0,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Sticky Column Header Strip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            color: _slate100,
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  height: 24,
                  child: Checkbox(
                    value: allVisibleChecked,
                    activeColor: accent,
                    onChanged: (val) {
                      setState(() {
                        if (isGc) {
                          if (val == true) {
                            for (final g in visibleList) {
                              final numStr = (g['gcNumber'] ?? '').toString();
                              if (numStr.isNotEmpty && !_selectedGcs.contains(numStr)) {
                                _selectedGcs.add(numStr);
                              }
                            }
                          } else {
                            for (final g in visibleList) {
                              _selectedGcs.remove((g['gcNumber'] ?? '').toString());
                            }
                          }
                        } else {
                          if (val == true) {
                            for (final g in visibleList) {
                              final numStr = (g['gdmNumber'] ?? '').toString();
                              if (numStr.isNotEmpty && !_selectedGdms.contains(numStr)) {
                                _selectedGdms.add(numStr);
                              }
                            }
                          } else {
                            for (final g in visibleList) {
                              _selectedGdms.remove((g['gdmNumber'] ?? '').toString());
                            }
                          }
                        }
                      });
                    },
                  ),
                ),
                const SizedBox(width: 8),
                if (isGc) ...[
                  const SizedBox(width: 96, child: Text('GC NO', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _slate700))),
                  const SizedBox(width: 86, child: Text('DATE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _slate700))),
                  const Expanded(flex: 3, child: Text('CONSIGNOR', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _slate700))),
                  const SizedBox(width: 12),
                  const Expanded(flex: 3, child: Text('CONSIGNEE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _slate700))),
                  const SizedBox(width: 10),
                  const SizedBox(width: 110, child: Text('TO CITY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _slate700))),
                  const SizedBox(width: 52, child: Text('PKGS', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _slate700))),
                  const SizedBox(width: 86, child: Text('FREIGHT', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _slate700))),
                  const SizedBox(width: 54, child: Text('PRINT', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _slate700))),
                ] else ...[
                  const SizedBox(width: 110, child: Text('GDM NO', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                  const SizedBox(width: 90, child: Text('DATE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                  const Expanded(flex: 2, child: Text('VEHICLE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                  const Expanded(flex: 3, child: Text('DESTINATION / TO NAME', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                  const SizedBox(width: 68, child: Text('GCs', textAlign: TextAlign.right, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                  const SizedBox(width: 54, child: Text('PRINT', textAlign: TextAlign.center, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: _slate700))),
                ],
              ],
            ),
          ),
          const Divider(height: 1, color: _slate200),

          // Scrollable Table Rows
          SizedBox(
            height: 430,
            child: isGc ? _buildGcTable(visibleList) : _buildGdmTable(visibleList),
          ),
        ],
      ),
    );
  }

  Widget _buildGcTable(List<dynamic> list) {
    if (list.isEmpty && !_isLoading) {
      return const Center(
        child: Text('No GCs match this filter.', style: TextStyle(color: _slate500, fontSize: 13)),
      );
    }
    return SmoothMouseScroll(
      controller: _gcScrollController,
      child: ListView.separated(
        controller: _gcScrollController,
        padding: EdgeInsets.zero,
        itemCount: list.length + (_hasMoreGcs && _companyFilter == 'ALL' ? 1 : 0),
        separatorBuilder: (_, __) => const Divider(height: 1, color: _slate100),
        itemBuilder: (context, index) {
          if (index == list.length) {
            return const Padding(
              padding: EdgeInsets.all(14),
              child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
            );
          }
          final gc = list[index] as Map;
          final number = gc['gcNumber']?.toString() ?? '';
          final dateStr = gc['date']?.toString().split('T').first ?? '';
          final cnor = (gc['consignor']?['name'] ?? gc['consignorName'] ?? '-').toString();
          final cnee = (gc['consignee']?['name'] ?? gc['consigneeName'] ?? '-').toString();
          final city = (gc['consignee']?['city'] ?? gc['destination'] ?? '-').toString();
          final pkgs = _totalPkgsForRawGc(gc);
          final freightVal = double.tryParse((gc['freightTotal'] ?? '0').toString()) ?? 0;
          final isSelected = _selectedGcs.contains(number);

          return Material(
            color: isSelected
                ? const Color(0xFFEEF2FF)
                : (index.isOdd ? const Color(0xFFFAFBFC) : Colors.white),
            child: InkWell(
              onTap: () {
                setState(() {
                  if (isSelected) {
                    _selectedGcs.remove(number);
                  } else {
                    _selectedGcs.add(number);
                  }
                });
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      height: 24,
                      child: Checkbox(
                        value: isSelected,
                        activeColor: const Color(0xFF4F46E5),
                        onChanged: (val) {
                          setState(() {
                            if (val == true) {
                              _selectedGcs.add(number);
                            } else {
                              _selectedGcs.remove(number);
                            }
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 96,
                      child: Text(
                        number,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: Color(0xFF3730A3),
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 86,
                      child: Text(dateStr, style: const TextStyle(fontSize: 12, color: _slate500)),
                    ),
                    Expanded(
                      flex: 3,
                      child: Text(
                        cnor,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: _slate900, height: 1.25),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: Text(
                        cnee,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _slate700, height: 1.25),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 110,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: _slate100,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            city,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _slate700),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text(
                        '$pkgs',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: _slate900,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 86,
                      child: Text(
                        '₹${freightVal.toStringAsFixed(0)}',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF059669),
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 54,
                      child: Center(
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          tooltip: 'Print $number',
                          icon: const Icon(Icons.print_rounded, size: 17, color: Color(0xFF4F46E5)),
                          onPressed: _isPrinting ? null : () => _showGcCopiesModal([number]),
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
    );
  }

  Widget _buildGdmTable(List<dynamic> list) {
    if (list.isEmpty && !_isLoading) {
      return const Center(
        child: Text('No GDMs match this filter.', style: TextStyle(color: _slate500, fontSize: 13)),
      );
    }
    return SmoothMouseScroll(
      controller: _gdmScrollController,
      child: ListView.separated(
        controller: _gdmScrollController,
        padding: EdgeInsets.zero,
        itemCount: list.length + (_hasMoreGdms && _companyFilter == 'ALL' ? 1 : 0),
        separatorBuilder: (_, __) => const Divider(height: 1, color: _slate100),
        itemBuilder: (context, index) {
          if (index == list.length) {
            return const Padding(
              padding: EdgeInsets.all(14),
              child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
            );
          }
          final gdm = list[index] as Map;
          final number = gdm['gdmNumber']?.toString() ?? '';
          final dateStr = gdm['date']?.toString().split('T').first ?? '';
          final vehicle = (gdm['vehicle']?['vehicleNumber'] ?? '-').toString();
          final dest = (gdm['deliveryAt'] ?? gdm['toName'] ?? gdm['destination'] ?? '-').toString();
          final gcCount = (gdm['gcs'] as List?)?.length ?? 0;
          final isSelected = _selectedGdms.contains(number);

          return Material(
            color: isSelected
                ? const Color(0xFFECFDF5)
                : (index.isOdd ? const Color(0xFFFAFBFC) : Colors.white),
            child: InkWell(
              onTap: () {
                setState(() {
                  if (isSelected) {
                    _selectedGdms.remove(number);
                  } else {
                    _selectedGdms.add(number);
                  }
                });
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      height: 24,
                      child: Checkbox(
                        value: isSelected,
                        activeColor: const Color(0xFF0F766E),
                        onChanged: (val) {
                          setState(() {
                            if (val == true) {
                              _selectedGdms.add(number);
                            } else {
                              _selectedGdms.remove(number);
                            }
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 110,
                      child: Text(
                        number,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                          color: Color(0xFF0F766E),
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 90,
                      child: Text(dateStr, style: const TextStyle(fontSize: 11.5, color: _slate500)),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        vehicle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _slate900),
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Text(
                        dest,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: _slate700),
                      ),
                    ),
                    SizedBox(
                      width: 68,
                      child: Text(
                        '$gcCount GCs',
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
                      width: 54,
                      child: Center(
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          tooltip: 'Print GDM $number',
                          icon: const Icon(Icons.print_rounded, size: 17, color: Color(0xFF0F766E)),
                          onPressed: _isPrinting ? null : () => _showGdmFormatModal([number]),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final gcCard = _buildQuickPrintCard(
      icon: Icons.receipt_long_rounded,
      color: const Color(0xFFD97706),
      gradient: const [Color(0xFFD97706), Color(0xFFF59E0B)],
      title: 'Lorry Receipt (GC)',
      subtitle: _gcSearchMode == 'gc'
          ? 'Type GC No & press Enter'
          : 'Type GDM No to print all attached GCs',
      prefix: _gcPrefix,
      onPrefixChange: (p) => setState(() => _gcPrefix = p),
      controller: _gcInputController,
      hintText: _gcSearchMode == 'gc' ? 'e.g. 5012 (Enter)' : 'GDM No (Enter)',
      onPrint: _triggerQuickGcPrint,
      headerTrailing: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: _slate100,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _slate200),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildMiniModeChip(
              'By GC',
              _gcSearchMode == 'gc',
              const Color(0xFFD97706),
              () => setState(() => _gcSearchMode = 'gc'),
            ),
            _buildMiniModeChip(
              'By GDM',
              _gcSearchMode == 'gdm',
              const Color(0xFFD97706),
              () => setState(() => _gcSearchMode = 'gdm'),
            ),
          ],
        ),
      ),
    );

    final gdmCard = _buildQuickPrintCard(
      icon: Icons.local_shipping_rounded,
      color: const Color(0xFF059669),
      gradient: const [Color(0xFF059669), Color(0xFF10B981)],
      title: 'Delivery Memo (GDM)',
      subtitle: 'Type GDM No & press Enter (A4)',
      prefix: _gdmPrefix,
      onPrefixChange: (p) => setState(() => _gdmPrefix = p),
      controller: _gdmInputController,
      hintText: 'e.g. 1005 (Enter)',
      onPrint: _triggerQuickGdmPrint,
      headerTrailing: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: _slate100,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _slate200),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildMiniModeChip('GDM', _gdmPrintType == 'gdm', const Color(0xFF059669), () => setState(() => _gdmPrintType = 'gdm')),
            _buildMiniModeChip('CEWB', _gdmPrintType == 'cewb', const Color(0xFF059669), () => setState(() => _gdmPrintType = 'cewb')),
            _buildMiniModeChip('Both', _gdmPrintType == 'gdm-combined', const Color(0xFF059669), () => setState(() => _gdmPrintType = 'gdm-combined')),
          ],
        ),
      ),
    );

    return Scaffold(
      backgroundColor: _slate50,
      body: SmoothMouseScroll(
        controller: _pageScrollController,
        child: SingleChildScrollView(
          controller: _pageScrollController,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1220),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Compact Top Header + Paper Mode Pill
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(colors: [Color(0xFF5B21B6), Color(0xFF7C3AED)]),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.print_rounded, color: Colors.white, size: 20),
                          ),
                          const SizedBox(width: 12),
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Print Hub',
                                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: _slate900, letterSpacing: -0.3),
                              ),
                              Text(
                                'Quick-print or batch-print Lorry Receipts & Delivery Memos',
                                style: TextStyle(fontSize: 12, color: _slate500, fontWeight: FontWeight.w500),
                              ),
                            ],
                          ),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_isPrinting) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEEF2FF),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFFC7D2FE)),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF4F46E5))),
                                  SizedBox(width: 7),
                                  Text('Preparing PDF...', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF4338CA))),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          const Text('GC Paper:', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _slate500)),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: _slate100,
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: _slate200),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _buildMiniModeChip(
                                  'A5 Landscape',
                                  _gcPaperMode == 'a5',
                                  const Color(0xFF4F46E5),
                                  () => _savePaperMode('a5'),
                                ),
                                _buildMiniModeChip(
                                  'A4 (2-in-1)',
                                  _gcPaperMode == 'a4_half',
                                  const Color(0xFF059669),
                                  () => _savePaperMode('a4_half'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Equal-Height Responsive Quick Print Cards
                  LayoutBuilder(
                    builder: (context, constraints) {
                      if (constraints.maxWidth >= 780) {
                        return IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: gcCard),
                              const SizedBox(width: 14),
                              Expanded(child: gdmCard),
                            ],
                          ),
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          gcCard,
                          const SizedBox(height: 12),
                          gdmCard,
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 14),

                  // Compact Batch Printing Ledger Table
                  _buildBatchSection(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
