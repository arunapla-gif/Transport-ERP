const express = require('express');
const router = express.Router();
const prisma = require('../db');

const QA_TAG = 'QA_TEST';

async function cleanupQaData() {
  return prisma.$transaction(async (tx) => {
    const qaGcs = await tx.gC.findMany({
      where: {
        OR: [
          { gcNumber: { contains: '-QA' } },
          { privateMark: QA_TAG },
          { freightNote: QA_TAG },
        ],
      },
      select: { id: true },
    });
    const qaGcIds = qaGcs.map((g) => g.id);

    let deletedItems = 0;
    let deletedLogs = 0;
    let deletedGcs = 0;
    if (qaGcIds.length > 0) {
      deletedItems = (await tx.gCItem.deleteMany({ where: { gcId: { in: qaGcIds } } })).count;
      deletedLogs = (await tx.gcTrackingLog.deleteMany({ where: { gcId: { in: qaGcIds } } })).count;
      deletedGcs = (await tx.gC.deleteMany({ where: { id: { in: qaGcIds } } })).count;
    }

    const deletedGdms = (
      await tx.gDM.deleteMany({
        where: { gdmNumber: { startsWith: 'GDM-QA' } },
      })
    ).count;

    const deletedVehicles = (
      await tx.vehicle.deleteMany({
        where: {
          vehicleNumber: { in: ['TN99QA0001', 'KA01QA0002', 'TN99QA0003'] },
        },
      })
    ).count;

    const deletedDrivers = (
      await tx.driver.deleteMany({
        where: {
          OR: [
            { licenseNumber: { startsWith: 'QA-DL-' } },
            { name: { startsWith: 'QA - ' } },
          ],
        },
      })
    ).count;

    const deletedConsignors = (
      await tx.consignor.deleteMany({
        where: { name: { startsWith: 'QA - ' } },
      })
    ).count;

    const deletedConsignees = (
      await tx.consignee.deleteMany({
        where: { name: { startsWith: 'QA - ' } },
      })
    ).count;

    return {
      deletedGdms,
      deletedGcs,
      deletedItems,
      deletedLogs,
      deletedVehicles,
      deletedDrivers,
      deletedConsignors,
      deletedConsignees,
    };
  });
}

// GET /api/admin/qa-status — Check if any QA test records currently exist
router.get('/qa-status', async (req, res) => {
  try {
    const [consignors, consignees, vehicles, drivers, gcs, gdms] = await Promise.all([
      prisma.consignor.count({ where: { name: { startsWith: 'QA - ' } } }),
      prisma.consignee.count({ where: { name: { startsWith: 'QA - ' } } }),
      prisma.vehicle.count({ where: { vehicleNumber: { in: ['TN99QA0001', 'KA01QA0002', 'TN99QA0003'] } } }),
      prisma.driver.count({ where: { licenseNumber: { startsWith: 'QA-DL-' } } }),
      prisma.gC.count({ where: { OR: [{ gcNumber: { contains: '-QA' } }, { freightNote: QA_TAG }] } }),
      prisma.gDM.count({ where: { gdmNumber: { startsWith: 'GDM-QA' } } }),
    ]);
    res.json({
      hasQaData: consignors + consignees + vehicles + drivers + gcs + gdms > 0,
      counts: { consignors, consignees, vehicles, drivers, gcs, gdms },
    });
  } catch (err) {
    res.status(500).json({ error: 'Failed to check QA status', details: err.message });
  }
});

// POST /api/admin/qa-seed — Idempotently seeds comprehensive QA test pack (without touching real data)
router.post('/qa-seed', async (req, res) => {
  try {
    await cleanupQaData();

    const today = new Date();
    const nextYear = new Date(today.getFullYear() + 1, today.getMonth(), today.getDate());
    const lastYear = new Date(today.getFullYear() - 1, today.getMonth(), today.getDate());

    // 1. Seed QA Consignors (normal, intentional duplicate, long name, URP)
    const cnorStd = await prisma.consignor.create({
      data: {
        name: 'QA - STANDARD FIREWORKS PVT LTD',
        address: '1/3, THIRUTHANGAL ROAD, SIVAKASI',
        city: 'SIVAKASI',
        state: 'TAMIL NADU',
        stateCode: '33',
        pincode: '626123',
        gstin: '33AAAQA1111F1Z5',
        phone: '9842100001',
        branch: 'MAIN',
      },
    });
    await prisma.consignor.create({
      data: {
        name: 'QA - STANDARD FIREWORKS PRIVATE LIMITED',
        address: '1/3 THIRUTHANGAL RD, SIVAKASI',
        city: 'SIVAKASI',
        state: 'TAMIL NADU',
        stateCode: '33',
        pincode: '626123',
        gstin: '33AAAQA1111F1Z5', // Intentional duplicate GSTIN for Find Duplicates & Merge test
        phone: '9842100001',
        branch: 'MAIN',
      },
    });
    const cnorLong = await prisma.consignor.create({
      data: {
        name: 'QA - SRI MURUGAN PYROTECH & FANCY CRACKERS INDUSTRIES',
        address: 'PLOT 45/2B, INDUSTRIAL ESTATE, SATTUR MAIN ROAD, SIVAKASI',
        city: 'SIVAKASI',
        state: 'TAMIL NADU',
        stateCode: '33',
        pincode: '626124',
        gstin: '33BBBQA2222K1Z8',
        phone: '9842100002',
        branch: 'MAIN',
      },
    });
    const cnorUrp = await prisma.consignor.create({
      data: {
        name: 'QA - UNREGISTERED TRADERS (URP)',
        address: '88, BAZAAR STREET, SIVAKASI',
        city: 'SIVAKASI',
        state: 'TAMIL NADU',
        stateCode: '33',
        pincode: '626123',
        gstin: 'URP',
        phone: '',
        branch: 'MAIN',
      },
    });
    const cnorBng = await prisma.consignor.create({
      data: {
        name: 'QA - BENGALURU LOGISTICS SUPPLIERS',
        address: '12, PEENYA INDUSTRIAL AREA, PHASE 2',
        city: 'BENGALURU',
        state: 'KARNATAKA',
        stateCode: '29',
        pincode: '560058',
        gstin: '29CCCQA3333M1Z2',
        phone: '9900100003',
        branch: 'AP_BNG',
      },
    });

    // 2. Seed QA Consignees (Bengaluru, Chennai, Coimbatore, URP)
    const cneeBng = await prisma.consignee.create({
      data: {
        name: 'QA - SRI BALAJI TRADERS & DISTRIBUTORS',
        address: '42, AVENUE ROAD, CHICKPET',
        city: 'BENGALURU',
        state: 'KARNATAKA',
        stateCode: '29',
        pincode: '560002',
        gstin: '29DDDQA4444N1Z9',
        phone: '9900200001',
        branch: 'MAIN',
      },
    });
    const cneeChe = await prisma.consignee.create({
      data: {
        name: 'QA - CHENNAI SUPER CRACKERS AGENCIES',
        address: '104, BUNDER STREET, PARRYS CORNER',
        city: 'CHENNAI',
        state: 'TAMIL NADU',
        stateCode: '33',
        pincode: '600001',
        gstin: '33EEEQA5555P1Z4',
        phone: '9840100002',
        branch: 'MAIN',
      },
    });
    const cneeCbe = await prisma.consignee.create({
      data: {
        name: 'QA - COIMBATORE METRO AGENCIES',
        address: '21, OPPANAKARA STREET, TOWN HALL',
        city: 'COIMBATORE',
        state: 'TAMIL NADU',
        stateCode: '33',
        pincode: '641001',
        gstin: '33FFFQA6666Q1Z1',
        phone: '9843100003',
        branch: 'MAIN',
      },
    });
    const cneeUrp = await prisma.consignee.create({
      data: {
        name: 'QA - MYSURU UNREGISTERED BUYER (URP)',
        address: '7, SAYYAJI RAO ROAD',
        city: 'MYSURU',
        state: 'KARNATAKA',
        stateCode: '29',
        pincode: '570001',
        gstin: 'URP',
        phone: '',
        branch: 'MAIN',
      },
    });
    const cneeSvks = await prisma.consignee.create({
      data: {
        name: 'QA - SIVAKASI RETURN CONSIGNEE',
        address: '19, NEW ROAD, SIVAKASI',
        city: 'SIVAKASI',
        state: 'TAMIL NADU',
        stateCode: '33',
        pincode: '626123',
        gstin: '33GGGQA7777R1Z6',
        phone: '9842100009',
        branch: 'AP_BNG',
      },
    });

    // 3. Seed QA Vehicles (Valid TN, Valid KA, Expired FC/Insurance)
    const vehValid = await prisma.vehicle.create({
      data: {
        vehicleNumber: 'TN99QA0001',
        type: '10-Wheeler Taurus',
        ladenType: 'Closed Container',
        ownerName: 'QA - A.P. FLEET OWNERS',
        ownerPhone: '9842111111',
        makeModel: 'ASHOK LEYLAND 2820',
        fitnessExpiry: nextYear,
        insuranceExpiry: nextYear,
        npExpiry: nextYear,
        grossWeight: 28000,
        rcStatus: 'ACTIVE',
        rcVerified: true,
      },
    });
    const vehKa = await prisma.vehicle.create({
      data: {
        vehicleNumber: 'KA01QA0002',
        type: '6-Wheeler Eicher',
        ladenType: 'Open Body',
        ownerName: 'QA - BNG FLEET TRANSPORT',
        ownerPhone: '9900111112',
        makeModel: 'EICHER PRO 2110',
        fitnessExpiry: nextYear,
        insuranceExpiry: nextYear,
        npExpiry: nextYear,
        grossWeight: 12000,
        rcStatus: 'ACTIVE',
        rcVerified: true,
      },
    });
    await prisma.vehicle.create({
      data: {
        vehicleNumber: 'TN99QA0003',
        type: '6-Wheeler Lorry',
        ladenType: 'Open Body',
        ownerName: 'QA - EXPIRED DOCS OWNER',
        ownerPhone: '9842111113',
        makeModel: 'TATA 1109',
        fitnessExpiry: lastYear,
        insuranceExpiry: lastYear,
        npExpiry: lastYear,
        grossWeight: 11000,
        rcStatus: 'EXPIRED',
        rcVerified: false,
      },
    });

    // 4. Seed QA Drivers (Valid Heavy TR, Expired TR, LMV-only no Heavy)
    await prisma.driver.createMany({
      data: [
        {
          licenseNumber: 'QA-DL-VALID01',
          name: 'QA - KARTHIK (HEAVY TR VALID)',
          phone: '9842122221',
          rto: 'TN67 SIVAKASI',
          status: 'ACTIVE',
          validityNt: '2035-12-31',
          validityTr: '2029-12-31',
          vehicleClasses: ['LMV', 'TRANS', 'HTV'],
        },
        {
          licenseNumber: 'QA-DL-EXPTR02',
          name: 'QA - SELVAM (EXPIRED TR)',
          phone: '9842122222',
          rto: 'TN67 SIVAKASI',
          status: 'ACTIVE',
          validityNt: '2032-06-30',
          validityTr: '2024-03-15',
          vehicleClasses: ['LMV', 'TRANS', 'HTV'],
        },
        {
          licenseNumber: 'QA-DL-LMV03',
          name: 'QA - RAJA (LMV ONLY - NO HEAVY)',
          phone: '9842122223',
          rto: 'TN67 SIVAKASI',
          status: 'ACTIVE',
          validityNt: '2034-01-01',
          validityTr: '',
          vehicleClasses: ['MCWG', 'LMV'],
        },
      ],
    });

    // Helper to create a QA GC with items
    const createQaGc = async ({
      gcNumber,
      branch = 'MAIN',
      consignorId,
      consigneeId,
      invoiceNumber,
      invoiceValue,
      ewbNumber = null,
      ewbRawData = null,
      freightType = 'To Pay',
      freightTotal = 2500,
      advancePaid = 0,
      actualWeight = '250 KG',
      privateMark = QA_TAG,
      status = 'Booked',
      gdmId = null,
      goods = [{ articleCount: 10, units: 'CASES', hsn: '3604', description: 'FANCY FIREWORKS', weight: 250 }],
    }) => {
      return prisma.gC.create({
        data: {
          gcNumber,
          branch,
          financialYear: '2026-2027',
          type: gcNumber.startsWith('BELL') ? 'BELL' : 'AP',
          date: today,
          time: '10:30 AM',
          status,
          consignorId,
          consigneeId,
          invoiceDate: today,
          invoiceNumber,
          privateMark,
          invoiceValue,
          actualWeight,
          ewbNumber,
          ewbRawData,
          freightType,
          freightTotal,
          advancePaid,
          balanceFreight: Math.max(0, freightTotal - advancePaid),
          freightNote: QA_TAG,
          gdmId,
          goods: { create: goods },
        },
      });
    };

    // 5. Booked GCs (unloaded — ready for GDM Entry & GC Print tests)
    await createQaGc({
      gcNumber: 'AP-QA01',
      consignorId: cnorStd.id,
      consigneeId: cneeBng.id,
      invoiceNumber: 'QA-INV-101',
      invoiceValue: 125400,
      ewbNumber: '551000000001',
      ewbRawData: { ewayBillDate: '30/11/2026 09:00:00 AM', validUpto: '03/12/2026 11:59:00 PM', genGstin: '33AAAQA1111F1Z5', transporterId: '33AADHP9192F1Z0' },
      freightType: 'To Pay',
      freightTotal: 3450,
      advancePaid: 500,
      actualWeight: '420 KG',
      goods: [
        { articleCount: 25, units: 'CASES', hsn: '3604', description: 'FANCY FIREWORKS ASSORTED', weight: 300 },
        { articleCount: 10, units: 'CARTONS', hsn: '3604', description: 'SPARKLERS & CHAKKARS', weight: 120 },
      ],
    });

    await createQaGc({
      gcNumber: 'AP-QA02',
      consignorId: cnorStd.id,
      consigneeId: cneeChe.id,
      invoiceNumber: 'QA-INV-102',
      invoiceValue: 84000,
      ewbNumber: '55100000000299', // 14-digit EWB (Jan 2027 format)
      ewbRawData: { ewayBillDate: '30/11/2026 09:15:00 AM', validUpto: '02/12/2026 11:59:00 PM', genGstin: '33AAAQA1111F1Z5', transporterId: '33AADHP9192F1Z0' },
      freightType: 'Paid',
      freightTotal: 2200,
      advancePaid: 2200,
      actualWeight: '180 KG',
      goods: [{ articleCount: 15, units: 'CARTONS', hsn: '3604', description: 'ELECTRIC SPARKLERS', weight: 180 }],
    });

    await createQaGc({
      gcNumber: 'AP-QA03',
      consignorId: cnorUrp.id,
      consigneeId: cneeUrp.id,
      invoiceNumber: 'QA-INV-103',
      invoiceValue: 32500, // Below 50k, NO EWB + 6 goods items (stress-tests A5 GC print)
      ewbNumber: null,
      freightType: 'TBB',
      freightTotal: 4800,
      advancePaid: 0,
      actualWeight: '540 KG',
      goods: [
        { articleCount: 10, units: 'CASES', hsn: '3604', description: 'FLOWER POTS BIG', weight: 120 },
        { articleCount: 8, units: 'CARTONS', hsn: '3604', description: 'GROUND CHAKKARS', weight: 80 },
        { articleCount: 12, units: 'BUNDLES', hsn: '3604', description: 'ROCKETS WHISTLING', weight: 90 },
        { articleCount: 6, units: 'CASES', hsn: '3604', description: 'AERIAL SHOTS 12', weight: 100 },
        { articleCount: 5, units: 'CARTONS', hsn: '3604', description: 'PENCIL CRACKERS', weight: 70 },
        { articleCount: 4, units: 'BUNDLES', hsn: '3604', description: 'GIFT BOXES DELUXE', weight: 80 },
      ],
    });

    await createQaGc({
      gcNumber: 'AP-QA04',
      consignorId: cnorLong.id,
      consigneeId: cneeCbe.id,
      invoiceNumber: 'QA-INV-104',
      invoiceValue: 67500,
      ewbNumber: '551000000004',
      ewbRawData: { ewayBillDate: '30/11/2026 09:30:00 AM', validUpto: '02/12/2026 11:59:00 PM', genGstin: '33BBBQA2222K1Z8', transporterId: '33AADHP9192F1Z0' },
      freightType: 'To Pay',
      freightTotal: 1950,
      advancePaid: 0,
      actualWeight: '150 KG',
      goods: [{ articleCount: 12, units: 'CASES', hsn: '3604', description: 'FANCY AERIAL ASSORTED', weight: 150 }],
    });

    await createQaGc({
      gcNumber: 'BELL-QA01',
      consignorId: cnorStd.id,
      consigneeId: cneeBng.id,
      invoiceNumber: 'QA-BELL-201',
      invoiceValue: 95000,
      ewbNumber: '552000000001',
      ewbRawData: { ewayBillDate: '30/11/2026 09:45:00 AM', validUpto: '03/12/2026 11:59:00 PM', genGstin: '33AAAQA1111F1Z5', transporterId: '33AGKPK2374D1ZN' },
      freightType: 'To Pay',
      freightTotal: 2800,
      advancePaid: 300,
      actualWeight: '260 KG',
      goods: [{ articleCount: 20, units: 'CASES', hsn: '3604', description: 'BELL FIREWORKS', weight: 260 }],
    });

    await createQaGc({
      gcNumber: 'BELL-QA02',
      consignorId: cnorUrp.id,
      consigneeId: cneeChe.id,
      invoiceNumber: 'QA-BELL-202',
      invoiceValue: 28000,
      ewbNumber: null, // No EWB
      freightType: 'Paid',
      freightTotal: 1400,
      advancePaid: 1400,
      actualWeight: '95 KG',
      goods: [{ articleCount: 8, units: 'BUNDLES', hsn: '3604', description: 'COLOR MATCHES', weight: 95 }],
    });

    await createQaGc({
      gcNumber: 'AP_BNG-QA01',
      branch: 'AP_BNG',
      consignorId: cnorBng.id,
      consigneeId: cneeSvks.id,
      invoiceNumber: 'QA-BNG-301',
      invoiceValue: 112000,
      ewbNumber: '553000000001',
      ewbRawData: { ewayBillDate: '30/11/2026 10:00:00 AM', validUpto: '03/12/2026 11:59:00 PM', genGstin: '29CCCQA3333M1Z2', transporterId: '33AADHP9192F1Z0' },
      freightType: 'To Pay',
      freightTotal: 3100,
      advancePaid: 0,
      actualWeight: '310 KG',
      goods: [{ articleCount: 18, units: 'CARTONS', hsn: '4819', description: 'PACKAGING CORRUGATED BOXES', weight: 310 }],
    });

    // 6. GDM-QA01: Mixed AP + BELL GCs on the SAME truck (for per-GSTIN CEWB & Edit Mode testing)
    const gdmMixed = await prisma.gDM.create({
      data: {
        gdmNumber: 'GDM-QA01',
        branch: 'MAIN',
        date: today,
        time: '11:00 AM',
        status: 'Dispatched',
        vehicleId: vehValid.id,
        driverName: 'QA - KARTHIK (HEAVY TR VALID)',
        driverPhone: '9842122221',
        fromLocation: 'Sivakasi',
        toName: 'AS PER BILLS',
        deliveryAt: 'BENGALURU',
        destination: 'BENGALURU',
        memoAmount: 9600,
        advanceAmount: 2000,
        balanceAmount: 7600,
      },
    });
    await createQaGc({
      gcNumber: 'AP-QA05',
      consignorId: cnorStd.id,
      consigneeId: cneeBng.id,
      invoiceNumber: 'QA-INV-105',
      invoiceValue: 78000,
      ewbNumber: '551000000005',
      ewbRawData: { ewayBillDate: '30/11/2026 08:30:00 AM', validUpto: '03/12/2026 11:59:00 PM', genGstin: '33AAAQA1111F1Z5', transporterId: '33AADHP9192F1Z0' },
      freightTotal: 2400,
      status: 'Dispatched',
      gdmId: gdmMixed.id,
    });
    await createQaGc({
      gcNumber: 'AP-QA06',
      consignorId: cnorLong.id,
      consigneeId: cneeBng.id,
      invoiceNumber: 'QA-INV-106',
      invoiceValue: 64000,
      ewbNumber: '551000000006',
      ewbRawData: { ewayBillDate: '30/11/2026 08:45:00 AM', validUpto: '03/12/2026 11:59:00 PM', genGstin: '33BBBQA2222K1Z8', transporterId: '33AADHP9192F1Z0' },
      freightTotal: 2100,
      status: 'Dispatched',
      gdmId: gdmMixed.id,
    });
    await createQaGc({
      gcNumber: 'BELL-QA03',
      consignorId: cnorStd.id,
      consigneeId: cneeBng.id,
      invoiceNumber: 'QA-BELL-203',
      invoiceValue: 88000,
      ewbNumber: '552000000003',
      ewbRawData: { ewayBillDate: '30/11/2026 08:50:00 AM', validUpto: '03/12/2026 11:59:00 PM', genGstin: '33AAAQA1111F1Z5', transporterId: '33AGKPK2374D1ZN' },
      freightTotal: 2600,
      status: 'Dispatched',
      gdmId: gdmMixed.id,
    });
    await createQaGc({
      gcNumber: 'BELL-QA04',
      consignorId: cnorLong.id,
      consigneeId: cneeBng.id,
      invoiceNumber: 'QA-BELL-204',
      invoiceValue: 71000,
      ewbNumber: '552000000004',
      ewbRawData: { ewayBillDate: '30/11/2026 08:55:00 AM', validUpto: '03/12/2026 11:59:00 PM', genGstin: '33BBBQA2222K1Z8', transporterId: '33AGKPK2374D1ZN' },
      freightTotal: 2500,
      status: 'Dispatched',
      gdmId: gdmMixed.id,
    });

    // 7. GDM-QA02: Bengaluru AP_BNG Single-Consignee GDM
    const gdmBng = await prisma.gDM.create({
      data: {
        gdmNumber: 'GDM-QA02',
        branch: 'AP_BNG',
        date: today,
        time: '11:30 AM',
        status: 'Dispatched',
        vehicleId: vehKa.id,
        driverName: 'QA - KARTHIK (HEAVY TR VALID)',
        driverPhone: '9842122221',
        fromLocation: 'Bengaluru',
        toName: 'QA - SIVAKASI RETURN CONSIGNEE',
        deliveryAt: 'SIVAKASI',
        destination: 'SIVAKASI',
        memoAmount: 5500,
        advanceAmount: 1000,
        balanceAmount: 4500,
      },
    });
    await createQaGc({
      gcNumber: 'AP_BNG-QA02',
      branch: 'AP_BNG',
      consignorId: cnorBng.id,
      consigneeId: cneeSvks.id,
      invoiceNumber: 'QA-BNG-302',
      invoiceValue: 92000,
      ewbNumber: '553000000002',
      ewbRawData: { ewayBillDate: '30/11/2026 09:00:00 AM', validUpto: '03/12/2026 11:59:00 PM', genGstin: '29CCCQA3333M1Z2', transporterId: '33AADHP9192F1Z0' },
      freightTotal: 2800,
      status: 'Dispatched',
      gdmId: gdmBng.id,
    });
    await createQaGc({
      gcNumber: 'AP_BNG-QA03',
      branch: 'AP_BNG',
      consignorId: cnorBng.id,
      consigneeId: cneeSvks.id,
      invoiceNumber: 'QA-BNG-303',
      invoiceValue: 41000,
      ewbNumber: null,
      freightTotal: 2700,
      status: 'Dispatched',
      gdmId: gdmBng.id,
    });

    // 8. GDM-QA03: 25-GC High-Volume Multi-Page GDM (stress-tests multi-page GDM & 3-page CEWB PDFs)
    const gdmMulti = await prisma.gDM.create({
      data: {
        gdmNumber: 'GDM-QA03',
        branch: 'MAIN',
        date: today,
        time: '12:00 PM',
        status: 'Dispatched',
        vehicleId: vehValid.id,
        driverName: 'QA - KARTHIK (HEAVY TR VALID)',
        driverPhone: '9842122221',
        fromLocation: 'Sivakasi',
        toName: 'AS PER BILLS',
        deliveryAt: 'CHENNAI / BENGALURU',
        destination: 'CHENNAI',
        cewbNumber: '9988776655',
        memoAmount: 37500,
        advanceAmount: 5000,
        balanceAmount: 32500,
      },
    });
    const cnees = [cneeBng, cneeChe, cneeCbe, cneeUrp];
    const cnors = [cnorStd, cnorLong, cnorUrp];
    const units = ['CASES', 'CARTONS', 'BUNDLES'];
    for (let i = 1; i <= 25; i++) {
      const idxStr = String(i).padLeft ? String(i).padStart(2, '0') : String(i).padStart(2, '0');
      await createQaGc({
        gcNumber: `AP-QAM${idxStr}`,
        consignorId: cnors[i % cnors.length].id,
        consigneeId: cnees[i % cnees.length].id,
        invoiceNumber: `QA-M-${1000 + i}`,
        invoiceValue: 55000 + i * 2500,
        ewbNumber: `5590000000${idxStr}${i % 2 === 0 ? '99' : ''}`, // mix of 12-digit & 14-digit EWBs
        ewbRawData: {
          ewayBillDate: '30/11/2026 09:00:00 AM',
          validUpto: '03/12/2026 11:59:00 PM',
          genGstin: '33AAAQA1111F1Z5',
          transporterId: '33AADHP9192F1Z0',
        },
        freightTotal: 1500,
        status: 'Dispatched',
        gdmId: gdmMulti.id,
        goods: [
          {
            articleCount: 5 + (i % 10),
            units: units[i % units.length],
            hsn: '3604',
            description: `QA ASSORTED ITEM ${i}`,
            weight: 100 + i * 5,
          },
        ],
      });
    }

    res.json({
      success: true,
      message: 'QA test pack seeded cleanly without modifying existing data.',
      summary: {
        consignors: 5,
        consignees: 5,
        vehicles: 3,
        drivers: 3,
        bookedGcs: 7,
        gdms: [
          'GDM-QA01 (Mixed AP+BELL on TN99QA0001 — 4 GCs)',
          'GDM-QA02 (Bengaluru AP_BNG on KA01QA0002 — 2 GCs)',
          'GDM-QA03 (High-Volume Multi-Page — 25 GCs + sample CEWB)',
        ],
      },
    });
  } catch (err) {
    console.error('[QA Seed Error]:', err);
    res.status(500).json({ error: 'Failed to seed QA data', details: err.message });
  }
});

// DELETE /api/admin/qa-cleanup — Surgically removes ONLY QA-tagged test records
router.delete('/qa-cleanup', async (req, res) => {
  try {
    const deleted = await cleanupQaData();
    res.json({
      success: true,
      message: 'All QA test records removed. Real data untouched.',
      deleted,
    });
  } catch (err) {
    console.error('[QA Cleanup Error]:', err);
    res.status(500).json({ error: 'Failed to clean up QA data', details: err.message });
  }
});

module.exports = router;

