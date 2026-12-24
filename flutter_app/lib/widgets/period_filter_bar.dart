import 'package:flutter/material.dart';
import '../utils/fiscal_calendar.dart';

enum PeriodFilterMode { allTime, financialYear, diwaliSeason, custom }

class PeriodFilterSelection {
  final PeriodFilterMode mode;
  final DateTime? fromDate;
  final DateTime? toDate;
  final String label;

  const PeriodFilterSelection({
    required this.mode,
    this.fromDate,
    this.toDate,
    required this.label,
  });

  static const PeriodFilterSelection allTime = PeriodFilterSelection(
    mode: PeriodFilterMode.allTime,
    label: 'All Time',
  );
}

class PeriodFilterBar extends StatefulWidget {
  final PeriodFilterSelection selection;
  final ValueChanged<PeriodFilterSelection> onChanged;
  final Color accentColor;

  const PeriodFilterBar({
    super.key,
    required this.selection,
    required this.onChanged,
    this.accentColor = const Color(0xFF4F46E5),
  });

  @override
  State<PeriodFilterBar> createState() => _PeriodFilterBarState();
}

class _PeriodFilterBarState extends State<PeriodFilterBar> {
  String _selectedFy = FiscalCalendar.currentFinancialYear();
  late String _selectedDiwaliKey;

  @override
  void initState() {
    super.initState();
    final seasons = FiscalCalendar.diwaliSeasons();
    final now = DateTime.now();
    final active = seasons.cast<DiwaliSeason?>().firstWhere(
          (s) => s != null && !now.isBefore(s.startDate) && !now.isAfter(s.endDate),
          orElse: () => seasons.isNotEmpty ? seasons.last : null,
        );
    _selectedDiwaliKey = active?.key ?? '';
  }

  String _fmt(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  Widget _modeBtn(String label, PeriodFilterMode mode) {
    final active = widget.selection.mode == mode;
    return InkWell(
      onTap: () async {
        if (mode == PeriodFilterMode.allTime) {
          widget.onChanged(PeriodFilterSelection.allTime);
        } else if (mode == PeriodFilterMode.financialYear) {
          final r = FiscalCalendar.dateRangeForFinancialYear(_selectedFy);
          if (r != null) {
            widget.onChanged(PeriodFilterSelection(
              mode: PeriodFilterMode.financialYear,
              fromDate: r.start,
              toDate: r.end,
              label: 'FY $_selectedFy',
            ));
          }
        } else if (mode == PeriodFilterMode.diwaliSeason) {
          final seasons = FiscalCalendar.diwaliSeasons();
          final s = seasons.firstWhere(
            (x) => x.key == _selectedDiwaliKey,
            orElse: () => seasons.last,
          );
          widget.onChanged(PeriodFilterSelection(
            mode: PeriodFilterMode.diwaliSeason,
            fromDate: s.startDate,
            toDate: s.endDate,
            label: s.label,
          ));
        } else if (mode == PeriodFilterMode.custom) {
          final picked = await showDateRangePicker(
            context: context,
            firstDate: DateTime(2020),
            lastDate: DateTime(2032),
            initialDateRange: (widget.selection.fromDate != null && widget.selection.toDate != null)
                ? DateTimeRange(start: widget.selection.fromDate!, end: widget.selection.toDate!)
                : DateTimeRange(
                    start: DateTime.now().subtract(const Duration(days: 30)),
                    end: DateTime.now(),
                  ),
          );
          if (picked != null) {
            widget.onChanged(PeriodFilterSelection(
              mode: PeriodFilterMode.custom,
              fromDate: picked.start,
              toDate: picked.end,
              label: '${_fmt(picked.start)} – ${_fmt(picked.end)}',
            ));
          }
        }
      },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? widget.accentColor : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: active ? widget.accentColor : const Color(0xFFCBD5E1)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: active ? Colors.white : const Color(0xFF334155),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fys = FiscalCalendar.recentFinancialYears(count: 4);
    final seasons = FiscalCalendar.diwaliSeasons().reversed.toList();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Icon(Icons.date_range_rounded, size: 16, color: Color(0xFF64748B)),
          _modeBtn('All Time', PeriodFilterMode.allTime),
          _modeBtn('Financial Year', PeriodFilterMode.financialYear),
          _modeBtn('Diwali Season', PeriodFilterMode.diwaliSeason),
          _modeBtn('Custom', PeriodFilterMode.custom),
          if (widget.selection.mode == PeriodFilterMode.financialYear)
            DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: fys.contains(_selectedFy) ? _selectedFy : fys.first,
                isDense: true,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                items: fys.map((fy) => DropdownMenuItem(value: fy, child: Text('FY $fy'))).toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _selectedFy = v);
                  final r = FiscalCalendar.dateRangeForFinancialYear(v);
                  if (r != null) {
                    widget.onChanged(PeriodFilterSelection(
                      mode: PeriodFilterMode.financialYear,
                      fromDate: r.start,
                      toDate: r.end,
                      label: 'FY $v',
                    ));
                  }
                },
              ),
            ),
          if (widget.selection.mode == PeriodFilterMode.diwaliSeason)
            DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: seasons.any((s) => s.key == _selectedDiwaliKey) ? _selectedDiwaliKey : seasons.first.key,
                isDense: true,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF92400E)),
                items: seasons.map((s) => DropdownMenuItem(value: s.key, child: Text(s.label))).toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _selectedDiwaliKey = v);
                  final s = seasons.firstWhere((x) => x.key == v);
                  widget.onChanged(PeriodFilterSelection(
                    mode: PeriodFilterMode.diwaliSeason,
                    fromDate: s.startDate,
                    toDate: s.endDate,
                    label: s.label,
                  ));
                },
              ),
            ),
          if (widget.selection.mode != PeriodFilterMode.allTime &&
              widget.selection.fromDate != null &&
              widget.selection.toDate != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF2FF),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '${_fmt(widget.selection.fromDate!)} → ${_fmt(widget.selection.toDate!)}',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF4338CA)),
              ),
            ),
        ],
      ),
    );
  }
}
