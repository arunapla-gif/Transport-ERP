/**
 * Totals for the whole filtered GC / GDM register, not only the page the app loaded.
 * Sent only when the caller asks with ?summary=1, so older apps are unaffected.
 */

/** Register filters that older apps apply on the phone. Returns a list of Prisma conditions. */
function gcRegisterFilters(query) {
  const conditions = [];

  const company = String(query.company || '').toUpperCase();
  const isAp = { gcNumber: { startsWith: 'AP', mode: 'insensitive' } };
  if (company === 'AP') conditions.push(isAp);
  if (company === 'BELL') conditions.push({ NOT: isAp });

  // Same grouping as Gc.fromJson in the app: anything not Paid or billed counts as To Pay
  const payment = String(query.payment || '').toUpperCase();
  const paid = { freightType: { equals: 'Paid', mode: 'insensitive' } };
  const billed = {
    OR: [
      { freightType: { contains: 'bill', mode: 'insensitive' } },
      { freightType: { contains: 't.b.b', mode: 'insensitive' } },
      { freightType: { equals: 'Account', mode: 'insensitive' } },
    ],
  };
  if (payment === 'PAID') conditions.push(paid);
  if (payment === 'TBB') conditions.push(billed);
  if (payment === 'TO_PAY') {
    conditions.push({ OR: [{ freightType: null }, { NOT: { OR: [paid, ...billed.OR] } }] });
  }

  if (query.unloaded === '1') conditions.push({ gdmId: null });
  return conditions;
}

async function gcSummary(prisma, where, total) {
  const [money, goods] = await Promise.all([
    prisma.gC.aggregate({ where, _sum: { freightTotal: true, balanceFreight: true } }),
    prisma.gCItem.aggregate({ where: { gc: where }, _sum: { articleCount: true } }),
  ]);
  return {
    totalGcs: total,
    totalPackages: goods._sum.articleCount || 0,
    totalFreight: money._sum.freightTotal || 0,
    totalBalance: money._sum.balanceFreight || 0,
  };
}

async function gdmSummary(prisma, where, total) {
  const [money, totalGcs] = await Promise.all([
    prisma.gDM.aggregate({ where, _sum: { memoAmount: true, balanceAmount: true } }),
    // gdmId check is needed: an empty filter would also match GCs with no GDM
    prisma.gC.count({ where: { gdmId: { not: null }, gdm: where } }),
  ]);
  return {
    totalGdms: total,
    totalGcs,
    totalMemo: money._sum.memoAmount || 0,
    totalBalance: money._sum.balanceAmount || 0,
  };
}

module.exports = { gcRegisterFilters, gcSummary, gdmSummary };
