// Canonical Official City / Station Master & Auto-Normalizer
// Standardizes city names across Consignors, Consignees, GCs, GDMs, E-Way Bills & GSTIN lookups.

const DEFAULT_CITIES = [
  // Karnataka (Official Names + Traditional Aliases)
  { name: 'HUBBALLI', state: 'Karnataka', aliases: 'HUBLI, HBL, HUBBALI, HUBALI', isHub: true },
  { name: 'BENGALURU', state: 'Karnataka', aliases: 'BANGALORE, BLR, BNG, BANGALURU, BENGALORE', isHub: true },
  { name: 'MANGALURU', state: 'Karnataka', aliases: 'MANGALORE, MGLR, MANGLORE', isHub: true },
  { name: 'BELAGAVI', state: 'Karnataka', aliases: 'BELGAUM, BELGAVI, BELGAUN, BGM', isHub: true },
  { name: 'SHIVAMOGGA', state: 'Karnataka', aliases: 'SHIMOGA, SHIVAMOGA', isHub: true },
  { name: 'MYSURU', state: 'Karnataka', aliases: 'MYSORE, MYS', isHub: true },
  { name: 'VIJAYAPURA', state: 'Karnataka', aliases: 'BIJAPUR, VIJAYAPUR, BJP', isHub: false },
  { name: 'BALLARI', state: 'Karnataka', aliases: 'BELLARY, BALARI', isHub: false },
  { name: 'KALABURAGI', state: 'Karnataka', aliases: 'GULBARGA, GULBURGA', isHub: false },
  { name: 'TUMAKURU', state: 'Karnataka', aliases: 'TUMKUR, TUMAKUR', isHub: false },
  { name: 'HOSAPETE', state: 'Karnataka', aliases: 'HOSPET, HOSPETE', isHub: false },
  { name: 'DAVANAGERE', state: 'Karnataka', aliases: 'DAVANGERE, DVG', isHub: true },
  { name: 'BAGALKOTE', state: 'Karnataka', aliases: 'BAGALKOT', isHub: false },
  { name: 'CHIKKAMAGALURU', state: 'Karnataka', aliases: 'CHIKMAGALUR, CHIKKAMAGALUR', isHub: false },
  { name: 'CHIKKABALLAPURA', state: 'Karnataka', aliases: 'CHIKBALLAPUR, CHIKKABALLAPUR', isHub: false },
  { name: 'UDUPI', state: 'Karnataka', aliases: 'UDAPI', isHub: true },
  { name: 'MANIPAL', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'KUNDAPURA', state: 'Karnataka', aliases: 'KUNDAPUR, COONDAPUR', isHub: false },
  { name: 'KARKALA', state: 'Karnataka', aliases: 'KARKAL', isHub: false },
  { name: 'PUTTUR', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'DHARWAD', state: 'Karnataka', aliases: 'DHARWAR', isHub: true },
  { name: 'GADAG', state: 'Karnataka', aliases: 'GADAG BETAGERI, GADAG-BETAGERI', isHub: false },
  { name: 'HAVERI', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'RANEBENNUR', state: 'Karnataka', aliases: 'RANIBENNUR', isHub: false },
  { name: 'CHITRADURGA', state: 'Karnataka', aliases: 'CHITRADURG', isHub: false },
  { name: 'HARIHAR', state: 'Karnataka', aliases: 'HARIHARA', isHub: false },
  { name: 'RAICHUR', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'GANGAVATHI', state: 'Karnataka', aliases: 'GANGAVATI', isHub: false },
  { name: 'KOPPAL', state: 'Karnataka', aliases: 'KOPPALA', isHub: false },
  { name: 'BIDAR', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'YADGIR', state: 'Karnataka', aliases: 'YADGIRI', isHub: false },
  { name: 'GOKAK', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'NIPPANI', state: 'Karnataka', aliases: 'NIPANI', isHub: false },
  { name: 'ATHANI', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'ILKAL', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'JAMKHANDI', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'MUDHOL', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'NAVALGUND', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'SIRSI', state: 'Karnataka', aliases: 'SIRISI', isHub: false },
  { name: 'KARWAR', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'ANKOLA', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'KUMTA', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'HONNAVAR', state: 'Karnataka', aliases: 'HONAVAR', isHub: false },
  { name: 'BHATKAL', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'SAGAR', state: 'Karnataka', aliases: 'SAGARA', isHub: false },
  { name: 'BHADRAVATHI', state: 'Karnataka', aliases: 'BHADRAVATI', isHub: false },
  { name: 'TARIKERE', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'HASSAN', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'MADIKERI', state: 'Karnataka', aliases: 'MERCARA, COORG', isHub: false },
  { name: 'MANDYA', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'KOLAR', state: 'Karnataka', aliases: '', isHub: false },

  // Tamil Nadu
  { name: 'SIVAKASI', state: 'Tamil Nadu', aliases: 'SVKS', isHub: true },
  { name: 'CHENNAI', state: 'Tamil Nadu', aliases: 'MADRAS, MAA', isHub: true },
  { name: 'MADURAI', state: 'Tamil Nadu', aliases: 'MDU, MADURA', isHub: true },
  { name: 'COIMBATORE', state: 'Tamil Nadu', aliases: 'CBE, KOVAI', isHub: true },
  { name: 'TIRUCHIRAPPALLI', state: 'Tamil Nadu', aliases: 'TRICHY, TIRUCHY', isHub: false },
  { name: 'SALEM', state: 'Tamil Nadu', aliases: '', isHub: true },
  { name: 'HOSUR', state: 'Tamil Nadu', aliases: '', isHub: false },
  { name: 'TIRUNELVELI', state: 'Tamil Nadu', aliases: 'NELLAI', isHub: false },
  { name: 'THOOTHUKUDI', state: 'Tamil Nadu', aliases: 'TUTICORIN', isHub: false },
  { name: 'VIRUDHUNAGAR', state: 'Tamil Nadu', aliases: 'VNR', isHub: false },
  { name: 'SATTUR', state: 'Tamil Nadu', aliases: '', isHub: false },
  { name: 'KOVILPATTI', state: 'Tamil Nadu', aliases: '', isHub: false },
  { name: 'ERODE', state: 'Tamil Nadu', aliases: '', isHub: false },
  { name: 'TIRUPPUR', state: 'Tamil Nadu', aliases: 'TIRUPUR', isHub: false },
  { name: 'VELLORE', state: 'Tamil Nadu', aliases: '', isHub: false },
  { name: 'PUDUCHERRY', state: 'Puducherry', aliases: 'PONDICHERRY, PONDY', isHub: false },

  // Goa
  { name: 'GOA', state: 'Goa', aliases: '', isHub: true },
  { name: 'PANAJI', state: 'Goa', aliases: 'PANJIM', isHub: true },
  { name: 'MARGAO', state: 'Goa', aliases: 'MADGAON', isHub: false },
  { name: 'MAPUSA', state: 'Goa', aliases: '', isHub: false },
  { name: 'PONDA', state: 'Goa', aliases: '', isHub: false },
  { name: 'VASCO', state: 'Goa', aliases: 'VASCO DA GAMA', isHub: false },

  // Maharashtra
  { name: 'PUNE', state: 'Maharashtra', aliases: 'POONA', isHub: true },
  { name: 'MUMBAI', state: 'Maharashtra', aliases: 'BOMBAY', isHub: true },
  { name: 'KOLHAPUR', state: 'Maharashtra', aliases: 'KOLAPUR', isHub: true },
  { name: 'SANGLI', state: 'Maharashtra', aliases: 'SANGALI', isHub: true },
  { name: 'MIRAJ', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'SATARA', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'SOLAPUR', state: 'Maharashtra', aliases: 'SHOLAPUR', isHub: true },
  { name: 'ICHALKARANJI', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'KARAD', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'NASHIK', state: 'Maharashtra', aliases: 'NASIK', isHub: false },
  { name: 'NAGPUR', state: 'Maharashtra', aliases: '', isHub: false },

  // Kerala & AP/Telangana
  { name: 'KOCHI', state: 'Kerala', aliases: 'COCHIN, ERNAKULAM', isHub: true },
  { name: 'THIRUVANANTHAPURAM', state: 'Kerala', aliases: 'TRIVANDRUM', isHub: false },
  { name: 'KOZHIKODE', state: 'Kerala', aliases: 'CALICUT', isHub: false },
  { name: 'HYDERABAD', state: 'Telangana', aliases: 'HYD, SECUNDERABAD', isHub: true },
  { name: 'VIJAYAWADA', state: 'Andhra Pradesh', aliases: 'BZA', isHub: true },
  { name: 'VISAKHAPATNAM', state: 'Andhra Pradesh', aliases: 'VIZAG', isHub: false },
];

// In-memory alias lookup: UPPER_ALIAS -> CANONICAL_NAME
const _aliasMap = new Map();

function _registerCityInMap(name, aliasesStr) {
  const canon = String(name || '').trim().toUpperCase();
  if (!canon) return;
  _aliasMap.set(canon, canon);
  if (aliasesStr) {
    for (const part of String(aliasesStr).split(',')) {
      const a = part.trim().toUpperCase();
      if (a) _aliasMap.set(a, canon);
    }
  }
}

for (const c of DEFAULT_CITIES) {
  _registerCityInMap(c.name, c.aliases);
}

/**
 * Cleans and normalizes any raw city string synchronously:
 * - Trims whitespace
 * - Strips state tags like "(KAR)", "(KA)", "(TN)", "(MH)", "(GOA)"
 * - Strips embedded 6-digit pincodes like "-591302" or " 591302"
 * - Strips trailing punctuation (dots, commas, dashes)
 * - Uppercases and maps known aliases (e.g. "Hubli." -> "HUBBALLI", "Bangalore" -> "BENGALURU")
 */
function normalizeCitySync(raw) {
  if (raw === null || raw === undefined) return '';
  let s = String(raw).trim();
  if (!s) return '';

  // Remove parenthesized state codes e.g. "HUBLI.(KAR)." -> "HUBLI"
  s = s.replace(/[\.\s,-]*\(\s*(KAR|KA|KARNATAKA|TN|MH|GOA|AP|TS|KL)\s*\)[\.\s,-]*/gi, ' ');
  // Remove embedded 6-digit pincodes e.g. "BELGAUM-591302" -> "BELGAUM"
  s = s.replace(/[\s,-]*\b\d{6}\b[\s,-]*/g, ' ');
  // Collapse whitespace and strip leading/trailing punctuation
  s = s.replace(/\s+/g, ' ').replace(/^[\s.,\-/]+|[\s.,\-/]+$/g, '').trim();
  if (!s) return '';

  const upper = s.toUpperCase();
  if (_aliasMap.has(upper)) {
    return _aliasMap.get(upper);
  }
  return upper;
}

const KEEP_UPPER_ADDRESS_TOKENS = new Set([
  'NH', 'SH', 'MIDC', 'GIDC', 'SIDCO', 'SIPCOT', 'KIADB', 'SEZ', 'GST',
  'PIN', 'II', 'III', 'IV', 'TN', 'KA', 'MH', 'AP', 'TS', 'KL', 'GOA',
  'HUF', 'LLP', 'PO', 'HO', 'BO',
]);

const LOWER_JOINERS = new Set(['of', 'and', 'in', 'at', 'by', 'to', 'for', 'with', 'on', 'the']);

/**
 * Approach A: Standardizes Party Names to clean ALL CAPS.
 */
function normalizePartyName(raw) {
  if (raw === null || raw === undefined) return '';
  return String(raw).trim().replace(/\s+/g, ' ').toUpperCase();
}

/**
 * Approach A: Standardizes Indian addresses to crisp Title Case while
 * preserving industrial/highway/state acronyms (NH, MIDC, KIADB, TN, KA).
 */
function normalizeAddressTitle(raw) {
  if (raw === null || raw === undefined) return '';
  const s = String(raw).trim().replace(/\s+/g, ' ');
  if (!s) return '';
  return s
    .split(' ')
    .map((word, idx) =>
      word
        .split('-')
        .map((dashPart) =>
          dashPart
            .split('/')
            .map((part) => {
              const letters = part.replace(/[^A-Za-z]/g, '').toUpperCase();
              if (!letters) return part;
              if (KEEP_UPPER_ADDRESS_TOKENS.has(letters)) return part.toUpperCase();
              if (idx > 0 && LOWER_JOINERS.has(part.toLowerCase())) return part.toLowerCase();
              const lower = part.toLowerCase();
              return lower.replace(/[a-z]/, (ch) => ch.toUpperCase());
            })
            .join('/')
        )
        .join('-')
    )
    .join(' ');
}

async function refreshCityCache(prisma) {
  try {
    const rows = await prisma.city.findMany({ where: { isActive: true } });
    for (const r of rows) {
      _registerCityInMap(r.name, r.aliases);
    }
  } catch (_) {
    // Table may not exist yet during first startup
  }
}

async function seedDefaultCities(prisma) {
  // Ensure table exists safely (even before prisma db push)
  try {
    await prisma.$executeRawUnsafe(`
      CREATE TABLE IF NOT EXISTS "City" (
        "id" SERIAL PRIMARY KEY,
        "name" TEXT NOT NULL UNIQUE,
        "state" TEXT,
        "aliases" TEXT,
        "isHub" BOOLEAN NOT NULL DEFAULT false,
        "isActive" BOOLEAN NOT NULL DEFAULT true,
        "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
    `);
  } catch (_) {}

  for (const c of DEFAULT_CITIES) {
    try {
      await prisma.city.upsert({
        where: { name: c.name },
        update: {},
        create: {
          name: c.name,
          state: c.state,
          aliases: c.aliases || null,
          isHub: Boolean(c.isHub),
          isActive: true,
        },
      });
    } catch (_) {}
  }
  await refreshCityCache(prisma);
}

/**
 * One-time idempotent standardization of existing Consignee & Consignor cities
 * plus seeding any missing legitimate cities into the City Master.
 */
async function cleanupExistingCities(prisma) {
  await seedDefaultCities(prisma);

  let consigneesUpdated = 0;
  let consignorsUpdated = 0;
  const changes = {};

  const consignees = await prisma.consignee.findMany({
    where: { isActive: { not: false } },
    select: { id: true, city: true },
  });
  for (const c of consignees) {
    const orig = (c.city || '').trim();
    if (!orig) continue;
    const norm = normalizeCitySync(orig);
    if (norm && norm !== orig) {
      await prisma.consignee.update({ where: { id: c.id }, data: { city: norm } });
      consigneesUpdated++;
      const key = `${orig} -> ${norm}`;
      changes[key] = (changes[key] || 0) + 1;
    }
  }

  const consignors = await prisma.consignor.findMany({
    where: { isActive: { not: false } },
    select: { id: true, city: true },
  });
  for (const c of consignors) {
    const orig = (c.city || '').trim();
    if (!orig) continue;
    const norm = normalizeCitySync(orig);
    if (norm && norm !== orig) {
      await prisma.consignor.update({ where: { id: c.id }, data: { city: norm } });
      consignorsUpdated++;
      const key = `${orig} -> ${norm}`;
      changes[key] = (changes[key] || 0) + 1;
    }
  }

  return {
    consigneesChecked: consignees.length,
    consigneesUpdated,
    consignorsChecked: consignors.length,
    consignorsUpdated,
    topChanges: Object.entries(changes)
      .sort((a, b) => b[1] - a[1])
      .slice(0, 40)
      .map(([transition, count]) => ({ transition, count })),
  };
}

module.exports = {
  DEFAULT_CITIES,
  normalizeCitySync,
  normalizePartyName,
  normalizeAddressTitle,
  refreshCityCache,
  seedDefaultCities,
  cleanupExistingCities,
};

