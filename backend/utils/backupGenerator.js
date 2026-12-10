const xlsx = require('xlsx');

function flattenForSheet(rows) {
  return rows.map((row) => {
    const out = {};
    for (const [k, v] of Object.entries(row)) {
      if (v === null || v === undefined) {
        out[k] = '';
      } else if (v instanceof Date) {
        out[k] = v.toISOString();
      } else if (typeof v === 'object') {
        out[k] = JSON.stringify(v);
      } else {
        out[k] = v;
      }
    }
    return out;
  });
}

async function safeFind(fn) {
  try {
    return await fn();
  } catch (err) {
    console.warn('[Backup] Skipped table:', err.message);
    return [];
  }
}

/**
 * Fetches a complete snapshot of all ERP operational, financial, and master tables.
 * Omits password hashes and active auth sessions for security.
 */
async function collectFullBackupData(prisma) {
  const [
    gcs,
    gcItems,
    gdms,
    trips,
    freightBills,
    consignors,
    consignees,
    vehicles,
    lorrySuppliers,
    drivers,
    godowns,
    units,
    unitMasters,
    hsnMasters,
    companies,
    branches,
    dailyTransactions,
    partyPayments,
    warehouseInwards,
    users,
  ] = await Promise.all([
    safeFind(() => prisma.gC.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() => prisma.gCItem.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() => prisma.gDM.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() => prisma.trip.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() => prisma.freightBill.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() => prisma.consignor.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() => prisma.consignee.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() => prisma.vehicle.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() => prisma.lorrySupplier.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() => prisma.driver.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() => prisma.godown.findMany({ orderBy: { id: 'asc' } })),
    safeFind(() => prisma.unit.findMany({ orderBy: { id: 'asc' } })),
    safeFind(() => prisma.unitMaster.findMany({ orderBy: { id: 'asc' } })),
    safeFind(() => prisma.hSNMaster.findMany({ orderBy: { id: 'asc' } })),
    safeFind(() => prisma.company.findMany({ orderBy: { id: 'asc' } })),
    safeFind(() => prisma.branch.findMany({ orderBy: { id: 'asc' } })),
    safeFind(() => prisma.dailyTransaction.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() => prisma.partyPayment.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() => prisma.warehouseInward.findMany({ orderBy: { id: 'desc' } })),
    safeFind(() =>
      prisma.user.findMany({
        select: { id: true, username: true, name: true, role: true, branch: true, isActive: true, createdAt: true },
        orderBy: { id: 'asc' },
      })
    ),
  ]);

  return {
    exportedAt: new Date().toISOString(),
    tables: {
      Goods_Consignments: gcs.map(({ ewbRawData, ...rest }) => rest),
      GC_Items: gcItems,
      GDMs: gdms,
      Trips: trips,
      Freight_Bills: freightBills,
      Consignors: consignors,
      Consignees: consignees,
      Vehicles: vehicles,
      Lorry_Suppliers: lorrySuppliers,
      Drivers: drivers,
      Godowns: godowns,
      Units: units,
      Unit_Masters: unitMasters,
      HSN_Masters: hsnMasters,
      Companies: companies,
      Branches: branches,
      Daily_Cashbook: dailyTransactions,
      Party_Payments: partyPayments,
      Warehouse_Inward: warehouseInwards,
      Users: users,
    },
  };
}

function buildExcelBackupBuffer(snapshot) {
  const workbook = xlsx.utils.book_new();
  const summaryRows = Object.entries(snapshot.tables).map(([name, rows]) => ({
    Table: name,
    Records: rows.length,
    Exported_At: snapshot.exportedAt,
  }));
  xlsx.utils.book_append_sheet(workbook, xlsx.utils.json_to_sheet(summaryRows), 'Summary');

  for (const [sheetName, rows] of Object.entries(snapshot.tables)) {
    const safeName = sheetName.slice(0, 31);
    const data = rows.length > 0 ? flattenForSheet(rows) : [{ Note: 'No records' }];
    xlsx.utils.book_append_sheet(workbook, xlsx.utils.json_to_sheet(data), safeName);
  }
  return xlsx.write(workbook, { type: 'buffer', bookType: 'xlsx' });
}

module.exports = {
  collectFullBackupData,
  buildExcelBackupBuffer,
};

