// Canonical Official City / Station Master & Auto-Normalizer
// Standardizes city names across Consignors, Consignees, GCs, GDMs, E-Way Bills & GSTIN lookups.

const DEFAULT_CITIES = [
  // Karnataka (Official Names + Traditional Aliases & Common Typos)
  { name: 'HUBBALLI', state: 'Karnataka', aliases: 'HUBLI, HBL, HUBBALI, HUBALI, OLD HUBBALLI, BIDNAL HUBLI', isHub: true },
  { name: 'BENGALURU', state: 'Karnataka', aliases: 'BANGALORE, BLR, BNG, BANGALURU, BENGALORE', isHub: true },
  { name: 'MANGALURU', state: 'Karnataka', aliases: 'MANGALORE, MGLR, MANGLORE, MANGALOR', isHub: true },
  { name: 'BELAGAVI', state: 'Karnataka', aliases: 'BELGAUM, BELGAVI, BELGAUN, BALGAUM, BGM', isHub: true },
  { name: 'SHIVAMOGGA', state: 'Karnataka', aliases: 'SHIMOGA, SHIVAMOGA', isHub: true },
  { name: 'MYSURU', state: 'Karnataka', aliases: 'MYSORE, MYS', isHub: true },
  { name: 'VIJAYAPURA', state: 'Karnataka', aliases: 'BIJAPUR, VIJAYAPUR, VIJAYPURA, BJP', isHub: false },
  { name: 'BALLARI', state: 'Karnataka', aliases: 'BELLARY, BELLARI, BALARI', isHub: false },
  { name: 'KALABURAGI', state: 'Karnataka', aliases: 'GULBARGA, GULBURGA', isHub: false },
  { name: 'TUMAKURU', state: 'Karnataka', aliases: 'TUMKUR, TUMAKUR', isHub: false },
  { name: 'HOSAPETE', state: 'Karnataka', aliases: 'HOSPET, HOSPETE, HOSEPT', isHub: false },
  { name: 'DAVANAGERE', state: 'Karnataka', aliases: 'DAVANGERE, DAVANGER, DVG', isHub: true },
  { name: 'BAGALKOTE', state: 'Karnataka', aliases: 'BAGALKOT', isHub: false },
  { name: 'CHIKKAMAGALURU', state: 'Karnataka', aliases: 'CHIKMAGALUR, CHIKKAMAGALUR, CHICKMANGALORE, CHICKMNAGALORE, BESIDE ANJANEYA TEMPLE CHIKMAGALUR', isHub: false },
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
  { name: 'CHITRADURGA', state: 'Karnataka', aliases: 'CHITRADURG, CHITRDURGA', isHub: false },
  { name: 'HARIHAR', state: 'Karnataka', aliases: 'HARIHARA', isHub: false },
  { name: 'RAICHUR', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'GANGAVATHI', state: 'Karnataka', aliases: 'GANGAVATI, GANGAWATI', isHub: false },
  { name: 'KOPPAL', state: 'Karnataka', aliases: 'KOPPALA', isHub: false },
  { name: 'BIDAR', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'YADGIR', state: 'Karnataka', aliases: 'YADGIRI', isHub: false },
  { name: 'GOKAK', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'NIPPANI', state: 'Karnataka', aliases: 'NIPANI', isHub: false },
  { name: 'ATHANI', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'ILKAL', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'JAMKHANDI', state: 'Karnataka', aliases: 'JHAMKHANDI, JHAMKHNDI, TQ JAMKHANDI', isHub: false },
  { name: 'MUDHOL', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'NAVALGUND', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'SIRSI', state: 'Karnataka', aliases: 'SIRISI, SRISI', isHub: false },
  { name: 'KARWAR', state: 'Karnataka', aliases: 'KARWAD', isHub: false },
  { name: 'ANKOLA', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'KUMTA', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'HONNAVAR', state: 'Karnataka', aliases: 'HONAVAR', isHub: false },
  { name: 'BHATKAL', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'SAGAR', state: 'Karnataka', aliases: 'SAGARA', isHub: false },
  { name: 'BHADRAVATHI', state: 'Karnataka', aliases: 'BHADRAVATI, BHATHRAVATHI', isHub: false },
  { name: 'TARIKERE', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'HASSAN', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'MADIKERI', state: 'Karnataka', aliases: 'MERCARA, COORG', isHub: false },
  { name: 'MANDYA', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'KOLAR', state: 'Karnataka', aliases: '', isHub: false },
  // Additional Karnataka Towns from Live Consignee Master
  { name: 'SULLIA', state: 'Karnataka', aliases: 'SULLAI', isHub: false },
  { name: 'HIRIYUR', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'DANDELI', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'SANDUR', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'SIRUGUPPA', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'SINDAGI', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'CHIKODI', state: 'Karnataka', aliases: 'CHIKKODI', isHub: false },
  { name: 'SHIKARIPUR', state: 'Karnataka', aliases: 'SHIKARIPURA', isHub: false },
  { name: 'SORAB', state: 'Karnataka', aliases: 'SORABA', isHub: false },
  { name: 'RON', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'GAURIBIDANUR', state: 'Karnataka', aliases: 'GOWRIBIDANUR', isHub: false },
  { name: 'GAJENDRAGAD', state: 'Karnataka', aliases: 'GAJENDRAGARH', isHub: false },
  { name: 'HAGARIBOMMANAHALLI', state: 'Karnataka', aliases: 'HAGRIBOMMANAHALLI, OLD HAGARIBOMMANAHALLI, BOMMANAHALII', isHub: false },
  { name: 'HOSANAGARA', state: 'Karnataka', aliases: 'HOSANAGAR, HOSANAGARA TALUK', isHub: false },
  { name: 'BELLARE', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'HIREKERUR', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'KUKANOOR', state: 'Karnataka', aliases: 'KUKNOOR', isHub: false },
  { name: 'KATAPADI', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'HOLALKERE', state: 'Karnataka', aliases: 'HOLALKERE R S', isHub: false },
  { name: 'KURUGODU', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'LAKSHMESHWAR', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'SHAHAPUR', state: 'Karnataka', aliases: 'SHAHPUR', isHub: false },
  { name: 'KUNDGOL', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'SEDAM', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'HANGAL', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'KADUR', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'SHAHABAD', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'RAYBAG', state: 'Karnataka', aliases: 'RAIBAG', isHub: false },
  { name: 'HUNGUND', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'GULEDGUDD', state: 'Karnataka', aliases: 'GULEDGUDDA', isHub: false },
  { name: 'AMINGAD', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'MULGUND', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'TORANGALLU', state: 'Karnataka', aliases: 'TORANAGALLU', isHub: false },
  { name: 'BANTWAL', state: 'Karnataka', aliases: 'BANTWALA', isHub: false },
  { name: 'YELLAPUR', state: 'Karnataka', aliases: 'YELLAPURA', isHub: false },
  { name: 'CHINTAMANI', state: 'Karnataka', aliases: '', isHub: false },
  { name: 'NANJANGUD', state: 'Karnataka', aliases: 'NANJANAGUDU', isHub: false },
  { name: 'SAKLESHPUR', state: 'Karnataka', aliases: 'SAKKALESHPUR, SAKALESHPURA', isHub: false },
  { name: 'K.R. NAGAR', state: 'Karnataka', aliases: 'K.R.NAGAR, KR NAGAR', isHub: false },
  { name: 'BAIKAMPADY', state: 'Karnataka', aliases: '', isHub: false },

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

  // Goa (North Goa & South Goa)
  { name: 'GOA', state: 'Goa', aliases: 'NORTHGOA, NORTH GOA, SOUTH GOA, BEREDEZ GOA', isHub: true },
  { name: 'PANAJI', state: 'Goa', aliases: 'PANJIM, PONJE', isHub: true },
  { name: 'MAPUSA', state: 'Goa', aliases: 'MAPUCA, MAPSA', isHub: true },
  { name: 'PONDA', state: 'Goa', aliases: 'PHONDA', isHub: true },
  { name: 'BICHOLIM', state: 'Goa', aliases: 'BICHOLI', isHub: false },
  { name: 'PERNEM', state: 'Goa', aliases: 'PEDNE', isHub: false },
  { name: 'SANQUELIM', state: 'Goa', aliases: 'SANKHALI, SANQUELI', isHub: false },
  { name: 'VALPOI', state: 'Goa', aliases: 'VALPOY', isHub: false },
  { name: 'PORVORIM', state: 'Goa', aliases: 'ALTO PORVORIM, ALTO PRVORIM, PRVORIM, PRVORIUM', isHub: false },
  { name: 'SIOLIM', state: 'Goa', aliases: '', isHub: false },
  { name: 'ASSANORA', state: 'Goa', aliases: '', isHub: false },
  { name: 'ASSOLDA', state: 'Goa', aliases: '', isHub: false },
  { name: 'CALANGUTE', state: 'Goa', aliases: '', isHub: false },
  { name: 'CANDOLIM', state: 'Goa', aliases: '', isHub: false },
  { name: 'OLD GOA', state: 'Goa', aliases: 'VELHA GOA', isHub: false },
  { name: 'TIVIM', state: 'Goa', aliases: 'THIVIM', isHub: false },
  { name: 'CORLIM', state: 'Goa', aliases: 'KHORLIM', isHub: false },
  { name: 'MARGAO', state: 'Goa', aliases: 'MADGAON, MARGAON', isHub: true },
  { name: 'VASCO', state: 'Goa', aliases: 'VASCO DA GAMA, VASCO-DA-GAMA, MORMUGAO', isHub: true },
  { name: 'VERNA', state: 'Goa', aliases: 'VERNA INDUSTRIAL ESTATE', isHub: false },
  { name: 'CURCHOREM', state: 'Goa', aliases: 'KUDCHADE, CACORA', isHub: false },
  { name: 'QUEPEM', state: 'Goa', aliases: 'KEPEM', isHub: false },
  { name: 'CUNCOLIM', state: 'Goa', aliases: 'KUNKALLI', isHub: false },
  { name: 'SANGUEM', state: 'Goa', aliases: 'SANGE', isHub: false },
  { name: 'CANACONA', state: 'Goa', aliases: 'CHAUDI, KANKON', isHub: false },
  { name: 'FATORDA', state: 'Goa', aliases: '', isHub: false },
  { name: 'NAVELIM', state: 'Goa', aliases: '', isHub: false },
  { name: 'CHICALIM', state: 'Goa', aliases: '', isHub: false },
  { name: 'DABOLIM', state: 'Goa', aliases: '', isHub: false },

  // Maharashtra — Major Hubs + All 9 Southern Districts
  { name: 'PUNE', state: 'Maharashtra', aliases: 'POONA', isHub: true },
  { name: 'MUMBAI', state: 'Maharashtra', aliases: 'BOMBAY', isHub: true },
  { name: 'NASHIK', state: 'Maharashtra', aliases: 'NASIK', isHub: false },
  { name: 'NAGPUR', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'AKOLA', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'KHAMGAON', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'ARONDA', state: 'Maharashtra', aliases: '', isHub: false },

  // 1. Kolhapur District
  { name: 'KOLHAPUR', state: 'Maharashtra', aliases: 'KOLAPUR, KOP', isHub: true },
  { name: 'ICHALKARANJI', state: 'Maharashtra', aliases: 'ICHALKARANJ, ICHALKARANJI TAL HATKANAGALE', isHub: false },
  { name: 'JAYSINGPUR', state: 'Maharashtra', aliases: 'JAISINGPUR, JAYSINGHPUR', isHub: false },
  { name: 'GADHINGLAJ', state: 'Maharashtra', aliases: 'TAL- GADHINGLAJ', isHub: false },
  { name: 'PETH VADGAON', state: 'Maharashtra', aliases: 'PETHVADGAON', isHub: false },
  { name: 'UCHGAON', state: 'Maharashtra', aliases: 'UNCHGAO', isHub: false },
  { name: 'KAGAL', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'KURUNDWAD', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'MALKAPUR', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'MURGUD', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'PANHALA', state: 'Maharashtra', aliases: '', isHub: false },

  // 2. Sangli District
  { name: 'SANGLI', state: 'Maharashtra', aliases: 'SANGALI, SGL', isHub: true },
  { name: 'MIRAJ', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'MADHAVNAGAR', state: 'Maharashtra', aliases: 'MADHAVANAGAR', isHub: false },
  { name: 'KADEGAON', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'SHIRALA', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'ISLAMPUR', state: 'Maharashtra', aliases: 'URAN ISLAMPUR', isHub: false },
  { name: 'VITA', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'TASGAON', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'ASHTA', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'PALUS', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'JATH', state: 'Maharashtra', aliases: 'JAT', isHub: false },
  { name: 'KAVATHE MAHANKAL', state: 'Maharashtra', aliases: '', isHub: false },

  // 3. Satara District (includes NUNE)
  { name: 'SATARA', state: 'Maharashtra', aliases: 'STR', isHub: false },
  { name: 'KARAD', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'NUNE', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'PHALTAN', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'WAI', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'MAHABALESHWAR', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'PANCHGANI', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'RAHIMATPUR', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'KOREGAON', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'SHIRWAL', state: 'Maharashtra', aliases: '', isHub: false },

  // 4. Solapur District
  { name: 'SOLAPUR', state: 'Maharashtra', aliases: 'SHOLAPUR, SUR', isHub: true },
  { name: 'PANDHARPUR', state: 'Maharashtra', aliases: 'PANDARPUR', isHub: false },
  { name: 'BARSHI', state: 'Maharashtra', aliases: 'BARSI', isHub: false },
  { name: 'AKKALKOT', state: 'Maharashtra', aliases: 'AKALKOT', isHub: false },
  { name: 'SANGOLA', state: 'Maharashtra', aliases: 'SANGOLE', isHub: false },
  { name: 'MANGALWEDHA', state: 'Maharashtra', aliases: 'MANGALVEDHE', isHub: false },
  { name: 'KURDUWADI', state: 'Maharashtra', aliases: 'KURDUVADI', isHub: false },
  { name: 'KARMALA', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'MOHOL', state: 'Maharashtra', aliases: '', isHub: false },

  // 5. Sindhudurg District (South Konkan)
  { name: 'SAWANTWADI', state: 'Maharashtra', aliases: 'SAVANTWADI', isHub: false },
  { name: 'KUDAL', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'KANKAVLI', state: 'Maharashtra', aliases: 'KANKAVALI', isHub: false },
  { name: 'MALVAN', state: 'Maharashtra', aliases: 'MALWAN', isHub: false },
  { name: 'VENGURLA', state: 'Maharashtra', aliases: 'VENGURLE', isHub: false },
  { name: 'ORAS', state: 'Maharashtra', aliases: 'OROS, SINDHUDURG NAGARI', isHub: false },
  { name: 'DEVGAD', state: 'Maharashtra', aliases: 'DEOGAD', isHub: false },

  // 6. Ratnagiri District (South Konkan)
  { name: 'RATNAGIRI', state: 'Maharashtra', aliases: 'RTN', isHub: false },
  { name: 'CHIPLUN', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'KHED', state: 'Maharashtra', aliases: 'BAZARPETH KHED', isHub: false },
  { name: 'RAJAPUR', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'LANJA', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'DAPOLI', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'GUHAGAR', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'SANGAMESHWAR', state: 'Maharashtra', aliases: '', isHub: false },

  // 7. Dharashiv District (formerly Osmanabad)
  { name: 'DHARASHIV', state: 'Maharashtra', aliases: 'OSMANABAD, USMANABAD', isHub: false },
  { name: 'TULJAPUR', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'OMERGA', state: 'Maharashtra', aliases: 'UMERGA', isHub: false },
  { name: 'KALAMB', state: 'Maharashtra', aliases: 'KALAM', isHub: false },
  { name: 'PARANDA', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'BHOOM', state: 'Maharashtra', aliases: 'BHUM', isHub: false },

  // 8. Latur District
  { name: 'LATUR', state: 'Maharashtra', aliases: 'LUR', isHub: true },
  { name: 'UDGIR', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'AHMEDPUR', state: 'Maharashtra', aliases: 'AHMADPUR', isHub: false },
  { name: 'AUSA', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'NILANGA', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'CHAKUR', state: 'Maharashtra', aliases: '', isHub: false },

  // 9. Nanded District
  { name: 'NANDED', state: 'Maharashtra', aliases: 'NED', isHub: true },
  { name: 'DEGLOOR', state: 'Maharashtra', aliases: 'DEGLUR', isHub: false },
  { name: 'KINWAT', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'MUKHED', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'HADGAON', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'DHARMABAD', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'KANDHAR', state: 'Maharashtra', aliases: '', isHub: false },
  { name: 'LOHA', state: 'Maharashtra', aliases: '', isHub: false },

  // Kerala & AP/Telangana
  { name: 'KOCHI', state: 'Kerala', aliases: 'COCHIN, ERNAKULAM', isHub: true },
  { name: 'THIRUVANANTHAPURAM', state: 'Kerala', aliases: 'TRIVANDRUM', isHub: false },
  { name: 'KOZHIKODE', state: 'Kerala', aliases: 'CALICUT', isHub: false },
  { name: 'HYDERABAD', state: 'Telangana', aliases: 'HYD, SECUNDERABAD', isHub: true },
  { name: 'VIJAYAWADA', state: 'Andhra Pradesh', aliases: 'BZA', isHub: true },
  { name: 'VISAKHAPATNAM', state: 'Andhra Pradesh', aliases: 'VIZAG', isHub: false },

  // Rajasthan
  { name: 'JAIPUR', state: 'Rajasthan', aliases: '', isHub: true },
  { name: 'UDAIPUR', state: 'Rajasthan', aliases: '', isHub: false },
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
  // Handle "TOWN, STATE" (e.g. "MAPUSA, GOA" -> "MAPUSA") and "LOCALITY, CITY" (e.g. "SHEREWAD ,HUBLI" -> "HUBBALLI")
  if (upper.includes(',')) {
    const parts = upper.split(',').map((p) => p.trim()).filter(Boolean);
    if (parts.length >= 2) {
      const head = parts[0];
      const tail = parts[parts.length - 1];
      if (_aliasMap.has(head) && _aliasMap.get(head) !== 'GOA') {
        return _aliasMap.get(head);
      }
      if (_aliasMap.has(tail) && _aliasMap.get(tail) !== 'GOA') {
        return _aliasMap.get(tail);
      }
    }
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
        update: {
          state: c.state,
          aliases: c.aliases || null,
          isHub: Boolean(c.isHub),
          isActive: true,
        },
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

