const express = require('express');
const router = express.Router();
const fs = require('fs');
const path = require('path');
const os = require('os');
const prisma = require('../db');

function getPublishedWebVersion() {
  try {
    const versionFile = path.join(__dirname, '../public/version.json');
    if (fs.existsSync(versionFile)) {
      const parsed = JSON.parse(fs.readFileSync(versionFile, 'utf8'));
      const version = String(parsed.version || '').trim();
      const buildNumber = parseInt(parsed.build_number, 10);
      if (version && Number.isInteger(buildNumber)) {
        return { version, buildNumber };
      }
    }
  } catch (err) {
    console.warn('[app-version] Could not read public/version.json:', err.message);
  }
  return { version: '1.0.86', buildNumber: 87 };
}

// ==============================
// APP VERSION & AUTO-UPDATER
// ==============================
const GH_LATEST_BASE = 'https://github.com/arunapla-gif/Transport-ERP/releases/download/latest';
const DESKTOP_MANIFEST_TTL_MS = 60 * 1000; // 60s cache to stay fast & fresh
const _desktopManifestCache = {
  macos: { data: null, fetchedAt: 0 },
  windows: { data: null, fetchedAt: 0 },
};

// Conservative fallback if GitHub manifest hasn't been uploaded yet (never advertises an unbuilt version)
const DESKTOP_FALLBACK = {
  macos: { version: '1.0.56', buildNumber: 57, builtAt: null },
  windows: { version: '1.0.56', buildNumber: 57, builtAt: null },
};

async function getPublishedDesktopManifest(platform) {
  const entry = _desktopManifestCache[platform];
  const now = Date.now();
  if (entry.data && (now - entry.fetchedAt) < DESKTOP_MANIFEST_TTL_MS) {
    return entry.data;
  }
  const fileName = platform === 'macos' ? 'macos-version.json' : 'windows-version.json';
  const url = `${GH_LATEST_BASE}/${fileName}?t=${Math.floor(now / 30000)}`;
  try {
    const resp = await fetch(url, {
      redirect: 'follow',
      headers: { 'Cache-Control': 'no-cache', 'User-Agent': 'TransportERP-Backend' },
      signal: AbortSignal.timeout(4000),
    });
    if (resp.ok) {
      const json = await resp.json();
      if (json && typeof json.version === 'string' && Number.isInteger(json.buildNumber)) {
        const parsed = {
          version: json.version,
          buildNumber: json.buildNumber,
          builtAt: json.builtAt || null,
        };
        entry.data = parsed;
        entry.fetchedAt = now;
        return parsed;
      }
    }
  } catch (err) {
    console.warn(`[app-version] Could not fetch ${fileName} from GitHub:`, err.message);
  }
  // If we have a previously fetched live manifest, keep using it rather than jumping ahead
  return entry.data || DESKTOP_FALLBACK[platform];
}

router.get(['/app-version', '/system/app-version'], async (req, res) => {
  const [macManifest, winManifest] = await Promise.all([
    getPublishedDesktopManifest('macos'),
    getPublishedDesktopManifest('windows'),
  ]);
  const webVersion = getPublishedWebVersion();

  const MIN_SUPPORTED_BUILD = 112; // Devices older than b112 get non-dismissible Update Required

  res.json({
    status: 'ok',
    web: {
      version: webVersion.version,
      buildNumber: webVersion.buildNumber,
      minBuildNumber: MIN_SUPPORTED_BUILD,
      forceUpdate: false,
      releaseNotes: "• Print Hub: Split Consignor & Consignee into side-by-side readable columns\n• GC & GDM Prints: Aligned A.P. Lorry Agencies (Door 363) & The Bell Lorry Agencies (Door 359) with GST data"
    },
    android: {
      version: "1.0.138",
      buildNumber: 139,
      minBuildNumber: MIN_SUPPORTED_BUILD,
      downloadUrl: "https://transport-erp-production.up.railway.app/downloads/transport-erp-operator.apk",
      forceUpdate: false,
      releaseNotes: "• Fixed GC Print ('Fireworks Packages' fallback), GDM & Print Hub Own Use display\n• Fixed Trip Settlement, Lorry Hire, Party Master, Cashbook & Reports bugs\n• Hardened API HTTP handling, Auth permissions & backend stability"
    },
    windows: {
      version: winManifest.version,
      buildNumber: winManifest.buildNumber,
      minBuildNumber: MIN_SUPPORTED_BUILD,
      builtAt: winManifest.builtAt,
      downloadUrl: `${GH_LATEST_BASE}/TransportERP-Windows-Release.zip`,
      installerUrl: `${GH_LATEST_BASE}/TransportERP-Windows-Setup.exe`,
      forceUpdate: false,
      releaseNotes: `• Verified Windows Desktop build (v${winManifest.version} b${winManifest.buildNumber}) — ready to download`
    },
    macos: {
      version: macManifest.version,
      buildNumber: macManifest.buildNumber,
      minBuildNumber: MIN_SUPPORTED_BUILD,
      builtAt: macManifest.builtAt,
      downloadUrl: `${GH_LATEST_BASE}/TransportERP-macOS.dmg`,
      zipUrl: `${GH_LATEST_BASE}/TransportERP-macOS.zip`,
      forceUpdate: false,
      releaseNotes: `• Verified macOS Desktop build (v${macManifest.version} b${macManifest.buildNumber}) — 1-click Update & Relaunch ready`
    }
  });
});

// ==============================
// HEALTH & BOOT ENDPOINT
// ==============================
router.get('/health', async (req, res) => {
  try {
    // Lightweight query to ensure PostgreSQL connection is active
    await prisma.$queryRaw`SELECT 1`;
    res.status(200).json({ status: 'healthy', db: 'connected', timestamp: new Date() });
  } catch (error) {
    console.error("Health check failed:", error);
    res.status(503).json({ status: 'unhealthy', db: 'disconnected', error: error.message });
  }
});

// Cached WhiteBooks E-Way Bill Gateway status (5-hour TTL — verifies & pre-warms NIC auth session)
let _whitebooksStatusCache = null;
const WHITEBOOKS_CACHE_TTL_MS = 5 * 60 * 60 * 1000;

router.get('/whitebooks-status', async (req, res) => {
  const force = req.query.refresh === '1';
  const now = Date.now();
  if (!force && _whitebooksStatusCache && (now - _whitebooksStatusCache.timestamp) < WHITEBOOKS_CACHE_TTL_MS) {
    return res.json({ ..._whitebooksStatusCache.payload, cached: true });
  }

  const email = process.env.WHITEBOOKS_EMAIL?.trim();
  const clientId = process.env.WHITEBOOKS_CLIENT_ID?.trim();
  const clientSecret = process.env.WHITEBOOKS_CLIENT_SECRET?.trim();
  const gstin = process.env.WHITEBOOKS_GSTIN?.trim();
  const username = process.env.WHITEBOOKS_USERNAME?.trim();
  const password = process.env.WHITEBOOKS_PASSWORD?.trim();

  if (!email || !clientId || !clientSecret || !gstin || !username || !password) {
    const payload = { ok: false, pingMs: 0, message: 'WhiteBooks credentials not configured', checkedAt: new Date().toISOString() };
    _whitebooksStatusCache = { timestamp: now, payload };
    return res.json({ ...payload, cached: false });
  }

  const start = Date.now();
  try {
    // Authenticate with WhiteBooks NIC v1.03 — verifies real credentials & pre-warms 6h session
    const url = `https://api.whitebooks.in/ewaybillapi/v1.03/authenticate?email=${encodeURIComponent(email)}&username=${encodeURIComponent(username)}&password=${encodeURIComponent(password)}`;
    const response = await fetch(url, {
      method: 'GET',
      headers: {
        'Content-Type': 'application/json',
        'client_id': clientId,
        'client_secret': clientSecret,
        'gstin': gstin,
        'ip_address': '127.0.0.1'
      },
      signal: AbortSignal.timeout(8000)
    });
    const pingMs = Date.now() - start;
    const rawText = await response.text();
    let data = null;
    try { data = JSON.parse(rawText); } catch (_) {}

    const errMsg = data?.status_desc || data?.error?.message || data?.error?.errorDesc || data?.message || '';

    let payload;
    if (!data) {
      payload = { ok: false, pingMs, message: `Gateway HTTP ${response.status}`, checkedAt: new Date().toISOString() };
    } else if (!response.ok || data.status_cd === '0' || data.status_cd === 0) {
      payload = { ok: false, pingMs, message: errMsg || 'Auth Failed — check WhiteBooks credentials', checkedAt: new Date().toISOString() };
    } else {
      payload = { ok: true, pingMs, message: 'WhiteBooks v1.03 Authenticated', checkedAt: new Date().toISOString() };
    }
    _whitebooksStatusCache = { timestamp: now, payload };
    return res.json({ ...payload, cached: false });
  } catch (e) {
    const payload = { ok: false, pingMs: Date.now() - start, message: e.message || 'Unreachable', checkedAt: new Date().toISOString() };
    _whitebooksStatusCache = { timestamp: now, payload };
    return res.json({ ...payload, cached: false });
  }
});

// System Pulse
router.get('/system-pulse', async (req, res) => {
  try {
    const today = new Date();
    today.setHours(0, 0, 0, 0);

    // 1. Total Inwards Today
    const inwardsToday = await prisma.warehouseInward.count({
      where: { createdAt: { gte: today } }
    });

    // 2. Total Pending GCs (Created but not dispatched)
    const pendingGCs = await prisma.gC.count({
      where: { status: 'Created' }
    });

    // 3. Total API Usage Today
    const apiCallsToday = await prisma.apiUsageLog.count({
      where: { timestamp: { gte: today } }
    });

    // Determine System Health
    const dbStatus = "Connected";
    let urgentAlert = null;

    if (pendingGCs > 1000) {
      urgentAlert = `Warning: High backlog! ${pendingGCs} GCs are pending dispatch.`;
    } else if (apiCallsToday > 500) {
      urgentAlert = `Warning: High API usage! ${apiCallsToday} API calls made today. Check limits.`;
    }

    res.json({
      status: 'ok',
      timestamp: new Date().toISOString(),
      stats: {
        inwardsToday,
        pendingGCs,
        apiCallsToday,
        dbStatus
      },
      urgentAlert
    });
  } catch (error) {
    console.error('System Pulse Error:', error);
    res.status(500).json({ error: 'Failed to fetch pulse.' });
  }
});

// System Health
router.get('/system/health', async (req, res) => {
  try {
    const start = Date.now();
    // Execute a simple query to measure DB latency
    await prisma.$queryRaw`SELECT 1`;
    const dbLatency = Date.now() - start;

    const memoryUsage = process.memoryUsage();
    
    const axios = require('axios');
    
    // Attempt to ping external APIs to check their availability
    const checkUrl = async (url) => {
      try {
        const fetchStart = Date.now();
        const response = await axios.head(url, { timeout: 3000, validateStatus: () => true });
        return { online: response.status < 500, latency: Date.now() - fetchStart };
      } catch (err) {
        return { online: false, latency: -1 };
      }
    };
    
    const [appyflowStatus, vahanStatus] = await Promise.all([
      checkUrl('https://b2b.appyflow.in'),
      checkUrl('https://vahan.parivahan.gov.in') // just a domain check
    ]);

    res.json({
      success: true,
      data: {
        uptime: process.uptime(),
        memoryUsage: {
          rss: memoryUsage.rss,
          heapTotal: memoryUsage.heapTotal,
          heapUsed: memoryUsage.heapUsed,
        },
        cpuLoad: os.loadavg(),
        dbLatency,
        externalServices: {
          appyflow: appyflowStatus,
          vahan: vahanStatus
        }
      }
    });
  } catch (error) {
    console.error("Health check error:", error);
    res.status(500).json({ success: false, error: error.message });
  }
});

router.get('/system/health/history', async (req, res) => {
  try {
    const logs = await prisma.systemHealthLog.findMany({
      orderBy: { createdAt: 'desc' },
      take: 96 // last 24 hours at 15-min intervals
    });
    // Reverse to get chronological order for charts
    res.json({ success: true, data: logs.reverse() });
  } catch (error) {
    console.error("Health history error:", error);
    res.status(500).json({ success: false, error: error.message });
  }
});

router.get('/audit-logs', async (req, res) => {
  try {
    const { search, entity, action, userRole, limit = 500 } = req.query;

    const where = {};
    if (entity) where.entity = entity.toUpperCase();
    if (action) where.action = action.toUpperCase();
    if (userRole) where.userRole = userRole;

    if (search) {
      where.OR = [
        { username: { contains: search, mode: 'insensitive' } },
        { entityId: { contains: search, mode: 'insensitive' } },
        { details: { contains: search, mode: 'insensitive' } }
      ];
    }

    const logs = await prisma.auditLog.findMany({
      where,
      orderBy: { createdAt: 'desc' },
      take: Math.min(parseInt(limit) || 500, 1000)
    });

    res.json(logs);
  } catch (error) {
    console.error("GET /api/audit-logs failed:", error);
    res.status(500).json({ error: 'Failed to fetch audit logs' });
  }
});

router.post('/usage/sandbox-test', async (req, res) => {
  req.setTimeout(60000);

  try {
    const email = process.env.WHITEBOOKS_EMAIL?.trim();
    const clientId = process.env.WHITEBOOKS_CLIENT_ID?.trim();
    const clientSecret = process.env.WHITEBOOKS_CLIENT_SECRET?.trim();
    const gstin = process.env.WHITEBOOKS_GSTIN?.trim();
    const username = process.env.WHITEBOOKS_USERNAME?.trim();
    const password = process.env.WHITEBOOKS_PASSWORD?.trim();

    if (!email || !clientId || !clientSecret || !gstin) {
      return res.status(400).json({
        success: false,
        error: 'Missing WhiteBooks credentials (WHITEBOOKS_EMAIL, CLIENT_ID, CLIENT_SECRET, GSTIN).'
      });
    }

    const headers = {
      "Content-Type": "application/json",
      "client_id": clientId,
      "client_secret": clientSecret,
      "gstin": gstin,
      "ip_address": "127.0.0.1",
      ...(username ? { "user_name": username } : {})
    };

    // Pre-authenticate NIC session if username/password present
    if (username && password) {
      try {
        await fetch(
          `https://api.whitebooks.in/ewaybillapi/v1.03/authenticate?email=${encodeURIComponent(email)}&username=${encodeURIComponent(username)}&password=${encodeURIComponent(password)}`,
          { method: 'GET', headers, signal: AbortSignal.timeout(8000) }
        );
      } catch (_) {}
    }

    const testEndpoint = async (step, method, url, body = null) => {
      const start = Date.now();
      try {
        const options = { method, headers, signal: AbortSignal.timeout(15000) };
        if (body) options.body = JSON.stringify(body);

        const response = await fetch(url, options);
        const rawText = await response.text();
        const ping = Date.now() - start;

        let data;
        try {
          data = JSON.parse(rawText);
        } catch {
          return {
            step,
            success: false,
            ping,
            message: `Invalid non-JSON response (HTTP ${response.status})`,
            data: null
          };
        }

        // Validation errors count as a successful ping because we reached the engine
        const isAuthError = data.error && (data.error.message?.toLowerCase().includes('auth') || data.error.message?.toLowerCase().includes('token'));

        if (data.status_cd === '0') {
          if (isAuthError) {
            return { step, success: false, ping, message: "Authentication Failed (Check Credentials)", data: null };
          }
          return { step, success: true, ping, message: "Success! Reached NIC Validation Engine", data: null };
        }
        return { step, success: true, ping, message: "Success! Valid response received", data: null };
      } catch (e) {
        return { step, success: false, ping: Date.now() - start, message: e.message, data: null };
      }
    };

    const results = await Promise.all([
      testEndpoint(
        "Get GSTIN Details",
        "GET",
        `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/getgstindetails?email=${encodeURIComponent(email)}&GSTIN=${gstin}`
      ),
      testEndpoint(
        "Fetch E-Way Bill",
        "GET",
        `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/getewaybill?email=${encodeURIComponent(email)}&ewbNo=552028120315`
      ),
      testEndpoint(
        "Generate E-Way Bill",
        "POST",
        `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/generateewaybill?email=${encodeURIComponent(email)}`,
        { docNo: "TEST001", docDate: "01/01/2026" }
      ),
      testEndpoint(
        "Generate CEWB",
        "POST",
        `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/gencewb?email=${encodeURIComponent(email)}`,
        { vehicleNo: "TN99Z9999", fromPlace: "Sivakasi" }
      ),
      testEndpoint(
        "Update Transporter",
        "POST",
        `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/updatetransporter?email=${encodeURIComponent(email)}`,
        { ewbNo: 123456789012, transporterId: gstin }
      )
    ]);

    const allSuccess = results.every(r => r.success);

    // Log overall ping
    try {
      await prisma.apiUsageLog.create({
        data: { provider: 'WhiteBooks (Sandbox)', apiName: 'Full Lifecycle Test', status: allSuccess ? 'Success' : 'Failed', cost: 0.00 }
      });
    } catch (e) {}

    res.json({ success: allSuccess, results });
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

router.get('/usage/stats', async (req, res) => {
  try {
    // 1. Raw SQL for fast Database Aggregation (Daily)
    const dailyRaw = await prisma.$queryRaw`
      SELECT date_trunc('day', timestamp) as day, 
             COUNT(*)::int as count, 
             SUM(cost)::float as cost 
      FROM "ApiUsageLog" 
      GROUP BY 1 
      ORDER BY 1 DESC 
      LIMIT 30;
    `;
    
    // 2. Raw SQL for fast Database Aggregation (Monthly)
    const monthlyRaw = await prisma.$queryRaw`
      SELECT date_trunc('month', timestamp) as month, 
             COUNT(*)::int as count, 
             SUM(cost)::float as cost 
      FROM "ApiUsageLog" 
      GROUP BY 1 
      ORDER BY 1 DESC 
      LIMIT 12;
    `;

    // 3. Fast Total Aggregate
    const totalAgg = await prisma.apiUsageLog.aggregate({
      _sum: { cost: true }
    });

    // 4. Strict limit on Recent Logs
    const recent = await prisma.apiUsageLog.findMany({
      orderBy: { timestamp: 'desc' },
      take: 100
    });

    // Structure for Frontend
    const stats = {
      daily: {},
      monthly: {},
      yearly: {}, // Frontend only uses monthly/daily currently
      totalCost: totalAgg._sum.cost || 0,
      recent
    };

    // Format SQL results for frontend maps
    dailyRaw.forEach(row => {
      const dateStr = new Date(row.day).toISOString().split('T')[0];
      stats.daily[dateStr] = { count: row.count, cost: row.cost || 0 };
    });

    monthlyRaw.forEach(row => {
      const monthStr = new Date(row.month).toISOString().substring(0, 7);
      stats.monthly[monthStr] = { count: row.count, cost: row.cost || 0 };
    });

    res.json(stats);
  } catch (error) {
    console.error("GET /api/usage/stats failed:", error);
    res.status(500).json({ error: 'Failed to fetch API stats' });
  }
});

// ==============================
// REMOTE CLIENT ERROR LOGGING (Windows / macOS / Web)
// ==============================
const _clientErrorBuffer = [];
const MAX_CLIENT_ERRORS = 150;

router.post(['/system/client-error', '/client-error'], async (req, res) => {
  try {
    const body = req.body || {};
    const entry = {
      id: `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`,
      timestamp: new Date().toISOString(),
      platform: String(body.platform || 'unknown').slice(0, 30),
      appVersion: String(body.appVersion || '').slice(0, 30),
      buildNumber: Number.isFinite(Number(body.buildNumber)) ? Number(body.buildNumber) : null,
      user: String(body.user || req.user?.name || 'anonymous').slice(0, 80),
      role: String(body.role || req.user?.role || '').slice(0, 30),
      branch: String(body.branch || '').slice(0, 30),
      source: String(body.source || 'uncaught').slice(0, 60),
      context: String(body.context || '').slice(0, 200),
      message: String(body.message || 'Unknown client error').slice(0, 1500),
      stack: String(body.stack || '').slice(0, 4000),
    };

    _clientErrorBuffer.unshift(entry);
    if (_clientErrorBuffer.length > MAX_CLIENT_ERRORS) {
      _clientErrorBuffer.length = MAX_CLIENT_ERRORS;
    }

    // Emit structured log to Railway stdout so it is immediately searchable in Railway logs
    console.error(
      `[CLIENT-ERROR] [${entry.platform} v${entry.appVersion} b${entry.buildNumber}] user=${entry.user} branch=${entry.branch} source=${entry.source}: ${entry.message}`
    );

    // Best-effort persist into AuditLog so errors survive container restarts
    try {
      await prisma.auditLog.create({
        data: {
          action: 'CLIENT_ERROR',
          entity: entry.platform.toUpperCase(),
          entityId: `${entry.appVersion}+${entry.buildNumber ?? ''}`,
          details: JSON.stringify({
            user: entry.user,
            branch: entry.branch,
            source: entry.source,
            context: entry.context,
            message: entry.message,
            stack: entry.stack.slice(0, 1500),
          }),
          username: entry.user,
          userRole: req.user?.role || 'operator',
          userBranch: entry.branch || 'MAIN',
        },
      });
    } catch (_) {}

    res.status(201).json({ ok: true, id: entry.id });
  } catch (err) {
    res.status(500).json({ ok: false, error: err.message });
  }
});

router.get(['/system/client-errors', '/client-errors'], async (req, res) => {
  try {
    const limit = Math.min(Math.max(parseInt(req.query.limit, 10) || 50, 1), 150);
    const platform = req.query.platform ? String(req.query.platform).toLowerCase() : null;
    let items = _clientErrorBuffer;
    if (platform) {
      items = items.filter((e) => e.platform.toLowerCase() === platform);
    }

    // Also include persisted AuditLog CLIENT_ERROR entries if memory buffer is empty (e.g. after restart)
    if (items.length === 0) {
      try {
        const persisted = await prisma.auditLog.findMany({
          where: { action: 'CLIENT_ERROR' },
          orderBy: { createdAt: 'desc' },
          take: limit,
        });
        items = persisted.map((row) => {
          let parsed = {};
          try { parsed = JSON.parse(row.details || '{}'); } catch (_) {}
          return {
            id: `db-${row.id}`,
            timestamp: row.createdAt,
            platform: (row.entity || 'unknown').toLowerCase(),
            appVersion: row.entityId || '',
            user: row.username || parsed.user || 'anonymous',
            branch: parsed.branch || '',
            source: parsed.source || 'uncaught',
            context: parsed.context || '',
            message: parsed.message || row.details || '',
            stack: parsed.stack || '',
          };
        });
        if (platform) {
          items = items.filter((e) => e.platform.toLowerCase() === platform);
        }
      } catch (_) {}
    }

    res.json({ count: items.slice(0, limit).length, errors: items.slice(0, limit) });
  } catch (err) {
    res.status(500).json({ error: 'Failed to load client errors' });
  }
});

router.getLatestPlatformBuilds = async function getLatestPlatformBuilds() {
  const [macManifest, winManifest] = await Promise.all([
    getPublishedDesktopManifest('macos'),
    getPublishedDesktopManifest('windows'),
  ]);
  const webVersion = getPublishedWebVersion();
  return {
    Web: webVersion.buildNumber,
    Android: 139,
    Windows: winManifest.buildNumber,
    macOS: macManifest.buildNumber,
  };
};

module.exports = router;
