class DiwaliSeason {
  final String key;
  final String label;
  final DateTime startDate;
  final DateTime endDate;

  const DiwaliSeason({
    required this.key,
    required this.label,
    required this.startDate,
    required this.endDate,
  });
}

class FiscalCalendar {
  static const Map<int, String> diwaliDates = {
    2024: '2024-11-01',
    2025: '2025-10-20',
    2026: '2026-11-08',
    2027: '2027-10-29',
    2028: '2028-10-17',
    2029: '2029-11-05',
    2030: '2030-10-26',
  };

  /// Returns Indian Financial Year string (01 Apr -> 31 Mar), e.g. '2026-2027'.
  static String financialYearForDate(DateTime date) {
    final startYear = date.month >= 4 ? date.year : date.year - 1;
    return '$startYear-${startYear + 1}';
  }

  static String currentFinancialYear() => financialYearForDate(DateTime.now());

  static List<String> recentFinancialYears({int count = 4}) {
    final currStart = DateTime.now().month >= 4 ? DateTime.now().year : DateTime.now().year - 1;
    return List.generate(count, (i) {
      final y = currStart - i;
      return '$y-${y + 1}';
    });
  }

  static ({DateTime start, DateTime end})? dateRangeForFinancialYear(String fy) {
    final parts = fy.split('-');
    if (parts.length != 2) return null;
    final startYear = int.tryParse(parts[0]);
    final endYear = int.tryParse(parts[1]);
    if (startYear == null || endYear == null) return null;
    return (
      start: DateTime(startYear, 4, 1),
      end: DateTime(endYear, 3, 31, 23, 59, 59),
    );
  }

  static List<DiwaliSeason> diwaliSeasons() {
    final years = diwaliDates.keys.toList()..sort();
    final list = <DiwaliSeason>[];
    for (int i = 1; i < years.length; i++) {
      final prevY = years[i - 1];
      final currY = years[i];
      final prevD = DateTime.parse(diwaliDates[prevY]!);
      final currD = DateTime.parse(diwaliDates[currY]!);
      list.add(DiwaliSeason(
        key: 'DIWALI_${prevY}_$currY',
        label: 'Diwali $prevY–${currY.toString().substring(2)}',
        startDate: prevD.add(const Duration(days: 1)),
        endDate: DateTime(currD.year, currD.month, currD.day, 23, 59, 59),
      ));
    }
    return list;
  }
}
