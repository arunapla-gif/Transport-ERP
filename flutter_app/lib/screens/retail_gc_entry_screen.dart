import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/consignor.dart';
import '../models/consignee.dart';
import '../models/gc.dart';
import '../services/api_service.dart';
import '../services/pdf_service.dart';
import '../services/print_helper.dart';
import '../widgets/city_autocomplete_field.dart';

class RetailGcEntryScreen extends StatefulWidget {
  const RetailGcEntryScreen({super.key});

  @override
  State<RetailGcEntryScreen> createState() => _RetailGcEntryScreenState();
}

class _RetailGcEntryScreenState extends State<RetailGcEntryScreen> {
  final ImagePicker _picker = ImagePicker();
  final ScrollController _scrollController = ScrollController();

  // Direct walk-in / auto-filled controllers (no mandatory master popup)
  Consignor? _matchedSender;
  final TextEditingController _senderGstinController = TextEditingController();
  final TextEditingController _senderPhoneController = TextEditingController();
  final TextEditingController _senderNameController = TextEditingController();
  final TextEditingController _senderCityController = TextEditingController(text: 'SIVAKASI');
  bool _isVerifyingSenderGst = false;

  Consignee? _matchedReceiver;
  final TextEditingController _receiverPhoneController = TextEditingController();
  final TextEditingController _receiverNameController = TextEditingController();
  final TextEditingController _destinationCityController = TextEditingController();
  String _receiverGstin = '';

  // Parcel, Invoice & Freight state
  final TextEditingController _articlesController = TextEditingController(text: '1');
  final TextEditingController _goodsDescController = TextEditingController(text: 'Retail Goods');
  final TextEditingController _invoiceNoController = TextEditingController();
  final TextEditingController _invoiceValController = TextEditingController();
  final TextEditingController _freightTotalController = TextEditingController();
  String _freightType = 'To Pay';
  String _selectedGodown = '';

  // AI Photo Scan state
  Uint8List? _scannedImageBytes;
  bool _isScanningPhoto = false;
  bool _wasAiFilled = false;
  bool _isLookingUpSenderPhone = false;
  bool _isLookingUpReceiverPhone = false;

  // Save & Post-Save state
  List<dynamic> _godowns = [];
  bool _isLoadingGodowns = false;
  bool _isSaving = false;
  bool _isPrinting = false;
  String? _errorMessage;
  String? _successMessage;
  Gc? _createdGc;
  Map<String, dynamic>? _createdGcRaw;

  static const List<String> _quickCities = [
    'CHENNAI',
    'BENGALURU',
    'COIMBATORE',
    'MADURAI',
    'TRICHY',
    'SALEM',
    'HYDERABAD',
  ];

  static const List<int> _quickFreights = [100, 150, 200, 250, 300, 500];

  @override
  void initState() {
    super.initState();
    _fetchGodowns();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _senderGstinController.dispose();
    _senderPhoneController.dispose();
    _senderNameController.dispose();
    _senderCityController.dispose();
    _receiverPhoneController.dispose();
    _receiverNameController.dispose();
    _destinationCityController.dispose();
    _articlesController.dispose();
    _goodsDescController.dispose();
    _invoiceNoController.dispose();
    _invoiceValController.dispose();
    _freightTotalController.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _showError(String msg) {
    setState(() => _errorMessage = msg);
    _scrollToTop();
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(msg, style: const TextStyle(fontWeight: FontWeight.w600)),
            backgroundColor: const Color(0xFFDC2626),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  Future<void> _fetchGodowns() async {
    setState(() => _isLoadingGodowns = true);
    try {
      final list = await ApiService.getGodowns();
      if (mounted) {
        setState(() {
          _godowns = list;
          if (_godowns.isNotEmpty) {
            _selectedGodown = _godowns.first['name']?.toString().trim() ?? '';
          }
          _isLoadingGodowns = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingGodowns = false);
    }
  }

  void _resetForm() {
    FocusScope.of(context).unfocus();
    setState(() {
      _matchedSender = null;
      _senderGstinController.clear();
      _senderPhoneController.clear();
      _senderNameController.clear();
      _senderCityController.text = 'SIVAKASI';
      _isVerifyingSenderGst = false;

      _matchedReceiver = null;
      _receiverPhoneController.clear();
      _receiverNameController.clear();
      _destinationCityController.clear();
      _receiverGstin = '';

      _articlesController.text = '1';
      _goodsDescController.text = 'Retail Goods';
      _invoiceNoController.clear();
      _invoiceValController.clear();
      _freightTotalController.clear();
      _freightType = 'To Pay';

      _scannedImageBytes = null;
      _wasAiFilled = false;
      _errorMessage = null;
      _successMessage = null;
      _createdGc = null;
      _createdGcRaw = null;
    });
    _scrollToTop();
  }

  // --- Tap-to-Zoom Full-Screen Scanned Photo ---
  void _openZoomedPhoto() {
    if (_scannedImageBytes == null) return;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(10),
        child: Stack(
          children: [
            InteractiveViewer(
              minScale: 0.8,
              maxScale: 5.0,
              child: Center(child: Image.memory(_scannedImageBytes!)),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: CircleAvatar(
                backgroundColor: Colors.black54,
                child: IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- AI Photo Scan (Camera or Gallery) ---
  Future<void> _scanBillPhoto(ImageSource source) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _errorMessage = null;
      _successMessage = null;
    });
    try {
      final XFile? picked = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 80,
      );
      if (picked == null) return;

      final bytes = await picked.readAsBytes();
      setState(() {
        _scannedImageBytes = bytes;
        _isScanningPhoto = true;
        _wasAiFilled = false;
      });

      final b64 = base64Encode(bytes);
      final ext = picked.name.toLowerCase();
      final mimeType = ext.endsWith('.png') ? 'image/png' : 'image/jpeg';

      final data = await ApiService.scanRetailBill(b64, mimeType: mimeType);

      if (!mounted) return;
      setState(() {
        final sName = (data['senderName'] ?? '').toString().trim();
        final sPhone = (data['senderPhone'] ?? '').toString().trim();
        final sCity = (data['senderCity'] ?? '').toString().trim();
        final sGstin = (data['senderGstin'] ?? '').toString().trim();

        final rName = (data['receiverName'] ?? '').toString().trim();
        final rPhone = (data['receiverPhone'] ?? '').toString().trim();
        final rCity = (data['receiverCity'] ?? '').toString().trim();
        final rGstin = (data['receiverGstin'] ?? '').toString().trim();

        final invNo = (data['invoiceNumber'] ?? '').toString().trim();
        final invVal = (data['invoiceValue'] ?? 0);
        final arts = int.tryParse((data['articles'] ?? '1').toString()) ?? 1;
        final desc = (data['goodsDescription'] ?? '').toString().trim();

        if (sName.isNotEmpty) {
          _senderNameController.text = sName.toUpperCase();
          _matchedSender = null;
        }
        if (sPhone.isNotEmpty) _senderPhoneController.text = sPhone;
        if (sCity.isNotEmpty) _senderCityController.text = sCity.toUpperCase();
        if (sGstin.isNotEmpty) _senderGstinController.text = sGstin.toUpperCase();

        if (rName.isNotEmpty) {
          _receiverNameController.text = rName.toUpperCase();
          _matchedReceiver = null;
        }
        if (rPhone.isNotEmpty) _receiverPhoneController.text = rPhone;
        if (rCity.isNotEmpty) _destinationCityController.text = rCity.toUpperCase();
        if (rGstin.isNotEmpty) _receiverGstin = rGstin.toUpperCase();

        if (invNo.isNotEmpty) _invoiceNoController.text = invNo;
        if (invVal is num && invVal > 0) {
          _invoiceValController.text = invVal.toStringAsFixed(0);
        }
        _articlesController.text = (arts > 0 ? arts : 1).toString();
        if (desc.isNotEmpty) _goodsDescController.text = desc;

        _wasAiFilled = true;
        _isScanningPhoto = false;
      });

      final scannedSenderGstin = _senderGstinController.text.trim().toUpperCase();
      if (scannedSenderGstin.length == 15) {
        await _lookupOrVerifySenderGstin(scannedSenderGstin, fetchGovIfNotFound: false);
      } else if (_senderPhoneController.text.trim().length == 10 &&
          _senderNameController.text.trim().isEmpty) {
        _lookupPartyByPhone(_senderPhoneController.text.trim(), isSender: true);
      }
      if (_receiverPhoneController.text.trim().length == 10 &&
          _receiverNameController.text.trim().isEmpty) {
        _lookupPartyByPhone(_receiverPhoneController.text.trim(), isSender: false);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isScanningPhoto = false);
        _showError(e.toString().replaceAll('Exception:', '').trim());
      }
    }
  }

  // --- Match Sender GSTIN against Consignor Master (B2B + Retail), or Verify via Govt GST ---
  Future<void> _lookupOrVerifySenderGstin(
    String rawGstin, {
    bool fetchGovIfNotFound = true,
  }) async {
    final gstin = rawGstin.trim().toUpperCase();
    if (gstin.length != 15) {
      if (fetchGovIfNotFound) {
        _showError('Please enter a valid 15-character Sender GSTIN');
      }
      return;
    }
    setState(() {
      _isVerifyingSenderGst = true;
      if (fetchGovIfNotFound) _errorMessage = null;
    });
    try {
      final existing = await ApiService.getConsignors(query: gstin, limit: 15);
      Consignor? exactMatch;
      for (final c in existing) {
        if ((c.gstin ?? '').trim().toUpperCase() == gstin) {
          exactMatch = c;
          break;
        }
      }
      if (exactMatch != null && mounted) {
        setState(() {
          _matchedSender = exactMatch;
          _senderGstinController.text = gstin;
          _senderNameController.text = exactMatch!.name;
          if ((exactMatch.city ?? '').trim().isNotEmpty) {
            _senderCityController.text = exactMatch.city!.trim().toUpperCase();
          }
          if (_senderPhoneController.text.trim().isEmpty &&
              (exactMatch.phone ?? '').trim().isNotEmpty) {
            _senderPhoneController.text = exactMatch.phone!.trim();
          }
          _isVerifyingSenderGst = false;
        });
        return;
      }

      if (fetchGovIfNotFound) {
        final res = await ApiService.verifyGST(gstin);
        final taxpayer = res['taxpayerInfo'] is Map
            ? Map<String, dynamic>.from(res['taxpayerInfo'])
            : res;
        final addr = taxpayer['pradr'] is Map && taxpayer['pradr']['addr'] is Map
            ? Map<String, dynamic>.from(taxpayer['pradr']['addr'])
            : <String, dynamic>{};
        final tradeName =
            (taxpayer['tradeNam'] ?? taxpayer['tradeName'] ?? taxpayer['lgnm'] ?? '')
                .toString()
                .trim();
        final city = (addr['loc'] ?? addr['dst'] ?? taxpayer['city'] ?? '')
            .toString()
            .trim();
        if (mounted) {
          setState(() {
            _matchedSender = null;
            _senderGstinController.text = gstin;
            if (tradeName.isNotEmpty) {
              _senderNameController.text = tradeName.toUpperCase();
            }
            if (city.isNotEmpty) {
              _senderCityController.text = city.toUpperCase();
            }
            _isVerifyingSenderGst = false;
          });
        }
      } else if (mounted) {
        setState(() {
          _matchedSender = null;
          _isVerifyingSenderGst = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isVerifyingSenderGst = false);
        if (fetchGovIfNotFound) {
          _showError(e.toString().replaceAll('Exception:', '').trim());
        }
      }
    }
  }

  // --- Phone-First Auto-Fill for Repeat Walk-In Customers ---
  Future<void> _lookupPartyByPhone(String phone, {required bool isSender}) async {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 10) return;
    setState(() {
      if (isSender) {
        _isLookingUpSenderPhone = true;
      } else {
        _isLookingUpReceiverPhone = true;
      }
    });
    try {
      if (isSender) {
        final list = await ApiService.getConsignors(query: digits, limit: 5);
        if (mounted && list.isNotEmpty) {
          final match = list.first;
          setState(() {
            _matchedSender = match;
            if (_senderNameController.text.trim().isEmpty) {
              _senderNameController.text = match.name;
            }
            if ((match.city ?? '').trim().isNotEmpty) {
              _senderCityController.text = match.city!.trim().toUpperCase();
            }
            if (_senderGstinController.text.trim().isEmpty &&
                (match.gstin ?? '').trim().length == 15) {
              _senderGstinController.text = match.gstin!.trim().toUpperCase();
            }
          });
        }
      } else {
        final list = await ApiService.getConsignees(query: digits, limit: 5);
        if (mounted && list.isNotEmpty) {
          final match = list.first;
          setState(() {
            _matchedReceiver = match;
            if (_receiverNameController.text.trim().isEmpty) {
              _receiverNameController.text = match.name;
            }
            if (_destinationCityController.text.trim().isEmpty &&
                (match.city ?? '').trim().isNotEmpty) {
              _destinationCityController.text = match.city!.trim().toUpperCase();
            }
          });
        }
      }
    } catch (_) {
      // Non-blocking convenience lookup
    } finally {
      if (mounted) {
        setState(() {
          if (isSender) {
            _isLookingUpSenderPhone = false;
          } else {
            _isLookingUpReceiverPhone = false;
          }
        });
      }
    }
  }

  Future<int> _resolveOrCreateParty({
    required bool isSender,
    required String name,
    required String phone,
    required String city,
    required String gstin,
    required String branch,
  }) async {
    if (isSender && _matchedSender != null && _matchedSender!.name.toUpperCase() == name.toUpperCase()) {
      return _matchedSender!.id;
    }
    if (!isSender && _matchedReceiver != null && _matchedReceiver!.name.toUpperCase() == name.toUpperCase()) {
      return _matchedReceiver!.id;
    }

    final cleanGstin = gstin.trim().length == 15 ? gstin.trim().toUpperCase() : 'URP';
    final payload = {
      'name': name.trim().toUpperCase(),
      'phone': phone.trim(),
      'city': city.trim().toUpperCase(),
      'gstin': cleanGstin,
      'migrationType': 'RETAIL_WITH_PHONE',
      'branch': branch,
    };

    try {
      if (isSender) {
        final created = await ApiService.saveConsignor(payload);
        return created.id;
      } else {
        final created = await ApiService.saveConsignee(payload);
        return created.id;
      }
    } catch (_) {
      if (isSender) {
        final existing = await ApiService.getConsignors(query: name.trim(), limit: 10);
        if (existing.isNotEmpty) return existing.first.id;
      } else {
        final existing = await ApiService.getConsignees(query: name.trim(), limit: 10);
        if (existing.isNotEmpty) return existing.first.id;
      }
      rethrow;
    }
  }

  Future<void> _handleSave() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _errorMessage = null;
      _successMessage = null;
    });

    final senderName = _senderNameController.text.trim();
    final senderPhone = _senderPhoneController.text.trim();
    final senderCity = _senderCityController.text.trim().isEmpty
        ? 'SIVAKASI'
        : _senderCityController.text.trim();

    final receiverName = _receiverNameController.text.trim();
    final receiverPhone = _receiverPhoneController.text.trim();
    final destCity = _destinationCityController.text.trim();

    if (senderName.isEmpty) {
      _showError('Please enter Sender Name (or scan the bill photo)');
      return;
    }
    if (receiverName.isEmpty) {
      _showError('Please enter Receiver Name (or scan the bill photo)');
      return;
    }
    if (receiverPhone.length < 10) {
      _showError('Please enter a valid 10-digit Receiver mobile number');
      return;
    }
    if (destCity.isEmpty) {
      _showError('Destination City is required');
      return;
    }
    final articles = int.tryParse(_articlesController.text.trim());
    if (articles == null || articles <= 0) {
      _showError('Please enter a valid number of boxes/articles');
      return;
    }
    final freightTotal = double.tryParse(_freightTotalController.text.trim());
    if (freightTotal == null || freightTotal <= 0) {
      _showError('Please enter a valid Freight amount (₹)');
      return;
    }
    if (_selectedGodown.trim().isEmpty) {
      _showError('Please select a Target Godown');
      return;
    }

    setState(() => _isSaving = true);

    try {
      final now = DateTime.now();
      final dateStr =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final timeStr =
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      final branch = ApiService.activeBranch.isNotEmpty ? ApiService.activeBranch : 'MAIN';
      final fyStart = now.month >= 4 ? now.year : now.year - 1;
      final fyStr = '$fyStart-${fyStart + 1}';

      final senderGstin = _senderGstinController.text.trim().toUpperCase();
      final senderId = await _resolveOrCreateParty(
        isSender: true,
        name: senderName,
        phone: senderPhone,
        city: senderCity,
        gstin: senderGstin,
        branch: branch,
      );
      final receiverId = await _resolveOrCreateParty(
        isSender: false,
        name: receiverName,
        phone: receiverPhone,
        city: destCity,
        gstin: _receiverGstin,
        branch: branch,
      );

      // Retail is always THE BELL LORRY AGENCIES (RET-xxxx series -> prints under BELL)
      final String retSeq = await ApiService.getNextGcNumber(mode: 'RET');
      final isPaid = _freightType == 'Paid';
      final invVal = double.tryParse(_invoiceValController.text.trim()) ?? 0.0;
      final goodsDesc = _goodsDescController.text.trim().isEmpty
          ? 'Retail Goods'
          : _goodsDescController.text.trim();

      final payload = {
        'gcNumber': 'RET-$retSeq',
        'branch': branch,
        'financialYear': fyStr,
        'type': 'Retail',
        'date': dateStr,
        'time': timeStr,
        'status': 'Created',
        'origin': senderCity.toUpperCase(),
        'destination': destCity.toUpperCase(),
        'godown': _selectedGodown.trim(),
        'consignorId': senderId,
        'consigneeId': receiverId,
        'senderContactPhone': senderPhone,
        'receiverContactPhone': receiverPhone,
        'invoiceNumber': _invoiceNoController.text.trim(),
        'invoiceValue': invVal,
        'freightType': _freightType == 'Billed' ? 'T.B.B.' : _freightType,
        'freightTotal': freightTotal,
        'freightRate': 0,
        'advancePaid': isPaid ? freightTotal : 0.0,
        'balanceFreight': isPaid ? 0.0 : freightTotal,
        'freightFixed': 'No',
        'actualWeight': 'FIXED',
        'goods': [
          {
            'articles': articles,
            'units': 'Parcels',
            'godown': _selectedGodown.trim(),
            'description': goodsDesc,
            'weight': 10,
            'rate': 0,
            'amount': freightTotal,
          }
        ],
      };

      final gc = await ApiService.createGc(payload);
      final printableRaw = <String, dynamic>{
        ...payload,
        'gcNumber': gc.gcNumber,
        'consignor': {
          'name': senderName.toUpperCase(),
          'city': senderCity.toUpperCase(),
          'phone': senderPhone,
          'gstin': senderGstin.length == 15 ? senderGstin : 'URP',
        },
        'consignee': {
          'name': receiverName.toUpperCase(),
          'city': destCity.toUpperCase(),
          'phone': receiverPhone,
          'gstin': _receiverGstin.length == 15 ? _receiverGstin : 'URP',
        },
      };

      if (mounted) {
        setState(() {
          _createdGc = gc;
          _createdGcRaw = printableRaw;
          _successMessage = 'Bell Retail Bill #${gc.gcNumber} created!';
          _isSaving = false;
        });
        _scrollToTop();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        _showError(e.toString().replaceAll('Exception:', '').trim());
      }
    }
  }

  Future<void> _printGcRaw(Map<String, dynamic> rawGc) async {
    setState(() => _isPrinting = true);
    try {
      final gcNo = (rawGc['gcNumber'] ?? 'Retail_GC').toString();
      final bytes = await PdfService.generateGcPdf(
        [rawGc],
        ['CONSIGNOR COPY', 'CONSIGNEE COPY'],
        paperMode: 'a5',
      );
      if (!mounted) return;
      await PrintHelper.printPdf(
        context,
        pdfBytes: bytes,
        fileName: '${gcNo.replaceAll('/', '_')}.pdf',
        directPrint: false,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Print error: $e'), backgroundColor: Colors.red.shade700),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  Future<void> _shareWhatsAppFor({
    required String gcNumber,
    required String senderName,
    required String receiverName,
    required String destCity,
    required String articles,
    required String freight,
    required String freightType,
    required String targetPhone,
  }) async {
    final digits = targetPhone.replaceAll(RegExp(r'\D'), '');
    final waPhone = digits.length == 10 ? '91$digits' : digits;
    final msg = [
      '🚚 *THE BELL LORRY AGENCIES*',
      '359, Thiruthangal Road, Sivakasi',
      '--------------------------------',
      '🧾 *LR / GC No:* $gcNumber',
      '📤 *From:* ${senderName.toUpperCase()}',
      '📥 *To:* ${receiverName.toUpperCase()} (${destCity.toUpperCase()})',
      '📦 *Articles:* $articles Parcel(s)',
      '💰 *Freight:* ₹$freight ($freightType)',
      '--------------------------------',
      'Thank you for booking with The Bell Lorry Agencies!',
    ].join('\n');

    final url = Uri.parse(
      waPhone.isNotEmpty
          ? 'https://wa.me/$waPhone?text=${Uri.encodeComponent(msg)}'
          : 'https://wa.me/?text=${Uri.encodeComponent(msg)}',
    );
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  // --- Recent Retail Bills Bottom Sheet (Reprint / WhatsApp anytime) ---
  void _openRecentRetailBillsSheet() {
    FocusScope.of(context).unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => _RecentRetailBillsSheet(
        onPrint: (gcNo) async {
          Navigator.of(ctx).pop();
          try {
            final full = await ApiService.getGcDetails(gcNo);
            await _printGcRaw(full);
          } catch (e) {
            if (mounted) _showError('Could not load $gcNo for print: $e');
          }
        },
        onWhatsApp: (raw) {
          Navigator.of(ctx).pop();
          final gcNo = (raw['gcNumber'] ?? '').toString();
          final sName = (raw['consignor']?['name'] ?? raw['consignorName'] ?? '').toString();
          final rName = (raw['consignee']?['name'] ?? raw['consigneeName'] ?? '').toString();
          final city = (raw['consignee']?['city'] ?? raw['destination'] ?? '').toString();
          final rPhone = (raw['receiverContactPhone'] ?? raw['consignee']?['phone'] ?? '').toString();
          final goods = (raw['goods'] as List?) ?? [];
          int arts = 0;
          for (final g in goods) {
            arts += int.tryParse(((g as Map)['articleCount'] ?? g['articles'] ?? '0').toString()) ?? 0;
          }
          final freight = (double.tryParse((raw['freightTotal'] ?? '0').toString()) ?? 0).toStringAsFixed(0);
          final fType = (raw['freightType'] ?? 'To Pay').toString();
          _shareWhatsAppFor(
            gcNumber: gcNo,
            senderName: sName,
            receiverName: rName,
            destCity: city,
            articles: '${arts > 0 ? arts : 1}',
            freight: freight,
            freightType: fType,
            targetPhone: rPhone,
          );
        },
      ),
    );
  }

  void _openCustomerSearchDialog({required bool isSender}) {
    FocusScope.of(context).unfocus();
    showDialog(
      context: context,
      builder: (ctx) => _QuickCustomerPickerDialog(
        isSender: isSender,
        onSelected: (name, phone, city, gstin, party) {
          setState(() {
            if (isSender) {
              _matchedSender = party as Consignor?;
              _senderNameController.text = name;
              if (phone.isNotEmpty) _senderPhoneController.text = phone;
              if (city.isNotEmpty) _senderCityController.text = city.toUpperCase();
              _senderGstinController.text = gstin.toUpperCase() == 'URP' ? '' : gstin.toUpperCase();
            } else {
              _matchedReceiver = party as Consignee?;
              _receiverNameController.text = name;
              if (phone.isNotEmpty) _receiverPhoneController.text = phone;
              if (city.isNotEmpty) _destinationCityController.text = city.toUpperCase();
              _receiverGstin = gstin;
            }
          });
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isNarrow = MediaQuery.of(context).size.width < 700;
    final hasSavedBill = _createdGc != null;

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.translucent,
        child: SingleChildScrollView(
          controller: _scrollController,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(
            isNarrow ? 12 : 24,
            12,
            isNarrow ? 12 : 24,
            40,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. BELL Retail Banner + Recent Bills Button
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF1E1B4B), Color(0xFF312E81)],
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(
                            color: Colors.amber.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.flash_on_rounded, color: Color(0xFFFBBF24), size: 20),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'THE BELL LORRY AGENCIES',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13.5,
                                  letterSpacing: 0.2,
                                ),
                              ),
                              Text(
                                'Retail Quick Bill • Snap Photo to Auto-Fill',
                                style: TextStyle(color: Color(0xFFC7D2FE), fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        InkWell(
                          onTap: _openRecentRetailBillsSheet,
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.history_rounded, color: Color(0xFFFDE68A), size: 14),
                                SizedBox(width: 4),
                                Text(
                                  'Recent',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  // 2. Success Card (auto-scrolled to top after saving)
                  if (hasSavedBill) ...[
                    _buildSuccessCard(),
                    const SizedBox(height: 12),
                  ],

                  // 3. Error Banner
                  if (_errorMessage != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFFECACA)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline_rounded, color: Color(0xFFDC2626), size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: const TextStyle(
                                color: Color(0xFF991B1B),
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // 4. AI Photo Scanner Card
                  _buildPhotoScannerCard(),
                  const SizedBox(height: 12),

                  // 5. Sender Card
                  _buildSectionCard(
                    title: 'SENDER (CONSIGNOR)',
                    icon: Icons.outbox_rounded,
                    accent: const Color(0xFF2563EB),
                    trailing: TextButton.icon(
                      onPressed: () => _openCustomerSearchDialog(isSender: true),
                      icon: const Icon(Icons.search_rounded, size: 16),
                      label: const Text('Existing', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Sender GSTIN (optional — auto-matches B2B Consignor Master or saves separately under Retail)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: _buildInput(
                                controller: _senderGstinController,
                                label: 'Sender GSTIN (Optional)',
                                hint: '15-char GSTIN or leave blank',
                                icon: Icons.verified_outlined,
                                textCapitalization: TextCapitalization.characters,
                                maxLength: 15,
                                onChanged: (v) {
                                  final clean = v.trim().toUpperCase();
                                  if (_matchedSender != null &&
                                      (_matchedSender!.gstin ?? '').toUpperCase() != clean) {
                                    setState(() => _matchedSender = null);
                                  }
                                  if (clean.length == 15) {
                                    _lookupOrVerifySenderGstin(clean, fetchGovIfNotFound: false);
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              height: 46,
                              child: ElevatedButton(
                                onPressed: _isVerifyingSenderGst
                                    ? null
                                    : () {
                                        FocusScope.of(context).unfocus();
                                        _lookupOrVerifySenderGstin(
                                          _senderGstinController.text,
                                          fetchGovIfNotFound: true,
                                        );
                                      },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF2563EB),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                child: _isVerifyingSenderGst
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Text(
                                        'Verify',
                                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                                      ),
                              ),
                            ),
                          ],
                        ),
                        if (_matchedSender != null || _senderNameController.text.trim().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Builder(
                            builder: (_) {
                              final isMatched = _matchedSender != null;
                              final isB2b = isMatched &&
                                  _matchedSender!.migrationType != 'RETAIL_WITH_PHONE';
                              final bg = isB2b
                                  ? const Color(0xFFEFF6FF)
                                  : (isMatched
                                      ? const Color(0xFFF0FDFA)
                                      : const Color(0xFFFFFBEB));
                              final fg = isB2b
                                  ? const Color(0xFF1D4ED8)
                                  : (isMatched
                                      ? const Color(0xFF0F766E)
                                      : const Color(0xFFB45309));
                              final label = isB2b
                                  ? 'Matched Existing B2B Consignor'
                                  : (isMatched
                                      ? 'Matched Existing Retail Consignor'
                                      : 'New Sender — saves separately under Retail Consignors');
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: bg,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      isMatched ? Icons.check_circle_rounded : Icons.fiber_new_rounded,
                                      size: 14,
                                      color: fg,
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        label,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: fg,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                        const SizedBox(height: 10),
                        // Full-width Sender Name so long shop names stay fully visible on mobile
                        _buildInput(
                          controller: _senderNameController,
                          label: 'Sender Name *',
                          hint: 'Shop or Person Name',
                          icon: Icons.person_outline_rounded,
                          textCapitalization: TextCapitalization.characters,
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: _buildInput(
                                controller: _senderPhoneController,
                                label: 'Sender Mobile',
                                hint: '10-digit mobile',
                                icon: Icons.phone_android_rounded,
                                keyboardType: TextInputType.phone,
                                digitsOnly: true,
                                maxLength: 10,
                                suffix: _isLookingUpSenderPhone
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : null,
                                onChanged: (v) {
                                  if (v.length == 10) {
                                    _lookupPartyByPhone(v, isSender: true);
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: CityAutocompleteField(
                                controller: _senderCityController,
                                decoration: const InputDecoration(
                                  labelText: 'From City',
                                  hintText: 'SIVAKASI',
                                  prefixIcon: Icon(Icons.location_city_rounded, size: 18),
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
                  const SizedBox(height: 12),

                  // 6. Receiver Card
                  _buildSectionCard(
                    title: 'RECEIVER (CONSIGNEE)',
                    icon: Icons.move_to_inbox_rounded,
                    accent: const Color(0xFF059669),
                    trailing: TextButton.icon(
                      onPressed: () => _openCustomerSearchDialog(isSender: false),
                      icon: const Icon(Icons.search_rounded, size: 16),
                      label: const Text('Existing', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildInput(
                          controller: _receiverPhoneController,
                          label: 'Receiver Mobile *',
                          hint: '10-digit mobile number',
                          icon: Icons.phone_rounded,
                          keyboardType: TextInputType.phone,
                          digitsOnly: true,
                          maxLength: 10,
                          suffix: _isLookingUpReceiverPhone
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : null,
                          onChanged: (v) {
                            if (v.length == 10) {
                              _lookupPartyByPhone(v, isSender: false);
                            }
                          },
                        ),
                        const SizedBox(height: 10),
                        _buildInput(
                          controller: _receiverNameController,
                          label: 'Receiver Name *',
                          hint: 'Buyer / Receiver Name',
                          icon: Icons.badge_outlined,
                          textCapitalization: TextCapitalization.characters,
                        ),
                        const SizedBox(height: 10),
                        CityAutocompleteField(
                          controller: _destinationCityController,
                          onSelected: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Destination City *',
                            hintText: 'e.g. CHENNAI, BENGALURU, HUBBALLI',
                            prefixIcon: Icon(Icons.place_rounded, size: 18),
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: _quickCities.map((city) {
                            final active = _destinationCityController.text.trim().toUpperCase() == city;
                            return InkWell(
                              onTap: () {
                                FocusScope.of(context).unfocus();
                                setState(() => _destinationCityController.text = city);
                              },
                              borderRadius: BorderRadius.circular(16),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: active ? const Color(0xFF059669) : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: active ? const Color(0xFF059669) : const Color(0xFFCBD5E1),
                                  ),
                                ),
                                child: Text(
                                  city,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: active ? Colors.white : const Color(0xFF334155),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 7. Parcel & Freight Card
                  _buildSectionCard(
                    title: 'PARCEL & FREIGHT',
                    icon: Icons.inventory_2_rounded,
                    accent: const Color(0xFFD97706),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Spacious Articles Stepper (fits 2-3 digits cleanly on 360px phones)
                            Expanded(
                              flex: 5,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Boxes / Articles *',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Container(
                                    height: 46,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: const Color(0xFFCBD5E1)),
                                    ),
                                    child: Row(
                                      children: [
                                        IconButton(
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints.tightFor(width: 34, height: 44),
                                          icon: const Icon(Icons.remove_rounded, size: 18),
                                          onPressed: () {
                                            FocusScope.of(context).unfocus();
                                            final v = int.tryParse(_articlesController.text) ?? 1;
                                            if (v > 1) {
                                              setState(() => _articlesController.text = '${v - 1}');
                                            }
                                          },
                                        ),
                                        Expanded(
                                          child: TextField(
                                            controller: _articlesController,
                                            textAlign: TextAlign.center,
                                            keyboardType: TextInputType.number,
                                            textInputAction: TextInputAction.next,
                                            inputFormatters: [
                                              FilteringTextInputFormatter.digitsOnly,
                                              LengthLimitingTextInputFormatter(4),
                                            ],
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w900,
                                              fontSize: 16,
                                            ),
                                            decoration: const InputDecoration(
                                              border: InputBorder.none,
                                              isDense: true,
                                              contentPadding: EdgeInsets.zero,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints.tightFor(width: 34, height: 44),
                                          icon: const Icon(Icons.add_rounded, size: 18),
                                          onPressed: () {
                                            FocusScope.of(context).unfocus();
                                            final v = int.tryParse(_articlesController.text) ?? 1;
                                            setState(() => _articlesController.text = '${v + 1}');
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            // Freight Amount (always required)
                            Expanded(
                              flex: 6,
                              child: _buildInput(
                                controller: _freightTotalController,
                                label: 'Freight Amount (₹) *',
                                hint: 'e.g. 250',
                                icon: Icons.currency_rupee_rounded,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                textInputAction: TextInputAction.done,
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        // Quick Freight Chips for 1-tap mobile speed
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: _quickFreights.map((amt) {
                            final active = _freightTotalController.text.trim() == '$amt';
                            return InkWell(
                              onTap: () {
                                FocusScope.of(context).unfocus();
                                setState(() => _freightTotalController.text = '$amt');
                              },
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: active ? const Color(0xFFD97706) : const Color(0xFFFFFBEB),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: active ? const Color(0xFFD97706) : const Color(0xFFFDE68A),
                                  ),
                                ),
                                child: Text(
                                  '₹$amt',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: active ? Colors.white : const Color(0xFFB45309),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 12),

                        // Payment Mode Pills
                        const Text(
                          'Freight Mode',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: ['To Pay', 'Paid', 'Billed'].map((mode) {
                            final selected = _freightType == mode;
                            final color = mode == 'Paid'
                                ? const Color(0xFF059669)
                                : (mode == 'To Pay'
                                    ? const Color(0xFFDC2626)
                                    : const Color(0xFF4F46E5));
                            return Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(right: mode == 'Billed' ? 0 : 8),
                                child: InkWell(
                                  onTap: () {
                                    FocusScope.of(context).unfocus();
                                    setState(() => _freightType = mode);
                                  },
                                  borderRadius: BorderRadius.circular(10),
                                  child: Container(
                                    height: 40,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: selected ? color : const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: selected ? color : const Color(0xFFCBD5E1),
                                      ),
                                    ),
                                    child: Text(
                                      mode,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13,
                                        color: selected ? Colors.white : const Color(0xFF334155),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 12),

                        // Goods & Optional Bill Details
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: _buildInput(
                                controller: _goodsDescController,
                                label: 'Goods Description',
                                hint: 'Retail Goods / Crackers',
                                icon: Icons.category_outlined,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: _buildInput(
                                controller: _invoiceNoController,
                                label: 'Bill No',
                                hint: 'Optional',
                                icon: Icons.receipt_long_outlined,
                                textInputAction: TextInputAction.done,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Target Godown Chips
                        const Text(
                          'Target Godown *',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(height: 6),
                        if (_isLoadingGodowns)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 6),
                            child: LinearProgressIndicator(minHeight: 2),
                          )
                        else
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: _godowns.map((g) {
                              final name = (g['name'] ?? '').toString().trim();
                              final active = _selectedGodown == name;
                              return InkWell(
                                onTap: () {
                                  FocusScope.of(context).unfocus();
                                  setState(() => _selectedGodown = name);
                                },
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: active ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: active ? const Color(0xFF1E293B) : const Color(0xFFCBD5E1),
                                    ),
                                  ),
                                  child: Text(
                                    name,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: active ? Colors.white : const Color(0xFF334155),
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // 8. Primary Action Buttons (prevents accidental double-booking after save)
                  if (hasSavedBill)
                    ElevatedButton.icon(
                      onPressed: _resetForm,
                      icon: const Icon(Icons.add_circle_outline_rounded, size: 22),
                      label: const Text(
                        'Start Next Retail Bill',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF059669),
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(52),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        elevation: 2,
                      ),
                    )
                  else
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: _isSaving ? null : _resetForm,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text('Clear', style: TextStyle(fontWeight: FontWeight.w700)),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(92, 52),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _isSaving ? null : _handleSave,
                            icon: _isSaving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                                  )
                                : const Icon(Icons.bolt_rounded, size: 22),
                            label: Text(
                              _isSaving ? 'Generating Bill...' : 'Generate Bell Quick Bill',
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF4F46E5),
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(52),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              elevation: 2,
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
      ),
    );
  }

  Widget _buildPhotoScannerCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _wasAiFilled ? const Color(0xFF10B981) : const Color(0xFFC7D2FE),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF4F46E5).withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: ElevatedButton.icon(
                  onPressed: _isScanningPhoto ? null : () => _scanBillPhoto(ImageSource.camera),
                  icon: _isScanningPhoto
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                        )
                      : const Icon(Icons.camera_alt_rounded, size: 20),
                  label: Text(
                    _isScanningPhoto ? 'Reading Photo...' : 'Take Bill Photo',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  onPressed: _isScanningPhoto ? null : () => _scanBillPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_rounded, size: 18),
                  label: const Text('Gallery', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF0F172A),
                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                  ),
                ),
              ),
            ],
          ),
          if (_wasAiFilled || _scannedImageBytes != null) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: _scannedImageBytes != null ? _openZoomedPhoto : null,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: _wasAiFilled ? const Color(0xFFECFDF5) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    if (_scannedImageBytes != null)
                      Stack(
                        alignment: Alignment.bottomRight,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.memory(
                              _scannedImageBytes!,
                              width: 46,
                              height: 46,
                              fit: BoxFit.cover,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.all(2),
                            decoration: const BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.only(topLeft: Radius.circular(4)),
                            ),
                            child: const Icon(Icons.zoom_in_rounded, color: Colors.white, size: 12),
                          ),
                        ],
                      ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _isScanningPhoto
                            ? 'Extracting Sender, Receiver, Mobile & City with AI...'
                            : 'Auto-filled from photo (tap thumbnail to zoom) — verify & enter Freight ₹',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _wasAiFilled ? const Color(0xFF065F46) : const Color(0xFF475569),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSuccessCard() {
    final hasSenderPhone = _senderPhoneController.text.replaceAll(RegExp(r'\D'), '').length == 10;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF10B981), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Color(0xFF059669), size: 24),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _successMessage ?? 'Bill Generated!',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF065F46),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                onPressed: (_isPrinting || _createdGcRaw == null) ? null : () => _printGcRaw(_createdGcRaw!),
                icon: _isPrinting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.print_rounded, size: 17),
                label: const Text('Print / PDF', style: TextStyle(fontWeight: FontWeight.w800)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
              ),
              ElevatedButton.icon(
                onPressed: () => _shareWhatsAppFor(
                  gcNumber: _createdGc!.gcNumber,
                  senderName: _senderNameController.text.trim(),
                  receiverName: _receiverNameController.text.trim(),
                  destCity: _destinationCityController.text.trim(),
                  articles: _articlesController.text.trim(),
                  freight: _freightTotalController.text.trim(),
                  freightType: _freightType,
                  targetPhone: _receiverPhoneController.text.trim(),
                ),
                icon: const Icon(Icons.chat_rounded, size: 17),
                label: const Text('WA Receiver', style: TextStyle(fontWeight: FontWeight.w800)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF16A34A),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
              ),
              if (hasSenderPhone)
                OutlinedButton.icon(
                  onPressed: () => _shareWhatsAppFor(
                    gcNumber: _createdGc!.gcNumber,
                    senderName: _senderNameController.text.trim(),
                    receiverName: _receiverNameController.text.trim(),
                    destCity: _destinationCityController.text.trim(),
                    articles: _articlesController.text.trim(),
                    freight: _freightTotalController.text.trim(),
                    freightType: _freightType,
                    targetPhone: _senderPhoneController.text.trim(),
                  ),
                  icon: const Icon(Icons.chat_outlined, size: 16),
                  label: const Text('WA Sender', style: TextStyle(fontWeight: FontWeight.w800)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF15803D),
                    side: const BorderSide(color: Color(0xFF16A34A)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: _resetForm,
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Next Bill', style: TextStyle(fontWeight: FontWeight.w800)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF065F46),
                  side: const BorderSide(color: Color(0xFF10B981)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSectionCard({
    required String title,
    required IconData icon,
    required Color accent,
    required Widget child,
    Widget? trailing,
  }) {
    return Container(
      padding: const EdgeInsets.all(13),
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
              Icon(icon, size: 17, color: accent),
              const SizedBox(width: 7),
              Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.5,
                  color: accent,
                ),
              ),
              const Spacer(),
              if (trailing != null) trailing,
            ],
          ),
          const Divider(height: 14, color: Color(0xFFF1F5F9)),
          child,
        ],
      ),
    );
  }

  Widget _buildInput({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    TextInputType? keyboardType,
    TextCapitalization textCapitalization = TextCapitalization.none,
    TextInputAction textInputAction = TextInputAction.next,
    bool digitsOnly = false,
    int? maxLength,
    Widget? suffix,
    ValueChanged<String>? onChanged,
  }) {
    final List<TextInputFormatter> formatters = [
      if (digitsOnly) FilteringTextInputFormatter.digitsOnly,
      if (maxLength != null) LengthLimitingTextInputFormatter(maxLength),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFF475569),
          ),
        ),
        const SizedBox(height: 5),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          textCapitalization: textCapitalization,
          textInputAction: textInputAction,
          inputFormatters: formatters.isEmpty ? null : formatters,
          onChanged: onChanged,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w400, color: Color(0xFF94A3B8)),
            prefixIcon: Icon(icon, size: 18, color: const Color(0xFF64748B)),
            suffixIcon: suffix != null
                ? Padding(padding: const EdgeInsets.all(12), child: suffix)
                : null,
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.6),
            ),
          ),
        ),
      ],
    );
  }
}

/// Bottom sheet showing recent RET- retail bills for 1-tap Reprint / WhatsApp
class _RecentRetailBillsSheet extends StatefulWidget {
  final Future<void> Function(String gcNo) onPrint;
  final void Function(Map<String, dynamic> rawGc) onWhatsApp;

  const _RecentRetailBillsSheet({
    required this.onPrint,
    required this.onWhatsApp,
  });

  @override
  State<_RecentRetailBillsSheet> createState() => _RecentRetailBillsSheetState();
}

class _RecentRetailBillsSheetState extends State<_RecentRetailBillsSheet> {
  List<Map<String, dynamic>> _bills = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await ApiService.getGcsRaw(query: 'RET-', limit: 25);
      if (mounted) {
        setState(() {
          _bills = raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.65,
      minChildSize: 0.4,
      maxChildSize: 0.9,
      expand: false,
      builder: (_, scrollCtrl) => Column(
        children: [
          Container(
            width: 38,
            height: 4,
            margin: const EdgeInsets.only(top: 10, bottom: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFCBD5E1),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                const Icon(Icons.history_rounded, color: Color(0xFF4F46E5), size: 20),
                const SizedBox(width: 8),
                const Text(
                  'Recent Bell Retail Bills',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
                    : _bills.isEmpty
                        ? const Center(child: Text('No retail bills yet.'))
                        : ListView.separated(
                            controller: scrollCtrl,
                            padding: const EdgeInsets.all(12),
                            itemCount: _bills.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (_, i) {
                              final b = _bills[i];
                              final gcNo = (b['gcNumber'] ?? '').toString();
                              final dateStr = (b['date'] ?? '').toString().split('T').first;
                              final sName = (b['consignor']?['name'] ?? b['consignorName'] ?? '—').toString();
                              final rName = (b['consignee']?['name'] ?? b['consigneeName'] ?? '—').toString();
                              final city = (b['consignee']?['city'] ?? b['destination'] ?? '').toString();
                              final freight = (double.tryParse((b['freightTotal'] ?? '0').toString()) ?? 0).toStringAsFixed(0);
                              final fType = (b['freightType'] ?? 'To Pay').toString();
                              return Container(
                                padding: const EdgeInsets.all(11),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: const Color(0xFFE2E8F0)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(
                                          gcNo,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w900,
                                            color: Color(0xFF3730A3),
                                            fontSize: 13.5,
                                            fontFamily: 'monospace',
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(dateStr, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                                        const Spacer(),
                                        Text(
                                          '₹$freight ($fType)',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF059669),
                                            fontSize: 12.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '$sName  →  $rName${city.isNotEmpty ? ' ($city)' : ''}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                                    ),
                                    const SizedBox(height: 8),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        OutlinedButton.icon(
                                          onPressed: () => widget.onWhatsApp(b),
                                          icon: const Icon(Icons.chat_rounded, size: 15, color: Color(0xFF16A34A)),
                                          label: const Text('WhatsApp', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF15803D))),
                                          style: OutlinedButton.styleFrom(
                                            visualDensity: VisualDensity.compact,
                                            side: const BorderSide(color: Color(0xFFBBF7D0)),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        ElevatedButton.icon(
                                          onPressed: () => widget.onPrint(gcNo),
                                          icon: const Icon(Icons.print_rounded, size: 15),
                                          label: const Text('Print PDF', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                          style: ElevatedButton.styleFrom(
                                            visualDensity: VisualDensity.compact,
                                            backgroundColor: const Color(0xFF4F46E5),
                                            foregroundColor: Colors.white,
                                          ),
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
    );
  }
}

/// Optional quick picker for repeat customers (not required for walk-in new customers)
class _QuickCustomerPickerDialog extends StatefulWidget {
  final bool isSender;
  final void Function(String name, String phone, String city, String gstin, dynamic party) onSelected;

  const _QuickCustomerPickerDialog({
    required this.isSender,
    required this.onSelected,
  });

  @override
  State<_QuickCustomerPickerDialog> createState() => _QuickCustomerPickerDialogState();
}

class _QuickCustomerPickerDialogState extends State<_QuickCustomerPickerDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<dynamic> _results = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _search('');
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _search(String q) async {
    setState(() => _loading = true);
    try {
      final list = widget.isSender
          ? await ApiService.getConsignors(query: q, limit: 40)
          : await ApiService.getConsignees(query: q, limit: 40);
      if (mounted) {
        setState(() {
          _results = list;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 520),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
              child: Row(
                children: [
                  Text(
                    widget.isSender ? 'Pick Existing Sender' : 'Pick Existing Receiver',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: TextField(
                controller: _searchCtrl,
                autofocus: true,
                onChanged: _search,
                decoration: InputDecoration(
                  hintText: 'Search by name, phone, or city...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _results.isEmpty
                      ? const Center(child: Text('No matching party found.'))
                      : ListView.separated(
                          itemCount: _results.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final item = _results[i];
                            final name = widget.isSender
                                ? (item as Consignor).name
                                : (item as Consignee).name;
                            final phone = widget.isSender
                                ? ((item as Consignor).phone ?? '')
                                : ((item as Consignee).phone ?? '');
                            final city = widget.isSender
                                ? ((item as Consignor).city ?? '')
                                : ((item as Consignee).city ?? '');
                            final gstin = widget.isSender
                                ? ((item as Consignor).gstin ?? '')
                                : ((item as Consignee).gstin ?? '');
                            return ListTile(
                              dense: true,
                              title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                              subtitle: Text(
                                [if (phone.isNotEmpty) phone, if (city.isNotEmpty) city].join(' • '),
                                style: const TextStyle(fontSize: 12),
                              ),
                              onTap: () {
                                widget.onSelected(name, phone, city, gstin, item);
                                Navigator.pop(context);
                              },
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
