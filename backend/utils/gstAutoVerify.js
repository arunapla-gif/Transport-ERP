const STATE_NAME_TO_CODE = {
  'jammu and kashmir': '01',
  'himachal pradesh': '02',
  'punjab': '03',
  'chandigarh': '04',
  'uttarakhand': '05',
  'haryana': '06',
  'delhi': '07',
  'rajasthan': '08',
  'uttar pradesh': '09',
  'bihar': '10',
  'sikkim': '11',
  'arunachal pradesh': '12',
  'nagaland': '13',
  'manipur': '14',
  'mizoram': '15',
  'tripura': '16',
  'meghalaya': '17',
  'assam': '18',
  'west bengal': '19',
  'jharkhand': '20',
  'odisha': '21',
  'chhattisgarh': '22',
  'madhya pradesh': '23',
  'gujarat': '24',
  'daman and diu': '25',
  'dadra and nagar haveli and daman and diu': '26',
  'maharashtra': '27',
  'andhra pradesh': '28',
  'karnataka': '29',
  'goa': '30',
  'lakshadweep': '31',
  'kerala': '32',
  'tamil nadu': '33',
  'puducherry': '34',
  'andaman and nicobar islands': '35',
  'telangana': '36',
  'ladakh': '38',
};

const GSTIN_REGEX = /^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}$/;

function cleanAddressParts(parts, companyName) {
  let joined = parts
    .filter((p) => p !== null && p !== undefined && String(p).trim() !== '')
    .map((p) => String(p).trim())
    .join(', ');

  if (!companyName || !companyName.trim()) return joined;

  try {
    const cleanName = companyName.replace(/[^a-zA-Z0-9 ]/g, '').trim();
    if (cleanName) {
      const pattern = cleanName
        .split(/\s+/)
        .map((w) => w.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'))
        .join('\\s*[^a-zA-Z0-9]*\\s*');
      const regex = new RegExp(`^${pattern}\\s*[^a-zA-Z0-9]*\\s*`, 'i');
      joined = joined.replace(regex, '');
    }
  } catch (_) {}

  return joined;
}

/**
 * Automatically verifies a brand-new 15-char GSTIN via AppyFlow and returns
 * enriched official GST fields + migrationType: 'GST_VERIFIED'.
 *
 * - Skips blank / URP / invalid-format GSTINs (0 API calls).
 * - Skips if payload is already 'GST_VERIFIED' (0 duplicate API calls).
 * - Gracefully falls back to original payload on timeout/error (never blocks billing).
 */
async function enrichPartyWithGstVerification({ name, stateCode, rest }) {
  const cleanGstin = (rest.gstin || '').toString().trim().toUpperCase();
  const updatedRest = { ...rest };
  if (cleanGstin) {
    updatedRest.gstin = cleanGstin;
  } else if (rest.gstin !== undefined) {
    updatedRest.gstin = '';
  }

  let resolvedName = (name || '').toString().trim();
  let resolvedStateCode = stateCode;

  // Only call AppyFlow for valid 15-char GSTINs that aren't already verified
  if (
    !GSTIN_REGEX.test(cleanGstin) ||
    updatedRest.migrationType === 'GST_VERIFIED'
  ) {
    return { name: resolvedName, stateCode: resolvedStateCode, rest: updatedRest, verified: false };
  }

  const keySecret = process.env.APPYFLOW_KEY_SECRET || '7eWP3WelRNexYGJ172L3Hb8JNrY2';
  try {
    const response = await fetch(
      `https://appyflow.in/api/verifyGST?gstNo=${encodeURIComponent(cleanGstin)}&key_secret=${encodeURIComponent(keySecret)}`,
      { signal: AbortSignal.timeout(5000) }
    );
    if (!response.ok) {
      return { name: resolvedName, stateCode: resolvedStateCode, rest: updatedRest, verified: false };
    }
    const data = await response.json();
    const info = data && !data.error ? data.taxpayerInfo : null;
    if (!info || typeof info !== 'object') {
      return { name: resolvedName, stateCode: resolvedStateCode, rest: updatedRest, verified: false };
    }

    const addr = (info.pradr && typeof info.pradr === 'object' && info.pradr.addr && typeof info.pradr.addr === 'object')
      ? info.pradr.addr
      : {};

    const tradeName = (info.tradeNam || '').toString().trim();
    const legalName = (info.lgnm || '').toString().trim();
    const companyName = tradeName || legalName;

    const primaryAddress = cleanAddressParts(
      [addr.bno, addr.bnm, addr.st, addr.flno],
      companyName || resolvedName
    );
    const city = (addr.loc || addr.city || '').toString().trim();
    const district = (addr.dst || '').toString().trim();
    const state = (addr.stcd || '').toString().trim();
    const pincode = (addr.pncd || addr.pincode || '').toString().trim();
    const mappedStateCode = (state && STATE_NAME_TO_CODE[state.toLowerCase()]) || cleanGstin.substring(0, 2);

    const additionalAddresses = [];
    if (Array.isArray(info.adadr)) {
      for (const a of info.adadr) {
        if (a && typeof a === 'object' && a.addr && typeof a.addr === 'object') {
          const adr = a.addr;
          additionalAddresses.push({
            address: cleanAddressParts([adr.bno, adr.bnm, adr.st, adr.flno], companyName || resolvedName),
            city: (adr.loc || adr.city || '').toString().trim(),
            district: (adr.dst || '').toString().trim(),
            state: (adr.stcd || '').toString().trim(),
            pincode: (adr.pncd || adr.pincode || '').toString().trim(),
          });
        }
      }
    }

    if (companyName) resolvedName = companyName;
    if (legalName) updatedRest.legalName = legalName;
    updatedRest.panNumber = cleanGstin.substring(2, 12);
    if (primaryAddress) updatedRest.address = primaryAddress;
    if (city) updatedRest.city = city;
    if (district) updatedRest.district = district;
    if (state) updatedRest.state = state;
    if (mappedStateCode) resolvedStateCode = mappedStateCode;
    if (pincode) updatedRest.pincode = pincode;
    if (additionalAddresses.length > 0) updatedRest.addresses = additionalAddresses;
    updatedRest.migrationType = 'GST_VERIFIED';

    console.log(`[GST Auto-Verify] Verified ${cleanGstin} -> "${resolvedName}"`);
    return { name: resolvedName, stateCode: resolvedStateCode, rest: updatedRest, verified: true };
  } catch (err) {
    console.warn(`[GST Auto-Verify] Fallback to unverified save for ${cleanGstin}:`, err.message);
    return { name: resolvedName, stateCode: resolvedStateCode, rest: updatedRest, verified: false };
  }
}

module.exports = { enrichPartyWithGstVerification, GSTIN_REGEX };

