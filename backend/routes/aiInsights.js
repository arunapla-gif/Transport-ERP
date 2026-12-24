const express = require('express');
const fs = require('fs');
const path = require('path');
const { GoogleGenerativeAI } = require('@google/generative-ai');
const systemRoutes = require('./system');
const { gdmLorryCost } = require('../utils/tripCost');

module.exports = function createAiInsightsRouter(prisma, connectedDevices = new Map()) {
  const router = express.Router();

  async function buildMergedDeviceList() {
    const fourteenDaysAgo = new Date(Date.now() - 14 * 24 * 60 * 60 * 1000);
    const [persistedLogs, renameLogs, platformBuilds] = await Promise.all([
      prisma.auditLog.findMany({
        where: { action: 'DEVICE_SEEN', createdAt: { gte: fourteenDaysAgo } },
        orderBy: { createdAt: 'desc' },
        take: 300,
      }).catch(() => []),
      prisma.auditLog.findMany({
        where: { action: 'DEVICE_RENAME' },
        orderBy: { createdAt: 'desc' },
        take: 100,
      }).catch(() => []),
      typeof systemRoutes.getLatestPlatformBuilds === 'function'
        ? systemRoutes.getLatestPlatformBuilds()
        : Promise.resolve({ Web: 121, Android: 121, Windows: 121, macOS: 121 }),
    ]);

    const nicknameMap = new Map();
    for (const r of renameLogs) {
      const devId = String(r.entityId || '').trim();
      if (!devId || nicknameMap.has(devId)) continue;
      nicknameMap.set(devId, String(r.details || '').trim());
    }

    const merged = new Map();
    // 1. Seed from DB (newest first, keep first/latest per deviceId)
    for (const row of persistedLogs) {
      const devId = String(row.entityId || '').trim();
      if (!devId || merged.has(devId)) continue;
      let meta = {};
      try { meta = JSON.parse(row.details || '{}'); } catch (_) {}
      merged.set(devId, {
        deviceId: devId,
        userId: meta.userId || null,
        username: row.username || 'Operator',
        role: row.userRole || 'worker',
        branch: row.userBranch || 'MAIN',
        platform: meta.platform || 'Web',
        model: meta.model || '',
        os: meta.os || '',
        ip: meta.ip || '',
        version: meta.version || 'Legacy',
        buildNumber: parseInt(meta.buildNumber, 10) || 0,
        lastSeen: row.createdAt.toISOString(),
      });
    }
    // 2. Overlay live in-memory heartbeats (always freshest!)
    for (const [devId, live] of connectedDevices.entries()) {
      merged.set(devId, live);
    }

    const nowMs = Date.now();
    return [...merged.values()]
      .map((d) => {
        const platLatest = platformBuilds[d.platform] || platformBuilds.Web || 121;
        const minutesAgo = Math.max(0, Math.round((nowMs - new Date(d.lastSeen).getTime()) / 60000));
        const status = minutesAgo <= 15 ? 'ONLINE' : (minutesAgo <= 1440 ? 'TODAY' : 'INACTIVE');
        return {
          ...d,
          nickname: nicknameMap.get(d.deviceId) || '',
          latestBuildNumber: platLatest,
          buildsBehind: d.buildNumber > 0 ? Math.max(0, platLatest - d.buildNumber) : null,
          isUpToDate: d.buildNumber >= platLatest,
          minutesAgo,
          status,
        };
      })
      .sort((a, b) => new Date(b.lastSeen) - new Date(a.lastSeen));
  }

  // Admin-only guard (or valid x-backup-key for automated 9 PM Daily Owner Pulse email)
  router.use((req, res, next) => {
    const backupKey = (process.env.BACKUP_SECRET_KEY || '').trim();
    const headerKey = String(req.headers['x-backup-key'] || '').trim();
    if (req.path === '/daily-pulse' && backupKey && headerKey === backupKey) {
      return next();
    }
    const role = String(req.user?.role || '').toLowerCase();
    if (role !== 'admin') {
      return res.status(403).json({ error: 'Admin access required for AI Insights & Audit.' });
    }
    next();
  });

  function countCases(gc) {
    if (Array.isArray(gc.goods) && gc.goods.length > 0) {
      return gc.goods.reduce((s, g) => s + (parseInt(g.articleCount, 10) || 0), 0);
    }
    return 0;
  }

  async function computeLiveAnalytics(days = 7, fromDateRaw = null, toDateRaw = null) {
    const safeDays = Math.min(Math.max(parseInt(days, 10) || 7, 1), 366);
    const now = new Date();
    const parsedFrom = fromDateRaw ? new Date(`${String(fromDateRaw).slice(0, 10)}T00:00:00.000Z`) : null;
    const parsedTo = toDateRaw ? new Date(`${String(toDateRaw).slice(0, 10)}T23:59:59.999Z`) : null;
    const hasCustomRange = parsedFrom && !Number.isNaN(parsedFrom.getTime());
    const since = hasCustomRange ? parsedFrom : new Date(now.getTime() - safeDays * 24 * 60 * 60 * 1000);
    const dateWhere = (hasCustomRange && parsedTo && !Number.isNaN(parsedTo.getTime()))
      ? { gte: parsedFrom, lte: parsedTo }
      : { gte: since };
    const churnPriorStart = new Date(now.getTime() - 60 * 24 * 60 * 60 * 1000);
    const churnRecentCutoff = new Date(now.getTime() - 14 * 24 * 60 * 60 * 1000);
    const stuckCutoff = new Date(now.getTime() - 3 * 24 * 60 * 60 * 1000);

    const [gcs, gdms, cashTxns, auditLogs, stuckGcs, churnWindowGcs] = await Promise.all([
      prisma.gC.findMany({
        where: { date: dateWhere },
        orderBy: { date: 'desc' },
        take: hasCustomRange ? 5000 : 1500,
        include: {
          consignor: { select: { id: true, name: true, city: true, gstin: true } },
          consignee: { select: { id: true, name: true, city: true, gstin: true } },
          goods: { select: { articleCount: true, units: true } },
          gdm: { select: { id: true, gdmNumber: true } },
        },
      }),
      prisma.gDM.findMany({
        where: { date: dateWhere },
        orderBy: { date: 'desc' },
        take: hasCustomRange ? 1500 : 400,
        include: {
          vehicle: { select: { vehicleNumber: true } },
          trip: {
            select: {
              lorryHire: true,
              advancePaid: true,
              commissionAmount: true,
              loadingCharge: true,
              gdms: { select: { id: true, gcs: { select: { freightTotal: true } } } },
            },
          },
          gcs: {
            select: {
              id: true,
              gcNumber: true,
              ewbNumber: true,
              freightTotal: true,
              consignee: { select: { city: true } },
              goods: { select: { articleCount: true } },
            },
          },
        },
      }),
      prisma.dailyTransaction.findMany({
        where: { date: dateWhere },
        orderBy: { date: 'desc' },
        take: hasCustomRange ? 2500 : 800,
      }),
      prisma.auditLog.findMany({
        where: { createdAt: dateWhere },
        orderBy: { createdAt: 'desc' },
        take: 1500,
      }),
      prisma.gC.findMany({
        where: {
          gdmId: null,
          status: { in: ['Created', 'In Godown'] },
          date: { lte: stuckCutoff },
        },
        take: 400,
        select: {
          id: true,
          gcNumber: true,
          date: true,
          godown: true,
          consignee: { select: { name: true, city: true } },
          goods: { select: { articleCount: true } },
        },
      }),
      prisma.gC.findMany({
        where: { date: { gte: churnPriorStart } },
        take: 3000,
        select: {
          date: true,
          consignorId: true,
          consignor: { select: { name: true, city: true } },
          goods: { select: { articleCount: true } },
        },
      }),
    ]);

    // ─── 1. OPERATOR AUDIT METRICS ──────────────────────────────────────────
    const unpricedToPayGcs = [];
    const retailAsRegularGcs = [];
    let ewbCount = 0;

    let totalFreight = 0;
    let apFreight = 0;
    let bellFreight = 0;
    let retFreight = 0;
    let totalCases = 0;

    const cityRates = new Map(); // city -> [{ gcNumber, cases, freight, ratePerCase, consignee }]
    const consignorStats = new Map(); // id -> { name, city, gcs, cases, freight }

    for (const gc of gcs) {
      const cases = countCases(gc);
      const freight = parseFloat(gc.freightTotal || 0);
      const gcNo = String(gc.gcNumber || '').toUpperCase();
      const hasEwb = Boolean(gc.ewbNumber && String(gc.ewbNumber).trim().length >= 8);
      if (hasEwb) ewbCount++;

      totalFreight += freight;
      totalCases += cases;
      if (gcNo.startsWith('RET-')) retFreight += freight;
      else if (gcNo.startsWith('BELL-')) bellFreight += freight;
      else apFreight += freight;

      // Unpriced To-Pay check
      if (String(gc.freightType || '').toLowerCase() === 'to pay' && freight <= 0) {
        unpricedToPayGcs.push({
          gcNumber: gc.gcNumber,
          date: gc.date,
          consignee: gc.consignee?.name || '-',
          city: gc.consignee?.city || '-',
          cases,
          gdmNumber: gc.gdm?.gdmNumber || null,
          status: gc.status,
        });
      }

      // Likely Retail saved as Regular check
      const cneeGstin = String(gc.consignee?.gstin || '').trim();
      const isOfficeGodown = String(gc.godown || '').trim().toUpperCase() === 'OFFICE';
      const invVal = parseFloat(gc.invoiceValue || 0);
      if (
        String(gc.type || 'Regular') === 'Regular' &&
        !gcNo.startsWith('RET-') &&
        !hasEwb &&
        !cneeGstin &&
        (isOfficeGodown || (cases > 0 && cases <= 3 && invVal > 0 && invVal <= 10000))
      ) {
        retailAsRegularGcs.push({
          gcNumber: gc.gcNumber,
          date: gc.date,
          consignee: gc.consignee?.name || '-',
          city: gc.consignee?.city || '-',
          cases,
          invoiceValue: invVal,
          godown: gc.godown || '-',
          freightType: gc.freightType || '-',
          freightTotal: freight,
        });
      }

      // City rate tracking (for rate leakage detection)
      const destCity = String(gc.consignee?.city || '').trim().toUpperCase();
      if (destCity && cases > 0 && freight > 0) {
        if (!cityRates.has(destCity)) cityRates.set(destCity, []);
        cityRates.get(destCity).push({
          gcNumber: gc.gcNumber,
          cases,
          freight,
          ratePerCase: freight / cases,
          consignee: gc.consignee?.name || '-',
        });
      }

      // Consignor leaderboard
      if (gc.consignorId) {
        const cur = consignorStats.get(gc.consignorId) || {
          name: gc.consignor?.name || 'Unknown',
          city: gc.consignor?.city || '',
          gcs: 0,
          cases: 0,
          freight: 0,
        };
        cur.gcs++;
        cur.cases += cases;
        cur.freight += freight;
        consignorStats.set(gc.consignorId, cur);
      }
    }

    // Missing CEWB GDMs
    const missingCewbGdms = [];
    const routeMap = new Map();

    for (const gdm of gdms) {
      const ewbGcsInGdm = (gdm.gcs || []).filter((x) => x.ewbNumber && String(x.ewbNumber).trim().length >= 8);
      if (ewbGcsInGdm.length > 0 && (!gdm.cewbNumber || !String(gdm.cewbNumber).trim())) {
        missingCewbGdms.push({
          gdmNumber: gdm.gdmNumber,
          date: gdm.date,
          vehicle: gdm.vehicle?.vehicleNumber || '-',
          ewbCount: ewbGcsInGdm.length,
          destination: gdm.destination || gdm.deliveryAt || 'Blank',
        });
      }

      // Route profitability aggregation
      const cityCounts = new Map();
      let gdmFreight = 0;
      let gdmCases = 0;
      for (const g of gdm.gcs || []) {
        gdmFreight += parseFloat(g.freightTotal || 0);
        gdmCases += (g.goods || []).reduce((s, it) => s + (parseInt(it.articleCount, 10) || 0), 0);
        const c = String(g.consignee?.city || '').trim().toUpperCase();
        if (c) cityCounts.set(c, (cityCounts.get(c) || 0) + 1);
      }
      let routeLabel = String(gdm.destination || gdm.deliveryAt || '').trim().toUpperCase();
      if (!routeLabel || routeLabel === 'AS PER BILLS') {
        const topCity = [...cityCounts.entries()].sort((a, b) => b[1] - a[1])[0];
        routeLabel = topCity ? topCity[0] : 'MIXED ROUTE';
      }
      const lorryCost = gdmLorryCost(gdm);

      const rEntry = routeMap.get(routeLabel) || {
        route: routeLabel,
        trucks: 0,
        cases: 0,
        freight: 0,
        lorryCost: 0,
      };
      rEntry.trucks++;
      rEntry.cases += gdmCases;
      rEntry.freight += gdmFreight;
      rEntry.lorryCost += lorryCost;
      routeMap.set(routeLabel, rEntry);
    }

    const routeProfitability = [...routeMap.values()]
      .map((r) => {
        const lorryCost = Math.round(r.lorryCost * 100) / 100;
        const netMargin = Math.round((r.freight - lorryCost) * 100) / 100;
        const marginPct = r.freight > 0 ? Math.round((netMargin / r.freight) * 100) : 0;
        return { ...r, lorryCost, netMargin, marginPct };
      })
      .sort((a, b) => b.freight - a.freight)
      .slice(0, 8);

    // Rate leakage detection (>25% below city average where city has >= 3 priced GCs)
    const rateLeakages = [];
    for (const [city, list] of cityRates.entries()) {
      if (list.length < 3) continue;
      const avg = list.reduce((s, x) => s + x.ratePerCase, 0) / list.length;
      if (avg < 30) continue;
      const lowOnes = list.filter((x) => x.ratePerCase < avg * 0.75);
      if (lowOnes.length > 0) {
        const lostEst = lowOnes.reduce((s, x) => s + Math.max(0, (avg - x.ratePerCase) * x.cases), 0);
        rateLeakages.push({
          city,
          avgRate: Math.round(avg),
          lowCount: lowOnes.length,
          lowestRate: Math.round(Math.min(...lowOnes.map((x) => x.ratePerCase))),
          lostEst: Math.round(lostEst),
          sampleGcs: lowOnes.slice(0, 3).map((x) => x.gcNumber),
        });
      }
    }
    rateLeakages.sort((a, b) => b.lostEst - a.lostEst);

    // Stuck Godown Stock (> 3 days)
    const stuckByGodown = new Map();
    let totalStuckCases = 0;
    for (const g of stuckGcs) {
      const c = countCases(g);
      totalStuckCases += c;
      const gd = String(g.godown || 'UNASSIGNED').trim().toUpperCase();
      const cur = stuckByGodown.get(gd) || { godown: gd, gcs: 0, cases: 0 };
      cur.gcs++;
      cur.cases += c;
      stuckByGodown.set(gd, cur);
    }

    // Silent Churn Consignors (active 14–60 days ago with >= 15 cases, 0 in last 14 days)
    const priorCases = new Map();
    const recentActive = new Set();
    for (const g of churnWindowGcs) {
      if (!g.consignorId) continue;
      if (new Date(g.date) >= churnRecentCutoff) {
        recentActive.add(g.consignorId);
      } else {
        const cur = priorCases.get(g.consignorId) || {
          name: g.consignor?.name || 'Unknown',
          city: g.consignor?.city || '',
          cases: 0,
          gcs: 0,
        };
        cur.cases += countCases(g);
        cur.gcs++;
        priorCases.set(g.consignorId, cur);
      }
    }
    const silentChurnConsignors = [...priorCases.entries()]
      .filter(([id, stats]) => !recentActive.has(id) && stats.cases >= 15)
      .map(([, stats]) => stats)
      .sort((a, b) => b.cases - a.cases)
      .slice(0, 6);

    // Cashbook summary
    let cashInflow = 0;
    let cashOutflow = 0;
    const expenseByCat = new Map();
    for (const tx of cashTxns) {
      const amt = parseFloat(tx.amount || 0);
      if (String(tx.type || '').toUpperCase() === 'INCOME') {
        cashInflow += amt;
      } else {
        cashOutflow += amt;
        const cat = tx.category || 'Other Expense';
        expenseByCat.set(cat, (expenseByCat.get(cat) || 0) + amt);
      }
    }
    const topExpenses = [...expenseByCat.entries()]
      .map(([category, amount]) => ({ category, amount }))
      .sort((a, b) => b.amount - a.amount)
      .slice(0, 5);

    // Operator AuditLogs & Per-Operator Scorecards
    const opMap = new Map();
    const redFlagLogs = [];
    for (const log of auditLogs) {
      const act = String(log.action || '').toUpperCase();
      if (act === 'DEVICE_SEEN') continue;
      const user = (log.username || log.userRole || 'System').trim();
      if (user === 'System') continue;
      const entry = opMap.get(user) || {
        username: user,
        role: log.userRole || 'worker',
        branch: log.userBranch || 'MAIN',
        creates: 0,
        updates: 0,
        deletes: 0,
        freightReduced: 0,
        ewbBlocked: 0,
      };
      if (act === 'CREATE') entry.creates++;
      else if (act === 'UPDATE' || act === 'FREIGHT_UPDATED') entry.updates++;
      else if (act === 'DELETE') entry.deletes++;
      else if (act === 'FREIGHT_REDUCED') entry.freightReduced++;
      else if (act === 'BLOCKED_EWB_MISMATCH') entry.ewbBlocked++;
      opMap.set(user, entry);

      if (
        act === 'FREIGHT_REDUCED' ||
        act === 'BLOCKED_EWB_MISMATCH' ||
        (act === 'DELETE' && ['DAILY-TRANSACTIONS', 'GCS', 'GDMS'].includes(String(log.entity || '').toUpperCase()))
      ) {
        redFlagLogs.push({
          action: act,
          entity: log.entity,
          entityId: log.entityId,
          username: user,
          details: log.details || '',
          createdAt: log.createdAt,
        });
      }
    }

    const operatorScorecards = [...opMap.values()]
      .map((op) => {
        const penalty = op.freightReduced * 8 + op.ewbBlocked * 5 + op.deletes * 6;
        const score = Math.max(40, Math.min(100, 100 - penalty));
        return { ...op, score };
      })
      .sort((a, b) => (b.creates + b.updates) - (a.creates + a.updates));

    // Overall Discipline Score (0–100)
    const gcTotal = gcs.length;
    const ewbFetchRate = gcTotal > 0 ? Math.round((ewbCount / gcTotal) * 100) : 0;
    const unpricedPenalty = Math.min(25, unpricedToPayGcs.length * 3);
    const retailPenalty = Math.min(15, retailAsRegularGcs.length * 3);
    const cewbPenalty = Math.min(20, missingCewbGdms.length * 5);
    const redLogPenalty = Math.min(20, redFlagLogs.length * 4);
    const disciplineScore = Math.max(30, 100 - unpricedPenalty - retailPenalty - cewbPenalty - redLogPenalty);

    return {
      days: safeDays,
      generatedAt: now.toISOString(),
      audit: {
        disciplineScore,
        gcCount: gcTotal,
        ewbCount,
        ewbFetchRate,
        unpricedCount: unpricedToPayGcs.length,
        unpricedToPayGcs: unpricedToPayGcs.slice(0, 15),
        retailAsRegularCount: retailAsRegularGcs.length,
        retailAsRegularGcs: retailAsRegularGcs.slice(0, 10),
        missingCewbCount: missingCewbGdms.length,
        missingCewbGdms: missingCewbGdms.slice(0, 10),
        redFlagLogCount: redFlagLogs.length,
        redFlagLogs: redFlagLogs.slice(0, 12),
        operatorScorecards: operatorScorecards.slice(0, 10),
      },
      bi: {
        totalFreight: Math.round(totalFreight),
        apFreight: Math.round(apFreight),
        bellFreight: Math.round(bellFreight),
        retFreight: Math.round(retFreight),
        totalCases,
        gcCount: gcTotal,
        gdmCount: gdms.length,
        cashInflow: Math.round(cashInflow),
        cashOutflow: Math.round(cashOutflow),
        cashNet: Math.round(cashInflow - cashOutflow),
        topExpenses,
        routeProfitability,
        rateLeakages: rateLeakages.slice(0, 5),
        stuckGodownCases: totalStuckCases,
        stuckGodownGcs: stuckGcs.length,
        stuckByGodown: [...stuckByGodown.values()].sort((a, b) => b.cases - a.cases),
        topConsignors: [...consignorStats.values()].sort((a, b) => b.cases - a.cases).slice(0, 8),
        silentChurnConsignors,
      },
    };
  }

  // GET /api/ai-insights/summary?days=7&fromDate=...&toDate=...
  router.get('/summary', async (req, res) => {
    try {
      const days = parseInt(req.query.days, 10) || 7;
      const analytics = await computeLiveAnalytics(days, req.query.fromDate, req.query.toDate);

      // Build deterministic fallback summary first
      const parts = [];
      if (analytics.audit.unpricedCount > 0) {
        parts.push(`${analytics.audit.unpricedCount} To-Pay GCs still have ₹0 freight entered`);
      }
      if (analytics.audit.missingCewbCount > 0) {
        parts.push(`${analytics.audit.missingCewbCount} dispatched GDMs with EWBs are missing a CEWB`);
      }
      if (analytics.audit.retailAsRegularCount > 0) {
        parts.push(`${analytics.audit.retailAsRegularCount} likely Retail parcels were saved under Regular type`);
      }
      if (analytics.audit.redFlagLogCount > 0) {
        parts.push(`${analytics.audit.redFlagLogCount} sensitive audit alerts (freight drops, voids, or EWB mismatches) were logged`);
      }
      let coachingSummary = parts.length > 0
        ? `In the last ${analytics.days} days (${analytics.audit.gcCount} GCs, ₹${analytics.bi.totalFreight.toLocaleString('en-IN')} freight): ${parts.join('; ')}.`
        : `Great discipline over the last ${analytics.days} days across ${analytics.audit.gcCount} GCs (₹${analytics.bi.totalFreight.toLocaleString('en-IN')} freight) — zero critical audit red flags detected!`;

      // Optional Gemini Flash polish (non-blocking 4s timeout)
      if (process.env.GEMINI_API_KEY && req.query.ai !== '0') {
        try {
          const genAI = new GoogleGenerativeAI(process.env.GEMINI_API_KEY);
          const model = genAI.getGenerativeModel({ model: 'gemini-2.5-flash' });
          const prompt = `You are the Chief Operations & BI Analyst for A.P. Lorry Agencies & The Bell Lorry Agencies (Sivakasi fireworks transport ERP).
Write a crisp 2-3 sentence Owner Coaching & Profit Brief based ONLY on these live ${analytics.days}-day metrics (use ₹ symbol, cite exact numbers, no markdown headings):
${JSON.stringify({
  disciplineScore: analytics.audit.disciplineScore,
  gcCount: analytics.audit.gcCount,
  ewbFetchRate: analytics.audit.ewbFetchRate,
  unpricedCount: analytics.audit.unpricedCount,
  sampleUnpriced: analytics.audit.unpricedToPayGcs.slice(0, 3).map(x => x.gcNumber),
  retailAsRegularCount: analytics.audit.retailAsRegularCount,
  missingCewbCount: analytics.audit.missingCewbCount,
  redFlagLogCount: analytics.audit.redFlagLogCount,
  totalFreight: analytics.bi.totalFreight,
  stuckGodownCases: analytics.bi.stuckGodownCases,
  topRoute: analytics.bi.routeProfitability[0] || null,
  churnCount: analytics.bi.silentChurnConsignors.length,
})}`;
          const aiRes = await Promise.race([
            model.generateContent(prompt),
            new Promise((_, reject) => setTimeout(() => reject(new Error('timeout')), 4500)),
          ]);
          const txt = aiRes?.response?.text?.()?.trim();
          if (txt && txt.length > 20) coachingSummary = txt;
        } catch (_) {
          // Keep instant deterministic fallback
        }
      }

      const devices = await buildMergedDeviceList();

      res.json({ ...analytics, coachingSummary, devices });
    } catch (error) {
      console.error('[AI Insights] Summary error:', error);
      res.status(500).json({ error: error.message || 'Failed to compute AI Insights' });
    }
  });

  // POST /api/ai-insights/ask
  router.post('/ask', async (req, res) => {
    try {
      const question = String(req.body?.question || '').trim();
      const days = parseInt(req.body?.days, 10) || 30;
      if (!question) {
        return res.status(400).json({ error: 'Please enter a question.' });
      }
      if (!process.env.GEMINI_API_KEY) {
        return res.status(500).json({ error: 'GEMINI_API_KEY is not configured on the server.' });
      }

      const analytics = await computeLiveAnalytics(days);

      // Smart targeted lookup if question mentions a GC/GDM number (e.g., AP-5018, BELL-1002, RET-101)
      let targetedData = null;
      const codeMatch = question.toUpperCase().match(/\b(AP|BELL|RET)[-\s]?(\d{3,6})\b/);
      if (codeMatch) {
        const normCode = `${codeMatch[1]}-${codeMatch[2]}`;
        const [matchedGc, matchedGdm] = await Promise.all([
          prisma.gC.findFirst({
            where: { gcNumber: { equals: normCode, mode: 'insensitive' } },
            include: {
              consignor: { select: { name: true, city: true, gstin: true } },
              consignee: { select: { name: true, city: true, gstin: true } },
              goods: { select: { articleCount: true, units: true, description: true } },
              gdm: { select: { gdmNumber: true, status: true, cewbNumber: true, driverName: true } },
            },
          }),
          prisma.gDM.findFirst({
            where: { gdmNumber: { equals: normCode, mode: 'insensitive' } },
            include: {
              vehicle: { select: { vehicleNumber: true } },
              gcs: { select: { gcNumber: true, freightTotal: true, freightType: true, ewbNumber: true } },
            },
          }),
        ]);
        targetedData = { searchedCode: normCode, matchedGc, matchedGdm };
      }

      const genAI = new GoogleGenerativeAI(process.env.GEMINI_API_KEY);
      const model = genAI.getGenerativeModel({ model: 'gemini-2.5-flash' });

      const systemPrompt = `You are "Ask My ERP", the read-only AI Operations & Business Intelligence Analyst for A.P. Lorry Agencies (AP) & The Bell Lorry Agencies (BELL), Sivakasi.
Rules:
1. Answer ONLY using the live database snapshot provided below. Never invent GC numbers, party names, or amounts.
2. Be crisp, structured (short bullet points), and highlight exact GC/GDM numbers and ₹ amounts.
3. Understand both English and Tanglish (Tamil written in English).
4. If the requested record isn't in the snapshot, say so clearly and suggest expanding the date range (7D/30D/90D) or specifying the exact GC/GDM number.

LIVE ERP SNAPSHOT (Last ${analytics.days} Days):
${JSON.stringify({
  audit: {
    disciplineScore: analytics.audit.disciplineScore,
    gcCount: analytics.audit.gcCount,
    ewbFetchRate: analytics.audit.ewbFetchRate,
    unpricedToPayGcs: analytics.audit.unpricedToPayGcs,
    retailAsRegularGcs: analytics.audit.retailAsRegularGcs,
    missingCewbGdms: analytics.audit.missingCewbGdms,
    redFlagLogs: analytics.audit.redFlagLogs,
    operatorScorecards: analytics.audit.operatorScorecards,
  },
  bi: analytics.bi,
  targetedLookup: targetedData,
})}

OWNER QUESTION: ${question}`;

      const result = await model.generateContent(systemPrompt);
      const answer = result?.response?.text?.()?.trim() || 'Could not generate an answer right now.';
      res.json({ answer, days: analytics.days });
    } catch (error) {
      console.error('[AI Insights] Ask error:', error);
      res.status(500).json({ error: error.message || 'AI query failed' });
    }
  });

  // GET /api/ai-insights/daily-pulse (Formatted plain-text Owner 9 PM IST Email Digest)
  router.get('/daily-pulse', async (req, res) => {
    try {
      const a = await computeLiveAnalytics(1);
      const w = await computeLiveAnalytics(7);
      const lines = [
        `AP.BELL ERP — 9:00 PM Daily Owner Pulse`,
        `==================================================`,
        `TODAY'S OPERATIONS (Last 24h):`,
        `• GCs Booked: ${a.bi.gcCount} (${a.bi.totalCases} cases)`,
        `• Freight Total: ₹${a.bi.totalFreight.toLocaleString('en-IN')} (AP: ₹${a.bi.apFreight.toLocaleString('en-IN')} | BELL: ₹${a.bi.bellFreight.toLocaleString('en-IN')} | RET: ₹${a.bi.retFreight.toLocaleString('en-IN')})`,
        `• GDMs Dispatched: ${a.bi.gdmCount}`,
        `• Daily Cashbook: In ₹${a.bi.cashInflow.toLocaleString('en-IN')} | Out ₹${a.bi.cashOutflow.toLocaleString('en-IN')} | Net ₹${a.bi.cashNet.toLocaleString('en-IN')}`,
        ``,
        `OPERATOR AUDIT & RED FLAGS (Today):`,
        `• Discipline Score: ${a.audit.disciplineScore} / 100 (EWB Auto-Fetch: ${a.audit.ewbFetchRate}%)`,
        `• Unpriced ₹0 To-Pay GCs: ${a.audit.unpricedCount}${a.audit.unpricedToPayGcs.length ? ' (' + a.audit.unpricedToPayGcs.slice(0, 5).map(x => x.gcNumber).join(', ') + ')' : ''}`,
        `• Dispatched GDMs Missing CEWB: ${a.audit.missingCewbCount}${a.audit.missingCewbGdms.length ? ' (' + a.audit.missingCewbGdms.slice(0, 4).map(x => x.gdmNumber).join(', ') + ')' : ''}`,
        `• Retail Saved as Regular: ${a.audit.retailAsRegularCount}`,
        `• Sensitive Audit Alerts (Freight Drops / Voids / EWB Blocks): ${a.audit.redFlagLogCount}`,
        ``,
        `7-DAY BUSINESS PULSE:`,
        `• 7-Day Freight: ₹${w.bi.totalFreight.toLocaleString('en-IN')} across ${w.bi.gcCount} GCs (${w.bi.totalCases} cases)`,
        `• Stuck Godown Stock (>3 days): ${w.bi.stuckGodownCases} cases (${w.bi.stuckGodownGcs} GCs)`,
        `• Silent Churn Consignors (0 bookings in 14d): ${w.bi.silentChurnConsignors.length}${w.bi.silentChurnConsignors.length ? ' (' + w.bi.silentChurnConsignors.slice(0, 3).map(x => x.name).join(', ') + ')' : ''}`,
        ``,
        `Open Admin > AI Insights & Audit in AP.BELL ERP for full details & Ask My ERP.`,
      ];
      res.type('text/plain').send(lines.join('\n'));
    } catch (err) {
      console.error('[AI Insights] Daily pulse error:', err);
      res.status(500).type('text/plain').send(`Failed to generate daily pulse: ${err.message}`);
    }
  });

  // POST /api/ai-insights/revoke-device (Admin Remote Force-Logout for a user/device)
  router.post('/revoke-device', async (req, res) => {
    try {
      const username = String(req.body?.username || '').trim();
      const deviceId = String(req.body?.deviceId || '').trim();
      if (!username) {
        return res.status(400).json({ error: 'username is required' });
      }
      const user = await prisma.user.findUnique({ where: { username } });
      let deletedSessions = 0;
      if (user) {
        const del = await prisma.session.deleteMany({ where: { userId: user.id } });
        deletedSessions = del.count;
      }
      if (deviceId) connectedDevices.delete(deviceId);
      await prisma.auditLog.create({
        data: {
          username: req.user?.username || 'Admin',
          userRole: req.user?.role || 'admin',
          userBranch: req.user?.branch || 'ALL',
          action: 'DEVICE_FORCE_LOGOUT',
          entity: 'AUTH',
          entityId: deviceId || username,
          details: `Remote force-logout triggered for ${username} (${deletedSessions} active session(s) revoked)`,
        },
      }).catch(() => {});
      res.json({ ok: true, username, deletedSessions });
    } catch (err) {
      console.error('[AI Insights] Revoke device error:', err);
      res.status(500).json({ error: err.message || 'Failed to revoke device session' });
    }
  });

  // GET /api/ai-insights/devices (Lightweight Connected Devices endpoint for Admin Controls)
  router.get('/devices', async (req, res) => {
    try {
      const devices = await buildMergedDeviceList();
      res.json({ devices });
    } catch (err) {
      console.error('[AI Insights] Devices error:', err);
      res.status(500).json({ error: err.message || 'Failed to fetch connected devices' });
    }
  });

  // POST /api/ai-insights/rename-device (Admin-only custom nickname for any device)
  router.post('/rename-device', async (req, res) => {
    try {
      const deviceId = String(req.body?.deviceId || '').trim().slice(0, 60);
      const nickname = String(req.body?.nickname || '').trim().slice(0, 40);
      if (!deviceId || !nickname) {
        return res.status(400).json({ error: 'deviceId and nickname are required' });
      }
      await prisma.auditLog.create({
        data: {
          username: req.user?.username || 'Admin',
          userRole: req.user?.role || 'admin',
          userBranch: req.user?.branch || 'ALL',
          action: 'DEVICE_RENAME',
          entity: 'DEVICE',
          entityId: deviceId,
          details: nickname,
        },
      });
      res.json({ ok: true, deviceId, nickname });
    } catch (err) {
      console.error('[AI Insights] Rename device error:', err);
      res.status(500).json({ error: err.message || 'Failed to rename device' });
    }
  });

  return router;
};

