const num = (v) => Number(v) || 0;
const freightOf = (gdm) => (gdm.gcs || []).reduce((s, g) => s + num(g.freightTotal), 0);

/**
 * This GDM's share of the lorry cost. A trip's hire is paid once, so it is split across all
 * GDMs on the trip by freight, or equally when none of them has freight yet.
 */
function gdmLorryCost(gdm) {
  if (!gdm.trip) return num(gdm.memoAmount) || num(gdm.advanceAmount);

  const tripCost = num(gdm.trip.lorryHire) + num(gdm.trip.loadingCharge);
  const tripGdms = gdm.trip.gdms || [];
  if (tripGdms.length <= 1) return tripCost;

  const tripFreight = tripGdms.reduce((s, g) => s + freightOf(g), 0);
  const share = tripFreight > 0 ? freightOf(gdm) / tripFreight : 1 / tripGdms.length;
  return tripCost * share;
}

module.exports = { gdmLorryCost };
