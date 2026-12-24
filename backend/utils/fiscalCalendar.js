/**
 * Indian Financial Year (01 Apr -> 31 Mar) and Fireworks Diwali-to-Diwali Season Calendar.
 */

const DIWALI_DATES = {
  2024: '2024-11-01',
  2025: '2025-10-20',
  2026: '2026-11-08',
  2027: '2027-10-29',
  2028: '2028-10-17',
  2029: '2029-11-05',
  2030: '2030-10-26',
};

function getFinancialYear(inputDate) {
  const d = inputDate ? new Date(inputDate) : new Date();
  const valid = Number.isNaN(d.getTime()) ? new Date() : d;
  // Use IST (+05:30) calendar month/year so midnight rollovers align with India time
  const ist = new Date(valid.getTime() + 5.5 * 60 * 60 * 1000);
  const year = ist.getUTCFullYear();
  const month = ist.getUTCMonth() + 1; // 1..12
  return month >= 4 ? `${year}-${year + 1}` : `${year - 1}-${year}`;
}

function getFinancialYearRange(fyStr) {
  const match = String(fyStr || '').match(/^(\d{4})-(\d{4})$/);
  if (!match) return null;
  const startYear = parseInt(match[1], 10);
  const endYear = parseInt(match[2], 10);
  return {
    startDate: `${startYear}-04-01`,
    endDate: `${endYear}-03-31`,
  };
}

function addDaysIso(isoDate, days) {
  const d = new Date(`${isoDate}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

function getDiwaliSeasons() {
  const years = Object.keys(DIWALI_DATES).map(Number).sort((a, b) => a - b);
  const seasons = [];
  for (let i = 1; i < years.length; i++) {
    const prevYear = years[i - 1];
    const currYear = years[i];
    const startDate = addDaysIso(DIWALI_DATES[prevYear], 1);
    const endDate = DIWALI_DATES[currYear];
    seasons.push({
      key: `DIWALI_${prevYear}_${currYear}`,
      label: `Diwali ${prevYear}–${String(currYear).slice(-2)}`,
      startDate,
      endDate,
      diwaliDate: endDate,
    });
  }
  return seasons;
}

module.exports = {
  DIWALI_DATES,
  getFinancialYear,
  getFinancialYearRange,
  getDiwaliSeasons,
};
