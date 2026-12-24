const express = require('express');
const router = express.Router();
const prisma = require('../db');
const { godownItems, stockState, stockWhere, sumItems, classifyUnit } = require('../utils/godownStock');

// ==============================
// WAREHOUSE INWARD ENDPOINTS
// ==============================
router.get('/warehouse-inward', async (req, res) => {
  try {
    const { date } = req.query;
    const rawHeaderBranch = req.headers['x-branch-id'];
    const branch = (req.user && req.user.role !== 'admin')
      ? req.user.branch
      : (rawHeaderBranch && rawHeaderBranch !== 'ALL' ? rawHeaderBranch : (req.query.branch || 'ALL'));
    let whereClause = {};

    if (branch && branch !== 'ALL') {
      whereClause.branch = branch;
    }
    
    if (date) {
      const rawDate = date.toString().trim().slice(0, 10);
      const startOfDay = new Date(`${rawDate}T00:00:00+05:30`);
      const endOfDay = new Date(`${rawDate}T23:59:59.999+05:30`);
      if (isNaN(startOfDay.getTime()) || isNaN(endOfDay.getTime())) {
        return res.status(400).json({ error: 'Invalid date format. Use YYYY-MM-DD.' });
      }
      whereClause.createdAt = {
        gte: startOfDay,
        lte: endOfDay
      };
    } else {
      // Default to today in IST (+05:30) so 12:00 AM–5:30 AM IST entries stay on today
      const istNow = new Date(Date.now() + 5.5 * 60 * 60 * 1000);
      const istDateStr = istNow.toISOString().slice(0, 10);
      whereClause.createdAt = {
        gte: new Date(`${istDateStr}T00:00:00+05:30`)
      };
    }

    const rawPage = req.query.page ? parseInt(req.query.page, 10) : undefined;
    const page = (rawPage !== undefined && !isNaN(rawPage) && rawPage > 0) ? rawPage : undefined;
    const rawLimit = req.query.limit ? parseInt(req.query.limit, 10) : 50;
    const limit = (!isNaN(rawLimit) && rawLimit > 0) ? Math.min(rawLimit, 500) : 50;

    if (page) {
      const skip = (page - 1) * limit;
      const [inwards, total] = await Promise.all([
        prisma.warehouseInward.findMany({
          where: whereClause,
          orderBy: { createdAt: 'desc' },
          skip,
          take: limit
        }),
        prisma.warehouseInward.count({ where: whereClause })
      ]);
      return res.json({ data: inwards, total, page, totalPages: Math.ceil(total / limit) });
    }

    const inwards = await prisma.warehouseInward.findMany({
      where: whereClause,
      orderBy: { createdAt: 'desc' },
      take: limit
    });
    res.json(inwards);
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Failed to fetch inward entries' });
  }
});

router.post('/warehouse-inward', async (req, res) => {
  try {
    const rawHeaderBranch = req.headers['x-branch-id'];
    const branch = (req.user && req.user.role !== 'admin')
      ? req.user.branch
      : (rawHeaderBranch && rawHeaderBranch !== 'ALL' ? rawHeaderBranch : 'MAIN');
    const { consignorName, consignorPhone, consigneeName, articles, godownNo, ewayBillNo, remarks, consigneeCity } = req.body;

    if (!consignorName || !consigneeName || !articles || !godownNo) {
      return res.status(400).json({ error: 'Consignor, Consignee, Articles, and Godown are required.' });
    }

    // Auto-retry with incremented receipt number to prevent concurrent collision
    let attempts = 0;
    let inward = null;
    while (attempts < 3) {
      try {
        const lastEntry = await prisma.warehouseInward.findFirst({
          orderBy: { receiptNo: 'desc' },
          where: { receiptNo: { not: null } }
        });
        const nextReceiptNo = lastEntry && lastEntry.receiptNo ? lastEntry.receiptNo + 1 : 1;

        inward = await prisma.warehouseInward.create({ 
          data: {
            consignorName,
            consignorPhone: consignorPhone || null,
            consigneeName,
            consigneeCity: consigneeCity || null,
            articles: parseInt(articles) || 1,
            godownNo,
            ewayBillNo: ewayBillNo || null,
            remarks: remarks || null,
            branch,
            receiptNo: nextReceiptNo
          } 
        });
        break;
      } catch (createErr) {
        if (createErr.code === 'P2002' && attempts < 2) {
          attempts++;
          continue;
        }
        throw createErr;
      }
    }

    res.json(inward);
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Failed to save inward entry' });
  }
});

router.put('/warehouse-inward/:id', async (req, res) => {
  try {
    const parsedId = parseInt(req.params.id, 10);
    if (isNaN(parsedId) || parsedId <= 0) {
      return res.status(400).json({ error: 'Valid Inward ID is required' });
    }
    const {
      consignorName, consignorPhone, consigneeName, consigneeCity,
      articles, godownNo, ewayBillNo, remarks, status
    } = req.body;
    const updateData = {
      ...(consignorName !== undefined && { consignorName }),
      ...(consignorPhone !== undefined && { consignorPhone: consignorPhone || null }),
      ...(consigneeName !== undefined && { consigneeName }),
      ...(consigneeCity !== undefined && { consigneeCity: consigneeCity || null }),
      ...(articles !== undefined && { articles: parseInt(articles, 10) || 1 }),
      ...(godownNo !== undefined && { godownNo }),
      ...(ewayBillNo !== undefined && { ewayBillNo: ewayBillNo || null }),
      ...(remarks !== undefined && { remarks: remarks || null }),
      ...(status !== undefined && { status }),
    };
    const inward = await prisma.warehouseInward.update({
      where: { id: parsedId },
      data: updateData
    });
    res.json(inward);
  } catch (error) {
    if (error.code === 'P2025') {
      return res.status(404).json({ error: 'Inward entry not found' });
    }
    console.error(error);
    res.status(500).json({ error: 'Failed to update inward entry' });
  }
});

router.delete('/warehouse-inward/:id', async (req, res) => {
  try {
    const { id } = req.params;
    const parsedId = parseInt(id);
    if (isNaN(parsedId) || parsedId <= 0) {
      return res.status(400).json({ error: 'Valid Inward ID is required' });
    }

    const deleted = await prisma.warehouseInward.delete({
      where: { id: parsedId }
    });
    res.json({ message: 'Warehouse inward entry deleted successfully', deleted });
  } catch (error) {
    console.error('Failed to delete warehouse inward:', error);
    res.status(500).json({ error: 'Failed to delete inward entry' });
  }
});

// ==============================
// WAREHOUSE INTELLIGENCE & ANALYTICS
// ==============================
router.get('/warehouse-intelligence', async (req, res) => {
  try {
    const fy = (req.query.fy || 'ALL').toString().trim();
    const partyType = (req.query.partyType || 'consignor').toString().toLowerCase() === 'consignee'
      ? 'consignee'
      : 'consignor';
    const rawHeaderBranch = req.headers['x-branch-id'];
    const branch = (req.user && req.user.role !== 'admin')
      ? req.user.branch
      : (rawHeaderBranch && rawHeaderBranch !== 'ALL' ? rawHeaderBranch : 'ALL');

    const whereBase = {};
    if (branch && branch !== 'ALL') {
      whereBase.branch = branch;
    }

    // Optional Indian Financial Year filter (e.g. 2026-2027 => 2026-04-01 to 2027-03-31)
    const periodWhere = { ...whereBase };
    const fyMatch = fy.match(/^(\d{4})-(\d{4})$/);
    if (fyMatch) {
      const startYear = parseInt(fyMatch[1], 10);
      const endYear = parseInt(fyMatch[2], 10);
      periodWhere.date = {
        gte: new Date(Date.UTC(startYear, 3, 1, 0, 0, 0)),
        lte: new Date(Date.UTC(endYear, 2, 31, 23, 59, 59, 999)),
      };
    }

    const [godownMaster, freeGcs, draftGcs, periodGcs] = await Promise.all([
      prisma.godown.findMany({ orderBy: { name: 'asc' } }),
      prisma.gC.findMany({
        where: stockWhere({ branch }),
        select: {
          id: true,
          gcNumber: true,
          date: true,
          godown: true,
          freightTotal: true,
          freightType: true,
          consignor: { select: { id: true, name: true, city: true, gstin: true } },
          consignee: { select: { id: true, name: true, city: true, gstin: true } },
          goods: { select: { articleCount: true, units: true, godown: true, description: true, weight: true } },
        },
        orderBy: { date: 'asc' },
      }),
      prisma.gC.findMany({
        where: stockWhere({ branch, state: 'draft' }),
        select: { godown: true, goods: { select: { articleCount: true, godown: true, weight: true } } },
      }),
      prisma.gC.findMany({
        where: periodWhere,
        select: {
          id: true,
          gcNumber: true,
          date: true,
          godown: true,
          gdmId: true,
          status: true,
          gdm: { select: { date: true, status: true } },
          consignor: { select: { id: true, name: true, city: true, gstin: true } },
          consignee: { select: { id: true, name: true, city: true, gstin: true } },
          goods: { select: { articleCount: true, units: true, godown: true, weight: true } },
        },
      }),
    ]);

    const nowMs = Date.now();
    const MS_PER_DAY = 24 * 60 * 60 * 1000;
    const calcDwellDays = (startDate, endDate) => {
      if (!startDate) return 0;
      const startMs = new Date(startDate).getTime();
      const endMs = endDate ? new Date(endDate).getTime() : nowMs;
      return Math.max(0, Math.floor((endMs - startMs) / MS_PER_DAY));
    };

    // Goods on a draft GDM are still in the godown, but are not free to load
    const liveGcs = freeGcs.filter((gc) => godownItems(gc).length > 0);
    const heldGcs = draftGcs.filter((gc) => godownItems(gc).length > 0);
    const draftPackages = heldGcs.reduce((sum, gc) => sum + sumItems(godownItems(gc)).articles, 0);

    // 1. LIVE BAY-BY-BAY FLOOR MAP & AGING BUCKETS
    const bayMap = {};
    godownMaster.forEach((g) => {
      const name = (g.name || '').trim();
      if (name) {
        bayMap[name] = {
          godown: name,
          totalGCs: 0,
          totalArticles: 0,
          cases: 0,
          cartons: 0,
          bundles: 0,
          totalWeight: 0,
          oldestDays: 0,
          _dwellSum: 0,
          _gcSet: new Set(),
          items: [],
        };
      }
    });

    const agingBuckets = [
      { key: '0-2', label: '0-2 Days (Fresh)', min: 0, max: 2, gcCount: 0, articles: 0, weight: 0, items: [] },
      { key: '3-5', label: '3-5 Days (Watch)', min: 3, max: 5, gcCount: 0, articles: 0, weight: 0, items: [] },
      { key: '6-10', label: '6-10 Days (Overdue)', min: 6, max: 10, gcCount: 0, articles: 0, weight: 0, items: [] },
      { key: '10+', label: '10+ Days (Critical)', min: 11, max: 999999, gcCount: 0, articles: 0, weight: 0, items: [] },
    ];

    let livePackages = 0;
    let liveWeight = 0;
    let liveDwellSum = 0;
    let oldestDwellDays = 0;
    let overdueCount = 0;

    liveGcs.forEach((gc) => {
      const dwellDays = calcDwellDays(gc.date, null);
      liveDwellSum += dwellDays;
      if (dwellDays > oldestDwellDays) oldestDwellDays = dwellDays;
      if (dwellDays > 7) overdueCount += 1;

      const items = godownItems(gc);

      let gcArts = 0;
      let gcWt = 0;
      const gcBays = new Set();

      items.forEach((item) => {
        const bay = ((item.godown || gc.godown || 'Unassigned') + '').trim() || 'Unassigned';
        const arts = item.articleCount || 0;
        const wt = item.weight || 0;
        const unitCat = classifyUnit(item.units);

        gcArts += arts;
        gcWt += wt;
        gcBays.add(bay);

        if (!bayMap[bay]) {
          bayMap[bay] = {
            godown: bay,
            totalGCs: 0,
            totalArticles: 0,
            cases: 0,
            cartons: 0,
            bundles: 0,
            totalWeight: 0,
            oldestDays: 0,
            _dwellSum: 0,
            _gcSet: new Set(),
            items: [],
          };
        }
        const b = bayMap[bay];
        if (!b._gcSet.has(gc.gcNumber)) {
          b._gcSet.add(gc.gcNumber);
          b.totalGCs = b._gcSet.size;
          b._dwellSum += dwellDays;
        }
        b.totalArticles += arts;
        b[unitCat] += arts;
        b.totalWeight += wt;
        if (dwellDays > b.oldestDays) b.oldestDays = dwellDays;
        b.items.push({
          gcId: gc.id,
          gcNumber: gc.gcNumber,
          date: gc.date,
          dwellDays,
          consignorName: gc.consignor?.name || '-',
          consigneeName: gc.consignee?.name || '-',
          destination: gc.consignee?.city || '-',
          articles: arts,
          units: item.units || '',
          description: item.description || '',
          weight: wt,
        });
      });

      livePackages += gcArts;
      liveWeight += gcWt;

      const bucket = agingBuckets.find((bk) => dwellDays >= bk.min && dwellDays <= bk.max) || agingBuckets[3];
      bucket.gcCount += 1;
      bucket.articles += gcArts;
      bucket.weight += gcWt;
      bucket.items.push({
        gcId: gc.id,
        gcNumber: gc.gcNumber,
        date: gc.date,
        dwellDays,
        godowns: Array.from(gcBays).join(', '),
        consignorName: gc.consignor?.name || '-',
        consigneeName: gc.consignee?.name || '-',
        destination: gc.consignee?.city || '-',
        articles: gcArts,
        weight: gcWt,
      });
    });

    const bays = Object.values(bayMap)
      .map(({ _gcSet, _dwellSum, ...rest }) => ({
        ...rest,
        avgDays: rest.totalGCs > 0 ? Number((_dwellSum / rest.totalGCs).toFixed(1)) : 0,
        items: rest.items.sort((a, b) => b.dwellDays - a.dwellDays),
      }))
      .sort((a, b) => b.totalArticles - a.totalArticles || a.godown.localeCompare(b.godown));

    agingBuckets.forEach((bk) => {
      bk.items.sort((a, b) => b.dwellDays - a.dwellDays);
    });

    // 2. ANNUAL CUSTOMER STORAGE PROFILE, 12-MONTH PEAK, WEEKDAY & BAY UTILIZATION
    // Indian FY month order: Apr (3) .. Mar (2)
    const fyMonthOrder = [3, 4, 5, 6, 7, 8, 9, 10, 11, 0, 1, 2];
    const monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    const monthlyMap = fyMonthOrder.map((mIdx) => ({
      monthIndex: mIdx,
      label: monthNames[mIdx],
      packages: 0,
      gcs: 0,
      _dwellSum: 0,
    }));

    const weekdayNames = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    const weekdayOrder = [1, 2, 3, 4, 5, 6, 0]; // Mon..Sun
    const weekdayMap = weekdayOrder.map((dIdx) => ({
      dayIndex: dIdx,
      day: weekdayNames[dIdx],
      packages: 0,
      gcs: 0,
    }));

    const customerMap = {};
    const yearBayMap = {};
    let yearTotalPackages = 0;

    periodGcs.forEach((gc) => {
      const dwellDays = calcDwellDays(gc.date, gc.gdm?.date || null);
      const effectiveDwell = Math.max(1, dwellDays);
      const items = gc.goods && gc.goods.length > 0
        ? gc.goods
        : [{ articleCount: 0, weight: 0, godown: gc.godown }];

      let gcArts = 0;
      let gcWt = 0;
      const bayCountsForGc = {};

      items.forEach((item) => {
        const arts = item.articleCount || 0;
        const wt = item.weight || 0;
        const bay = ((item.godown || gc.godown || 'Unassigned') + '').trim() || 'Unassigned';
        gcArts += arts;
        gcWt += wt;
        bayCountsForGc[bay] = (bayCountsForGc[bay] || 0) + arts;

        if (!yearBayMap[bay]) {
          yearBayMap[bay] = { godown: bay, packages: 0, _gcSet: new Set() };
        }
        yearBayMap[bay].packages += arts;
        yearBayMap[bay]._gcSet.add(gc.id);
      });

      yearTotalPackages += gcArts;

      // Monthly & Weekday
      if (gc.date) {
        const dt = new Date(gc.date);
        const mPos = fyMonthOrder.indexOf(dt.getMonth());
        if (mPos >= 0) {
          monthlyMap[mPos].packages += gcArts;
          monthlyMap[mPos].gcs += 1;
          monthlyMap[mPos]._dwellSum += dwellDays;
        }
        const wPos = weekdayOrder.indexOf(dt.getDay());
        if (wPos >= 0) {
          weekdayMap[wPos].packages += gcArts;
          weekdayMap[wPos].gcs += 1;
        }
      }

      // Customer Storage Aggregation
      const party = partyType === 'consignee' ? gc.consignee : gc.consignor;
      const partyKey = party?.id ? `${party.id}` : (party?.name || 'Unknown');
      if (!customerMap[partyKey]) {
        customerMap[partyKey] = {
          name: party?.name || 'Unknown',
          city: party?.city || '-',
          gstin: party?.gstin || 'URP',
          totalGcs: 0,
          totalPackages: 0,
          totalWeight: 0,
          livePackages: 0,
          draftPackages: 0,
          packageDays: 0,
          maxDwellDays: 0,
          _dwellSum: 0,
          _bayFreq: {},
          monthlyPackages: new Array(12).fill(0),
        };
      }
      const c = customerMap[partyKey];
      c.totalGcs += 1;
      c.totalPackages += gcArts;
      c.totalWeight += gcWt;
      const state = stockState(gc);
      if (state) c[state === 'draft' ? 'draftPackages' : 'livePackages'] += sumItems(godownItems(gc)).articles;
      c.packageDays += gcArts * effectiveDwell;
      c._dwellSum += dwellDays;
      if (dwellDays > c.maxDwellDays) c.maxDwellDays = dwellDays;
      Object.entries(bayCountsForGc).forEach(([bay, cnt]) => {
        c._bayFreq[bay] = (c._bayFreq[bay] || 0) + cnt;
      });
      if (gc.date) {
        const mPos = fyMonthOrder.indexOf(new Date(gc.date).getMonth());
        if (mPos >= 0) c.monthlyPackages[mPos] += gcArts;
      }
    });

    // Finalize monthly trend with peak detection
    let peakMonthLabel = '-';
    let peakMonthPackages = 0;
    monthlyMap.forEach((m) => {
      if (m.packages > peakMonthPackages) {
        peakMonthPackages = m.packages;
        peakMonthLabel = m.label;
      }
    });
    const monthlyTrend = monthlyMap.map(({ _dwellSum, ...m }) => ({
      ...m,
      avgDwellDays: m.gcs > 0 ? Number((_dwellSum / m.gcs).toFixed(1)) : 0,
      isPeak: peakMonthPackages > 0 && m.packages === peakMonthPackages,
    }));

    const customers = Object.values(customerMap)
      .map(({ _dwellSum, _bayFreq, ...c }) => {
        const topBays = Object.entries(_bayFreq)
          .sort((a, b) => b[1] - a[1])
          .slice(0, 3)
          .map(([bay]) => bay);
        return {
          ...c,
          avgDwellDays: c.totalGcs > 0 ? Number((_dwellSum / c.totalGcs).toFixed(1)) : 0,
          topBays,
        };
      })
      .sort((a, b) => b.totalPackages - a.totalPackages);

    const bayUtilization = Object.values(yearBayMap)
      .map(({ _gcSet, ...b }) => ({
        godown: b.godown,
        packages: b.packages,
        gcs: _gcSet.size,
        sharePct: yearTotalPackages > 0 ? Number(((b.packages / yearTotalPackages) * 100).toFixed(1)) : 0,
      }))
      .sort((a, b) => b.packages - a.packages);

    res.json({
      fy,
      partyType,
      summary: {
        livePackages,
        liveWeight: Number(liveWeight.toFixed(1)),
        liveGcs: liveGcs.length,
        draftPackages,
        draftGcs: heldGcs.length,
        activeBays: bays.filter((b) => b.totalArticles > 0).length,
        avgLiveDwellDays: liveGcs.length > 0 ? Number((liveDwellSum / liveGcs.length).toFixed(1)) : 0,
        oldestDwellDays,
        overdueCount,
        yearTotalPackages,
        yearTotalGcs: periodGcs.length,
        peakMonthLabel,
        peakMonthPackages,
      },
      bays,
      agingBuckets,
      customers,
      monthlyTrend,
      weekdayTrend: weekdayMap,
      bayUtilization,
    });
  } catch (error) {
    console.error('[Warehouse Intelligence Error]:', error);
    res.status(500).json({ error: 'Failed to load warehouse intelligence', details: error.message });
  }
});

module.exports = router;
