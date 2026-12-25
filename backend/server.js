require('dotenv').config();

const express = require('express');
const compression = require('compression');
const cors = require('cors');
const prisma = require('./db');
const { godownItems, stockState, stockWhere, sumItems } = require('./utils/godownStock');
const { gcRegisterFilters, gcSummary, gdmSummary } = require('./utils/registerSummary');
const { applyGcEditRules } = require('./utils/gcEdit');
const { createEwbSafeguard } = require('./utils/ewbSafeguard');
const { Prisma } = require('@prisma/client');
const { GoogleGenerativeAI } = require('@google/generative-ai');
const http = require('http');
const { Server } = require('socket.io');
const jwt = require('jsonwebtoken');
const rateLimit = require('express-rate-limit');
const helmet = require('helmet');
const xlsx = require('xlsx');
const { resolveStateCode } = require('./utils/stateCodeHelper');
const { getFinancialYear, getDiwaliSeasons } = require('./utils/fiscalCalendar');
const { startHealthLogger } = require('./services/healthLogger');
const { cacheMiddleware, invalidateCache, redisConnected, redis } = require('./middleware/cache');
const { Queue, Worker } = require('bullmq');

// Start the automated system health background logger
startHealthLogger();

const app = express();
const server = http.createServer(app);
const io = new Server(server, {
  cors: {
    origin: '*',
    methods: ['GET', 'POST']
  }
});

// Setup socket connection with input validation & sanitization
io.on('connection', (socket) => {
  socket.on('join-room', (roomId) => {
    // Validate roomId is safe alphanumeric (3-32 chars)
    if (!roomId || typeof roomId !== 'string' || !/^[A-Za-z0-9_-]{3,32}$/.test(roomId)) {
      return socket.emit('error-msg', { message: 'Invalid Room ID' });
    }
    socket.join(roomId);
  });

  socket.on('mobile-joined', (roomId) => {
    if (!roomId || typeof roomId !== 'string' || !/^[A-Za-z0-9_-]{3,32}$/.test(roomId)) return;
    socket.to(roomId).emit('scanner-status', { connected: true });
  });

  socket.on('scan-data', ({ roomId, data }) => {
    if (!roomId || typeof roomId !== 'string' || !/^[A-Za-z0-9_-]{3,32}$/.test(roomId)) return;
    if (!data || typeof data !== 'string') return;
    
    // Sanitize scan text: max 500 chars, strip ASCII control characters
    const cleanData = data.trim().slice(0, 500).replace(/[\x00-\x1F\x7F]/g, '');
    if (cleanData.length === 0) return;

    socket.to(roomId).emit('scan-received', cleanData);
  });

  socket.on('disconnect', () => {});
});
const PORT = process.env.PORT || 5000;

app.set('trust proxy', 1);
app.use(compression());
app.use(helmet({ contentSecurityPolicy: false, crossOriginResourcePolicy: false }));

const frontendUrl = process.env.FRONTEND_URL ? process.env.FRONTEND_URL.replace(/\/$/, '') : null;

app.use(cors({
  origin: function (origin, callback) {
    if (!origin) return callback(null, true); // Allow non-browser requests
    
    if (origin.startsWith('http://localhost:')) {
      return callback(null, true); // Allow local development
    }
    
    // Automatically allow Vercel preview/production deployments
    if (origin.endsWith('.vercel.app') || origin.endsWith('.railway.app')) {
      return callback(null, true);
    }
    
    if (frontendUrl && origin === frontendUrl) {
      return callback(null, true); // Allow configured production frontend
    }
    
    // Return false instead of Error to prevent 500 Internal Server Error crashes
    return callback(null, false);
  }
}));

app.use(express.json({ limit: '2mb' }));
app.use(express.urlencoded({ limit: '2mb', extended: true }));

const JWT_SECRET = process.env.JWT_SECRET || (process.env.NODE_ENV !== 'production' ? 'c7e954fa0f3a61c77843d1a3b83ef69b46e387c9d7495b5fa0b467ecbc337894' : null);
if (!JWT_SECRET) {
  console.error("FATAL ERROR: JWT_SECRET environment variable is strictly required.");
  process.exit(1);
}

const globalLimiter = rateLimit({
  windowMs: 1 * 60 * 1000,
  max: 300,
  message: { error: "Too many requests from this IP, please try again later." }
});

const loginLimiter = rateLimit({
  windowMs: 10 * 60 * 1000,
  max: 5,
  message: { error: "Too many login attempts, please try again after 10 minutes." }
});

function parseNICError(data, defaultMsg) {
  let errorMsg = data.error?.message || data.error?.error_desc || data.error?.error_code || defaultMsg;
  if (typeof errorMsg === 'string' && errorMsg.includes('errorCodes')) {
    try {
       const codeStr = JSON.parse(errorMsg).errorCodes || "";
       if (codeStr.includes('343')) return "343: E-Way Bill Expired";
       if (codeStr.includes('238')) return "238: Invalid GSTIN / E-Way Bill Number";
       if (codeStr.includes('102')) return "102: Invalid EWB Number";
       if (codeStr.includes('301')) return "301: Invalid Transporter GSTIN";
       return `NIC Error Code: ${codeStr}`;
    } catch(e) {}
  }
  return errorMsg;
}

const paidApiLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: 300,
  message: { error: "Paid API limit reached. Please try again later." }
});

app.use('/api', globalLimiter);


// ==============================
// PUBLIC MODULARIZED ROUTES
// ==============================
const authRoutes = require('./routes/auth');
app.use('/api', authRoutes); // /api/login must be public

// Load protected route modules (will be mounted after auth middleware)
const systemRoutes = require('./routes/system');
const mastersRoutes = require('./routes/masters');
const freightRoutes = require('./routes/freight');
const warehouseRoutes = require('./routes/warehouse');


const authenticate = async (req, res, next) => {
  let token = req.headers['authorization']?.split(' ')[1];
  if (!token && req.query.token) {
    token = req.query.token;
  }
  
  if (!token) return res.status(401).json({ error: 'Unauthorized: Missing token' });

  jwt.verify(token, JWT_SECRET, async (err, decoded) => {
    if (err) return res.status(403).json({ error: 'Forbidden: Invalid token' });
    
    // Super admin fallback token doesn't have a userId and isn't in DB
    if (!decoded.userId && decoded.role === 'admin') {
      req.user = decoded;
      return next();
    }

    // Verify session exists in DB (not revoked)
    try {
      const session = await prisma.session.findUnique({
        where: { token },
        include: { user: { select: { username: true, permissions: true, status: true } } }
      });
      if (!session) {
        return res.status(403).json({ error: 'Session revoked. Please log in again.' });
      }
      if (session.user && session.user.status && session.user.status !== 'Active') {
        return res.status(403).json({ error: 'Account suspended. Please contact administrator.' });
      }
      
      // Update last active time async at most once every 5 minutes to avoid DB write per request
      if (!session.lastActive || (Date.now() - new Date(session.lastActive).getTime()) > 5 * 60 * 1000) {
        prisma.session.update({
          where: { token },
          data: { lastActive: new Date() }
        }).catch(() => {});
      }

      req.user = {
        ...decoded,
        username: decoded.username || session.user?.username || (decoded.role === 'admin' ? 'Super Admin' : 'Operator'),
        permissions: session.user.permissions
      };
      next();
    } catch (dbErr) {
      return res.status(500).json({ error: 'Session verification failed' });
    }
  });
};

const requirePermission = (action) => {
  return (req, res, next) => {
    if (req.user?.role === 'admin') return next(); // Admins bypass permission checks
    
    // Default safe permissions if none are set
    const perms = req.user?.permissions || { create: true, edit: true, delete: false, reports: false };
    
    if (action === 'DELETE' && !perms.delete) return res.status(403).json({ error: 'Permission denied: Cannot delete records' });
    if (action === 'EDIT' && !perms.edit) return res.status(403).json({ error: 'Permission denied: Cannot edit records' });
    if (action === 'CREATE' && !perms.create) return res.status(403).json({ error: 'Permission denied: Cannot create records' });
    if (action === 'REPORTS' && !perms.reports) return res.status(403).json({ error: 'Permission denied: Cannot view reports' });
    
    next();
  };
};

const crypto = require('crypto');

function hasValidBackupKey(req) {
  const configuredKey = (process.env.BACKUP_SECRET_KEY || '').trim();
  const providedKey = (req.headers['x-backup-key'] || '').toString().trim();
  if (configuredKey.length >= 16 && providedKey.length === configuredKey.length) {
    try {
      return crypto.timingSafeEqual(Buffer.from(configuredKey), Buffer.from(providedKey));
    } catch (_) {}
  }
  return false;
}

// Protect all /api routes EXCEPT the ones specified below (which include health, app-version, and scanner polling)
app.use('/api', (req, res, next) => {
  const excludedPaths = ['/health', '/app-version', '/system/app-version', '/system/client-error', '/client-error', '/scanner/poll', '/scanner/push'];
  // Also exclude /login because it was defined above this middleware, but just in case:
  if (excludedPaths.some(p => req.path.startsWith(p)) || req.path === '/login') {
    return next();
  }
  // Allow automated backup & maintenance endpoints with valid x-backup-key header
  if ((req.path === '/admin/backup' || req.path === '/admin/backup-json' || req.path === '/admin/backfill-gst-verify' || req.path === '/admin/send-backup-email' || req.path === '/admin/normalize-cities' || req.path === '/ai-insights/daily-pulse') && hasValidBackupKey(req)) {
    req.user = { id: 0, username: 'automated-backup', role: 'admin' };
    return next();
  }
  return authenticate(req, res, next);
});

// GLOBAL RBAC ENFORCEMENT for Data Entry & Module Access
// Automatically checks module access and permissions based on route + HTTP method
app.use('/api', (req, res, next) => {
  if (req.path === '/login' || req.user?.role === 'admin') {
    return next();
  }

  // 1. Admin-only endpoints
  if (
    req.path.startsWith('/admin') ||
    req.path.startsWith('/audit-logs') ||
    req.path.startsWith('/system/telemetry') ||
    req.path.startsWith('/legacy-mdb')
  ) {
    return res.status(403).json({ error: 'Forbidden: Admin access required' });
  }

  // 2. Module-level access checks (defaults: gc/gdm/masters ON; warehouse/accounts/compliance OFF)
  const perms = (req.user?.permissions && typeof req.user.permissions === 'object') ? req.user.permissions : {};
  const mods = (perms.modules && typeof perms.modules === 'object') ? perms.modules : null;
  const hasMod = (key, fallback) => (mods && typeof mods[key] === 'boolean') ? mods[key] : fallback;

  if (
    req.path.startsWith('/daily-transactions') ||
    req.path.startsWith('/party-payments') ||
    req.path.startsWith('/trips') ||
    req.path.startsWith('/lorry-hire') ||
    req.path.startsWith('/accounts')
  ) {
    if (!hasMod('accounts', false)) {
      return res.status(403).json({ error: 'Forbidden: Accounts & Cashbook module is disabled for your account' });
    }
  }

  if (req.path.startsWith('/warehouse')) {
    if (!hasMod('warehouse', false)) {
      return res.status(403).json({ error: 'Forbidden: Warehouse module is disabled for your account' });
    }
  }

  if (
    req.path.startsWith('/ewaybill/assigned') ||
    req.path.startsWith('/ewaybill/reports') ||
    req.path.startsWith('/ewaybill/bulk-') ||
    req.path.startsWith('/ewaybill/cewb') ||
    req.path.startsWith('/ewaybill/reassign')
  ) {
    if (!hasMod('compliance', false)) {
      return res.status(403).json({ error: 'Forbidden: Govt Compliance & NIC EWBs module is disabled for your account' });
    }
  }

  if (req.path.startsWith('/reports') && perms.reports !== true) {
    return res.status(403).json({ error: 'Forbidden: Reports permission is disabled for your account' });
  }

  // 3. Action-level checks
  if (req.method === 'DELETE') {
    return requirePermission('DELETE')(req, res, next);
  }
  if (req.method === 'POST') {
    return requirePermission('CREATE')(req, res, next);
  }
  if (req.method === 'PUT') {
    return requirePermission('EDIT')(req, res, next);
  }

  next();
});

// ==============================
// PROTECTED MODULARIZED ROUTES
// ==============================
app.use('/api', systemRoutes);
app.use('/api', mastersRoutes);
app.use('/api', freightRoutes);
app.use('/api', warehouseRoutes);


const appyflowRoutes = require('./routes/appyflow');
app.use('/api/appyflow-gst', paidApiLimiter, appyflowRoutes);

const legacyMdbRoutes = require('./routes/legacyMdb');
app.use('/api/legacy-mdb', legacyMdbRoutes);

const ulipRoutes = require('./routes/ulip');
app.use('/api/ulip', paidApiLimiter, ulipRoutes);

const fastagRoutes = require('./routes/fastag');
app.use('/api/fastag', paidApiLimiter, fastagRoutes);

const whatsappRoutes = require('./routes/whatsapp');
app.use('/api/whatsapp', whatsappRoutes);
const citiesRoutes = require('./routes/masters/cities');
app.use('/api/cities', citiesRoutes(prisma));
const connectedDevices = new Map();
const deviceLastPersisted = new Map(); // deviceId -> { ts, sig }

app.use('/api', (req, res, next) => {
  if (req.user && req.user.role && req.user.username !== 'automated-backup') {
    const uname = req.user.username || (req.user.role === 'admin' ? 'Super Admin' : `User-${req.user.userId || '0'}`);
    const rawVer = String(req.headers['x-app-version'] || '').trim();
    const rawPlat = String(req.headers['x-app-platform'] || '').trim();
    const rawDevId = String(req.headers['x-device-id'] || '').trim().slice(0, 40);
    const rawModel = String(req.headers['x-device-model'] || '').trim().slice(0, 80);
    const rawOs = String(req.headers['x-device-os'] || '').trim().slice(0, 50);
    const fwdIp = String(req.headers['x-forwarded-for'] || '').split(',')[0].trim();
    const clientIp = (fwdIp || req.ip || '').replace(/^::ffff:/, '').slice(0, 45);
    const ua = String(req.headers['user-agent'] || '');
    const platform = rawPlat || (/android/i.test(ua) ? 'Android' : /darwin|mac/i.test(ua) ? 'macOS' : /windows/i.test(ua) ? 'Windows' : /dart\//i.test(ua) ? 'Desktop/Mobile (Legacy)' : 'Web');
    const [verPart, buildPart] = rawVer.split('+');
    const buildNumber = parseInt(buildPart, 10) || 0;
    const deviceId = rawDevId || `${uname}::${platform}`;
    const nowIso = new Date().toISOString();

    const record = {
      deviceId,
      userId: req.user.userId || null,
      username: uname,
      role: req.user.role || 'worker',
      branch: req.user.branch || 'MAIN',
      platform,
      model: rawModel || '',
      os: rawOs || '',
      ip: clientIp,
      version: verPart || 'Legacy',
      buildNumber,
      lastSeen: nowIso,
    };
    connectedDevices.set(deviceId, record);

    // Persist heartbeat to AuditLog once every 30 min OR immediately on version/user/model/IP change (survives Railway restarts)
    const sig = `${record.username}|${record.platform}|${record.version}|${record.buildNumber}|${record.branch}|${record.model}|${record.ip}`;
    const prev = deviceLastPersisted.get(deviceId);
    const nowMs = Date.now();
    if (!prev || prev.sig !== sig || (nowMs - prev.ts) > 30 * 60 * 1000) {
      deviceLastPersisted.set(deviceId, { ts: nowMs, sig });
      prisma.auditLog.create({
        data: {
          username: record.username,
          userRole: record.role,
          userBranch: record.branch,
          action: 'DEVICE_SEEN',
          entity: 'DEVICE',
          entityId: deviceId,
          details: JSON.stringify({
            deviceId,
            userId: record.userId,
            platform: record.platform,
            model: record.model,
            os: record.os,
            ip: record.ip,
            version: record.version,
            buildNumber: record.buildNumber,
          }),
        },
      }).catch(() => {});
    }
  }
  next();
});

const aiInsightsRoutes = require('./routes/aiInsights');
app.use('/api/ai-insights', aiInsightsRoutes(prisma, connectedDevices));
const { normalizeCitySync, seedDefaultCities, cleanupExistingCities } = require('./utils/cityNormalizer');
seedDefaultCities(prisma).catch((err) => console.warn('[CityMaster] Startup seed skipped:', err.message));
const os = require('os');


const { logApiUsage } = require('./utils/logger');

// Helper to log user actions for Audit Trails
const insertAuditLog = async (req, action, entity, entityId, details) => {
  try {
    const role = req.user?.role || 'System';
    const branch = req.user?.branch || 'MAIN';
    const username = req.user?.username || req.user?.name || req.user?.role || 'System';

    await prisma.auditLog.create({
      data: {
        username,
        userRole: role,
        userBranch: branch,
        action,
        entity,
        entityId: String(entityId),
        details
      }
    });
  } catch (err) {
    console.error('Failed to insert audit log:', err);
  }
};

// Generic Audit Log Middleware for all mutations (rich context + deleted snapshots)
app.use((req, res, next) => {
  if (['POST', 'PUT', 'DELETE'].includes(req.method) && req.path.startsWith('/api/') && !req.path.includes('login') && !req.path.includes('scanner') && !req.path.includes('ai-insights')) {
    const originalJson = res.json;
    res.json = function (body) {
      if (res.statusCode >= 200 && res.statusCode < 300) {
        const pathParts = req.path.split('/').filter(p => p);
        const entityPart = pathParts[1] || 'System'; 
        
        let action = 'UPDATE';
        if (req.method === 'POST') action = 'CREATE';
        if (req.method === 'DELETE') action = 'DELETE';
        
        let entityId = body?.gcNumber || body?.gdmNumber || body?.tripNumber || body?.receiptNo || req.body?.gcNumber || req.body?.gdmNumber || body?.id || req.body?.id || 'N/A';
        if (entityId === 'N/A' && pathParts[2] && !isNaN(parseInt(pathParts[2]))) {
           entityId = pathParts[2];
        }

        let details = `${action} on ${entityPart.toUpperCase()}`;
        const diffs = [];
        const src = (req.method === 'DELETE' && body?.deleted && typeof body.deleted === 'object')
          ? body.deleted
          : (req.body && typeof req.body === 'object' ? req.body : {});

        if (src.gcNumber) diffs.push(`GC: ${src.gcNumber}`);
        if (src.gdmNumber) diffs.push(`GDM: ${src.gdmNumber}`);
        if (src.type) diffs.push(`Type: ${src.type}`);
        if (src.ewbNumber) diffs.push(`EWB: ${src.ewbNumber}`);
        if (src.godown) diffs.push(`Godown: ${src.godown}`);
        if (src.freightType) diffs.push(`Terms: ${src.freightType}`);
        if (src.freightTotal !== undefined) diffs.push(`Freight: ₹${src.freightTotal}`);
        if (src.amount !== undefined) diffs.push(`Amount: ₹${src.amount}`);
        if (src.category) diffs.push(`Cat: ${src.category}`);
        if (src.paymentMode) diffs.push(`Mode: ${src.paymentMode}`);
        if (src.articles !== undefined) diffs.push(`Articles: ${src.articles}`);
        if (src.consignorName) diffs.push(`From: ${src.consignorName}`);
        if (src.consigneeName) diffs.push(`To: ${src.consigneeName}`);
        if (src.status) diffs.push(`Status: ${src.status}`);
        if (diffs.length > 0) details += ` (${diffs.join(', ')})`;

        insertAuditLog(req, action, entityPart.toUpperCase(), entityId, details);
      }
      return originalJson.call(this, body);
    };
  }
  next();
});



// --- Remote Mobile Scanner API (Hardened with Validation & Expiration) ---
const remoteScans = new Map();

// Periodic cleanup of stale scan buffers (older than 3 minutes)
setInterval(() => {
  const now = Date.now();
  for (const [code, item] of remoteScans.entries()) {
    if (now - item.timestamp > 180000) {
      remoteScans.delete(code);
    }
  }
}, 60000);

const scannerPushLimiter = rateLimit({
  windowMs: 1 * 60 * 1000,
  max: 60, // Max 60 barcode pushes per minute
  message: { error: 'Too many scan submissions. Please slow down.' }
});

app.get('/api/scanner/poll', (req, res) => {
  const { code } = req.query;
  if (!code || typeof code !== 'string' || !/^[A-Za-z0-9_-]{4,16}$/.test(code)) {
    return res.status(400).json({ error: 'Valid pairing code required (4-16 alphanumeric)' });
  }
  
  if (remoteScans.has(code)) {
    const entry = remoteScans.get(code);
    remoteScans.delete(code);
    return res.json({ status: 'success', data: entry.data });
  }
  
  return res.json({ status: 'waiting' });
});

app.post('/api/scanner/push', scannerPushLimiter, (req, res) => {
  const { code, data } = req.body;
  if (!code || typeof code !== 'string' || !/^[A-Za-z0-9_-]{4,16}$/.test(code)) {
    return res.status(400).json({ error: 'Valid pairing code required (4-16 alphanumeric)' });
  }
  if (!data || typeof data !== 'string') {
    return res.status(400).json({ error: 'Valid scan payload data required' });
  }

  // Sanitize: max 500 characters, strip control characters
  const cleanData = data.trim().slice(0, 500).replace(/[\x00-\x1F\x7F]/g, '');
  if (cleanData.length === 0) {
    return res.status(400).json({ error: 'Scan data cannot be empty' });
  }

  // Cap memory size to max 1000 active pairing codes
  if (remoteScans.size > 1000) {
    const oldestKey = remoteScans.keys().next().value;
    remoteScans.delete(oldestKey);
  }
  
  remoteScans.set(code, { data: cleanData, timestamp: Date.now() });
  res.json({ success: true });
});



// ==============================
// GST SEARCH API (WhiteBooks Live)
// ==============================
app.get('/api/gst-search/:gstin', paidApiLimiter, async (req, res) => {
  const { gstin: searchGstin } = req.params;
  
  if (searchGstin.length !== 15) {
    return res.status(400).json({ error: 'Invalid GSTIN format' });
  }

  try {
    const clientId = process.env.WHITEBOOKS_CLIENT_ID?.trim();
    const clientSecret = process.env.WHITEBOOKS_CLIENT_SECRET?.trim();
    const username = process.env.WHITEBOOKS_USERNAME?.trim(); 
    const password = process.env.WHITEBOOKS_PASSWORD?.trim(); 
    const gstin = process.env.WHITEBOOKS_GSTIN?.trim();
    const email = process.env.WHITEBOOKS_EMAIL?.trim();
    
    if (!clientId || !clientSecret || !username || !password || !email || !gstin) {
      throw new Error("Missing WhiteBooks Production Credentials in .env (including Email and GSTIN)");
    }

    if (!clientId || !clientSecret || !email || !gstin) {
      throw new Error("Missing WhiteBooks Production Credentials in .env (including Email and GSTIN)");
    }

    // 1. Ensure WhiteBooks NIC session is active (5h cached)
    const session = await ensureWhitebooksSession('AP');
    if (!session.ok) {
      throw new Error(`WhiteBooks Auth Failed: ${session.message}`);
    }

    const callGstLookup = async () => {
      const url = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/getgstindetails?email=${encodeURIComponent(email)}&GSTIN=${searchGstin}`;
      const headers = {
        "Content-Type": "application/json",
        "client_id": clientId,
        "client_secret": clientSecret,
        "gstin": gstin,
        "ip_address": "127.0.0.1"
      };
      if (username) headers["user_name"] = username;
      const response = await fetch(url, { method: "GET", headers });
      const responseText = await response.text();
      let data = {};
      try { data = JSON.parse(responseText); } catch (_) {}
      return { response, data };
    };

    // 2. Fetch GST Details from E-Way Bill Gateway (auto-retry once on token expiry)
    let { response, data } = await callGstLookup();
    const firstDesc = String(data.status_desc || data.message || '').toLowerCase();
    if ((!response.ok || data.status_cd === "0" || data.status_cd === 0) && firstDesc.includes('token')) {
      const reAuth = await ensureWhitebooksSession('AP', { force: true });
      if (reAuth.ok) {
        ({ response, data } = await callGstLookup());
      }
    }

    if (!response.ok || data.status_cd === "0" || data.status_cd === 0) {
      throw new Error((data.error && data.error.message) || data.status_desc || data.message || `WhiteBooks API Error: ${response.status}`);
    }

    logApiUsage('WhiteBooks', 'GSTIN Lookup (NIC)', 'Success', 0.10);
    return await mapGstResponse(data, searchGstin, res);
  } catch (error) {
    res.status(500).json({ error: error.message || 'Failed to fetch GST details from WhiteBooks' });
  }
});

const gstStateCodes = {
  "01": "Jammu and Kashmir", "02": "Himachal Pradesh", "03": "Punjab", "04": "Chandigarh",
  "05": "Uttarakhand", "06": "Haryana", "07": "Delhi", "08": "Rajasthan", "09": "Uttar Pradesh",
  "10": "Bihar", "11": "Sikkim", "12": "Arunachal Pradesh", "13": "Nagaland", "14": "Manipur",
  "15": "Mizoram", "16": "Tripura", "17": "Meghalaya", "18": "Assam", "19": "West Bengal",
  "20": "Jharkhand", "21": "Odisha", "22": "Chhattisgarh", "23": "Madhya Pradesh",
  "24": "Gujarat", "26": "Dadra and Nagar Haveli and Daman and Diu", "27": "Maharashtra",
  "28": "Andhra Pradesh", "29": "Karnataka", "30": "Goa", "31": "Lakshadweep", "32": "Kerala",
  "33": "Tamil Nadu", "34": "Puducherry", "35": "Andaman and Nicobar Islands",
  "36": "Telangana", "37": "Andhra Pradesh", "38": "Ladakh"
};

async function resolveLocationFromPincode(pincode) {
  if (!pincode) return { city: null, district: null };
  try {
    const response = await fetch(`http://www.postalpincode.in/api/pincode/${pincode}`);
    const data = await response.json();
    if (data.Status === "Success" && data.PostOffice && data.PostOffice.length > 0) {
      return {
        city: data.PostOffice[0].Taluk || data.PostOffice[0].Name || null,
        district: data.PostOffice[0].District || null
      };
    }
  } catch (err) {
    console.error("Pincode lookup error:", err.message);
  }
  return { city: null, district: null };
}

async function mapGstResponse(data, originalGstin, res) {
  console.log("WhiteBooks Full GST Response Data:", JSON.stringify(data, null, 2));
  
  const gstData = data.data || data;
  
  // Resolve State Name
  const rawStateCode = gstData.stateCode || gstData.pradr?.addr?.stcd || '';
  const stateName = gstStateCodes[rawStateCode] || rawStateCode;
  
  // Smart Location Resolution
  const pincode = gstData.pinCode || gstData.pradr?.addr?.pncd || '';
  let resolvedCity = gstData.city || gstData.pradr?.addr?.loc || '';
  let resolvedDistrict = '';
  
  if (pincode) {
    const loc = await resolveLocationFromPincode(pincode);
    if (!resolvedCity && loc.city) resolvedCity = loc.city;
    if (loc.district) resolvedDistrict = loc.district;
  }
  
  // Final fallback if the API fails
  if (!resolvedCity) {
    resolvedCity = gstData.address2 ? gstData.address2.replace(/[0-9]/g, '').trim() : '';
  }

  // Address Cleaner Engine
  const cleanAddressPart = (str) => {
    if (!str) return '';
    let s = str;
    if (pincode) s = s.replace(new RegExp(pincode, 'gi'), '');
    if (resolvedCity) s = s.replace(new RegExp(resolvedCity, 'gi'), '');
    if (resolvedDistrict) s = s.replace(new RegExp(resolvedDistrict, 'gi'), '');
    // Remove extra spaces and commas left behind
    return s.replace(/^[,\s]+|[,\s]+$/g, '').replace(/,\s*,/g, ',').replace(/\s+/g, ' ').trim();
  };

  let cleanAddr1 = cleanAddressPart(gstData.address1);
  let cleanAddr2 = cleanAddressPart(gstData.address2);
  
  let addr = [cleanAddr1, cleanAddr2].filter(Boolean).join(", ");
  
  // Fallback for non-EwayBill payload
  if (!addr && gstData.pradr && gstData.pradr.addr) {
    addr = [
      gstData.pradr.addr.bno, 
      gstData.pradr.addr.st, 
      gstData.pradr.addr.loc
    ].filter(Boolean).join(", ");
  }

  // Extract Additional Addresses
  let additionalAddresses = [];
  if (gstData.adadr && Array.isArray(gstData.adadr)) {
    additionalAddresses = gstData.adadr.map(a => {
      const adr = a.addr || {};
      const fullAddr = [adr.bno, adr.bnm, adr.st, adr.flno].filter(Boolean).join(", ");
      return {
        address: fullAddr || 'Address not available',
        city: adr.loc || adr.city || '',
        district: adr.dst || '',
        state: gstStateCodes[adr.stcd] || adr.stcd || '',
        pincode: adr.pncd || adr.pincode || ''
      };
    });
  }

  // Extract Trade Names (some responses return an array or multiple fields)
  let tradeNames = [];
  const primaryTrade = gstData.tradeName || gstData.tradeNam || gstData.lgnm || '';
  if (primaryTrade) tradeNames.push(primaryTrade);

  res.json({
    gstin: (gstData.gstin || originalGstin).toUpperCase(),
    tradeName: primaryTrade,
    legalName: gstData.legalName || gstData.lgnm || '',
    tradeNames: tradeNames,
    address: addr || 'Address not available',
    city: resolvedCity,
    district: resolvedDistrict,
    stateCode: rawStateCode,
    state: stateName,
    pincode: pincode,
    addresses: additionalAddresses,
    status: gstData.status || gstData.sts || 'Active'
  });
}

// ==============================
// GC ENDPOINTS
// ==============================

// Endpoint to calculate the next GC Number for a specific company mode
app.get('/api/fiscal-calendar', (req, res) => {
  res.json({
    currentFinancialYear: getFinancialYear(new Date()),
    diwaliSeasons: getDiwaliSeasons(),
  });
});

app.get('/api/gcs/next-number', async (req, res) => {
  try {
    const mode = (req.query.mode || 'A').toString().toUpperCase();
    const branch = req.query.branch || 'MAIN';
    const financialYear = (req.query.financialYear || getFinancialYear(new Date())).toString().trim();
    let prefix = 'AP-';
    let startNumber = 5000;

    if (mode === 'B' || mode === 'BELL') {
      prefix = 'BELL-';
      startNumber = 5000;
    } else if (mode === 'RET' || mode === 'RETAIL') {
      prefix = 'RET-';
      startNumber = 1001;
    }
    
    // Find recent GC numbers starting with the prefix for this branch & financial year
    const fyFilter = financialYear === '2026-2027'
      ? { OR: [{ financialYear }, { financialYear: null }] }
      : { financialYear };

    const gcs = await prisma.gC.findMany({
      where: {
        branch,
        gcNumber: { startsWith: prefix },
        ...fyFilter,
      },
      select: { gcNumber: true },
      orderBy: { id: 'desc' },
      take: 200
    });

    if (gcs.length === 0) {
      return res.json({ nextNumber: startNumber.toString(), fullNumber: `${prefix}${startNumber}` });
    }

    // Extract the numeric part and find the max
    let maxNumber = startNumber - 1;
    for (const gc of gcs) {
      const numStr = gc.gcNumber.replace(prefix, '');
      const num = parseInt(numStr, 10);
      if (!isNaN(num) && num > maxNumber) {
        maxNumber = num;
      }
    }

    const nextSeq = (maxNumber + 1).toString();
    res.json({ nextNumber: nextSeq, fullNumber: `${prefix}${nextSeq}` });
  } catch (error) {
    console.error("Error calculating next GC number:", error);
    res.status(500).json({ error: 'Failed to calculate next GC number' });
  }
});
app.get('/api/gcs', async (req, res) => {
  try {
    let branch = req.query.branch || 'MAIN';
    if (req.user && req.user.role !== 'admin') branch = req.user.branch;
    const limit = req.query.limit ? parseInt(req.query.limit) : undefined;
    const page = req.query.page ? parseInt(req.query.page) : undefined;
    
    // Build where clause
    const whereClause = {};
    if (branch !== 'ALL') {
      whereClause.branch = branch;
    }
    if (req.query.status) {
      whereClause.status = req.query.status;
    }
    if (req.query.freightType) {
      whereClause.freightType = req.query.freightType;
    }
    if (req.query.godown) {
      whereClause.AND = [
        ...(whereClause.AND || []),
        {
          OR: [
            { godown: req.query.godown },
            { goods: { some: { godown: req.query.godown } } }
          ]
        }
      ];
    }
    if (req.query.fromDate || req.query.toDate) {
      whereClause.date = {};
      if (req.query.fromDate) {
        const fd = new Date(req.query.fromDate);
        if (!isNaN(fd.getTime())) whereClause.date.gte = fd;
      }
      if (req.query.toDate) {
        const rawTo = req.query.toDate.toString().trim();
        const td = rawTo.length === 10 ? new Date(`${rawTo}T23:59:59.999Z`) : new Date(rawTo);
        if (!isNaN(td.getTime())) whereClause.date.lte = td;
      }
    }
    if (req.query.searchQuery) {
      const sq = req.query.searchQuery;
      whereClause.OR = [
        { gcNumber: { contains: sq, mode: 'insensitive' } },
        { ewbNumber: { contains: sq, mode: 'insensitive' } },
        { consignor: { name: { contains: sq, mode: 'insensitive' } } },
        { consignee: { name: { contains: sq, mode: 'insensitive' } } },
        { gdm: { vehicle: { vehicleNumber: { contains: sq, mode: 'insensitive' } } } }
      ];
    }
    
    const registerFilters = gcRegisterFilters(req.query);
    if (registerFilters.length > 0) {
      whereClause.AND = [...(whereClause.AND || []), ...registerFilters];
    }

    if (page) {
      const skip = (page - 1) * limit;
      const [gcs, total] = await Promise.all([
        prisma.gC.findMany({ 
          where: whereClause,
          orderBy: { id: 'desc' },
          skip,
          take: limit,
          relationLoadStrategy: 'join',
          include: { 
            consignor: { select: { id: true, name: true, city: true, gstin: true, phone: true } }, 
            consignee: { select: { id: true, name: true, city: true, gstin: true, phone: true } }, 
            goods: true, 
            gdm: { select: { id: true, gdmNumber: true, vehicle: { select: { vehicleNumber: true } } } }, 
            trackingLogs: { orderBy: { timestamp: 'desc' } } 
          }
        }),
        prisma.gC.count({ where: whereClause })
      ]);
      const result = { data: gcs, total, page, totalPages: Math.ceil(total / limit) };
      if (req.query.summary === '1') result.summary = await gcSummary(prisma, whereClause, total);
      return res.json(result);
    }
    
    // Legacy behavior
    const gcs = await prisma.gC.findMany({ 
      where: whereClause,
      orderBy: { id: 'desc' },
      take: limit,
      relationLoadStrategy: 'join',
      include: {
        consignor: { select: { id: true, name: true, city: true, gstin: true, phone: true } },
        consignee: { select: { id: true, name: true, city: true, gstin: true, phone: true } },
        goods: true,
        gdm: {
          select: { id: true, gdmNumber: true, vehicle: { select: { vehicleNumber: true } } }
        },
        trackingLogs: {
          orderBy: { timestamp: 'desc' }
        }
      }
    });
    res.json(gcs);
  } catch (error) {
    console.error("GET /api/gcs failed:", error);
    res.status(500).json({ error: 'Failed to fetch GCs' });
  }
});

app.get('/api/gcs/:gcNumber', async (req, res) => {
  try {
    const gcNumberParam = req.params.gcNumber;
    let branchFilter = req.query.branch || req.headers['x-branch-id'];
    if (req.user && req.user.role !== 'admin') branchFilter = req.user.branch;
    const branchWhere = (branchFilter && branchFilter !== 'ALL') ? { branch: branchFilter } : {};
    const gcInclude = {
      consignor: true,
      consignee: true,
      goods: true,
      gdm: { include: { vehicle: true } },
    };
    
    // Support batch fetching for comma-separated GC numbers
    const fyWhere = req.query.financialYear ? { financialYear: String(req.query.financialYear).trim() } : {};
    if (gcNumberParam.includes(',')) {
      const gcNumbers = gcNumberParam.split(',').map(n => n.trim()).filter(Boolean);
      const gcs = await prisma.gC.findMany({
        where: { ...branchWhere, ...fyWhere, gcNumber: { in: gcNumbers } },
        include: gcInclude,
        orderBy: [{ gcNumber: 'asc' }, { id: 'desc' }]
      });
      return res.json(gcs);
    }
    
    // Single fetching (latest FY first if duplicated across years)
    const gc = await prisma.gC.findFirst({
      where: { ...branchWhere, ...fyWhere, gcNumber: gcNumberParam },
      include: gcInclude,
      orderBy: { id: 'desc' }
    });
    if (!gc) return res.status(404).json({ error: 'GC not found' });
    res.json(gc);
  } catch (error) {
    console.error("GET GC Error:", error);
    res.status(500).json({ error: 'Failed to fetch GC: ' + error.message });
  }
});

app.put('/api/gcs/:id/freight', async (req, res) => {
  try {
    const { freightFixed, freightType, freightRate, freightTotal, advancePaid, balanceFreight, freightNote } = req.body;
    const parseNum = (v) => (v !== undefined && v !== null && v !== '' && !isNaN(parseFloat(v))) ? Math.max(0, parseFloat(v)) : 0;
    const rate = parseNum(freightRate);
    const total = parseNum(freightTotal);
    let adv = parseNum(advancePaid);
    let bal = parseNum(balanceFreight);
    const ft = (freightType || '').trim();
    if (ft === 'Paid') {
      adv = total;
      bal = 0;
    } else {
      if (adv > total) adv = total;
      bal = Math.max(0, total - adv);
    }
    
    const existingGc = await prisma.gC.findUnique({
      where: { id: parseInt(req.params.id) },
      select: { gcNumber: true, freightTotal: true, freightType: true }
    });

    const gc = await prisma.gC.update({
      where: { id: parseInt(req.params.id) },
      data: {
        freightFixed,
        freightType,
        freightRate: rate,
        freightTotal: total,
        advancePaid: adv,
        balanceFreight: bal,
        freightNote
      }
    });

    if (existingGc) {
      const oldTotal = parseFloat(existingGc.freightTotal || 0);
      if (oldTotal > 0 && total < oldTotal) {
        const drop = (oldTotal - total).toFixed(0);
        insertAuditLog(req, 'FREIGHT_REDUCED', 'GCS', existingGc.gcNumber, `Freight reduced on ${existingGc.gcNumber}: ₹${oldTotal} → ₹${total} (-₹${drop})`);
      } else if (oldTotal !== total) {
        insertAuditLog(req, 'FREIGHT_UPDATED', 'GCS', existingGc.gcNumber, `Freight updated on ${existingGc.gcNumber}: ₹${oldTotal} → ₹${total} (${ft || existingGc.freightType})`);
      }
    }
    res.json(gc);
  } catch (error) {
    res.status(500).json({ error: 'Failed to update GC Freight' });
  }
});

app.put('/api/gcs/:id/ewb', async (req, res) => {
  try {
    const { privateMark } = req.body;
    const gcId = parseInt(req.params.id);
    
    // Fetch the old GC first to preserve the old E-Way Bill
    const oldGc = await prisma.gC.findUnique({ where: { id: gcId } });
    
    const gc = await prisma.gC.update({
      where: { id: gcId },
      data: { privateMark }
    });
    
    // Log the change so we never lose the old EWB history!
    if (oldGc && oldGc.privateMark && oldGc.privateMark !== privateMark) {
      await prisma.gcTrackingLog.create({
        data: {
          gcId: gcId,
          actionType: 'EWB_REGENERATED',
          description: `E-Way Bill automatically regenerated. Old EWB: ${oldGc.privateMark} -> New EWB: ${privateMark}`,
          metaData: { oldEwb: oldGc.privateMark, newEwb: privateMark }
        }
      });
    }

    res.json(gc);
  } catch (error) {
    res.status(500).json({ error: error.message });
  }
});

function recalculateAndValidateGcFinancials(gcData, goods) {
  const freightRate = Math.max(0, parseFloat(gcData.freightRate) || 0);
  let freightTotal = Math.max(0, parseFloat(gcData.freightTotal) || 0);
  let advancePaid = Math.max(0, parseFloat(gcData.advancePaid) || 0);
  let balanceFreight = Math.max(0, parseFloat(gcData.balanceFreight) || 0);

  // If per-article rate is configured, auto-calculate if freightTotal was unset
  if (gcData.freightFixed === 'No' && Array.isArray(goods) && goods.length > 0) {
    const totalArticles = goods.reduce((sum, item) => sum + (parseInt(item.articles || item.articleCount) || 0), 0);
    if (freightRate > 0 && freightTotal === 0) {
      freightTotal = totalArticles * freightRate;
    }
  }

  const freightType = (gcData.freightType || '').trim();
  if (freightType === 'Paid') {
    advancePaid = freightTotal;
    balanceFreight = 0;
  } else {
    // To Pay / T.B.B. / Billed — preserve intentional partial advance if entered
    if (advancePaid > freightTotal) {
      advancePaid = freightTotal;
    }
    balanceFreight = Math.max(0, freightTotal - advancePaid);
  }

  gcData.freightRate = freightRate;
  gcData.freightTotal = freightTotal;
  gcData.advancePaid = advancePaid;
  gcData.balanceFreight = balanceFreight;
  if (gcData.invoiceValue) gcData.invoiceValue = Math.max(0, parseFloat(gcData.invoiceValue) || 0);
  if (gcData.date) gcData.date = new Date(gcData.date);
  if (gcData.invoiceDate) gcData.invoiceDate = new Date(gcData.invoiceDate);
  return gcData;
}

function validateEwbCompanyMatch(gcNumber, ewbRawData) {
  const num = String(gcNumber || '').trim().toUpperCase();
  const gcCompany = num.startsWith('BELL-') ? 'BELL' : (num.startsWith('AP-') ? 'AP' : null);
  if (!gcCompany || !ewbRawData || typeof ewbRawData !== 'object') return null;

  const apGstin = (process.env.WHITEBOOKS_GSTIN || process.env.TRANSPORTER_GSTIN || '33AADHP9192F1Z0').trim().toUpperCase();
  const bellGstin = (process.env.BELL_WHITEBOOKS_GSTIN || '33AGKPK2374D1ZN').trim().toUpperCase();

  let ewbCompany = null;
  const reassigned = String(ewbRawData.reassignedTo || '').trim().toUpperCase();
  if (reassigned === 'AP' || reassigned === 'BELL') {
    ewbCompany = reassigned;
  } else {
    const tId = String(ewbRawData.transporterId || '').trim().toUpperCase();
    if (tId && tId === bellGstin) ewbCompany = 'BELL';
    else if (tId && tId === apGstin) ewbCompany = 'AP';
    else {
      const det = String(ewbRawData.detectedCompany || ewbRawData.company || '').trim().toUpperCase();
      if (det === 'B' || det === 'BELL') ewbCompany = 'BELL';
      else if (det === 'A' || det === 'AP') ewbCompany = 'AP';
    }
  }

  if (ewbCompany && ewbCompany !== gcCompany) {
    return `E-Way Bill belongs to ${ewbCompany} (not ${gcCompany}). Switch GC company to ${ewbCompany} or Reassign Transporter to ${gcCompany} first.`;
  }
  return null;
}

function normalizeIndianMobile(raw) {
  const digits = String(raw || '').replace(/\D/g, '');
  if (!digits) return '';
  if (digits.length === 12 && digits.startsWith('91')) return digits.slice(2);
  if (digits.length === 11 && digits.startsWith('0')) return digits.slice(1);
  return digits;
}

async function recordPartyDeliveryPhone(partyModel, partyId, rawPhone) {
  const clean = normalizeIndianMobile(rawPhone);
  if (!partyId || !/^[6-9]\d{9}$/.test(clean)) return;
  try {
    const party = await partyModel.findUnique({ where: { id: partyId }, select: { deliveryPhones: true } });
    if (!party) return;
    const prev = Array.isArray(party.deliveryPhones) ? party.deliveryPhones.map((x) => String(x).trim()).filter(Boolean) : [];
    const next = [clean, ...prev.filter((p) => p !== clean)].slice(0, 10);
    await partyModel.update({ where: { id: partyId }, data: { deliveryPhones: next } });
  } catch (e) {
    console.error('Failed to record delivery phone:', e.message);
  }
}

async function resolveOrCreateOwnUseParty(partyModel, { partyId, displayName, city, phone, gstin, branch }) {
  const cleanName = String(displayName || '').trim();
  const cleanCity = String(city || '').trim().toUpperCase();
  const cleanPhone = normalizeIndianMobile(phone);
  const cleanGstinRaw = String(gstin || '').trim().toUpperCase();
  const cleanGstin = (cleanGstinRaw.length === 15 && cleanGstinRaw !== 'URP') ? cleanGstinRaw : '';
  const parsedId = partyId ? parseInt(partyId, 10) : null;

  if (parsedId && Number.isInteger(parsedId)) {
    if (cleanName) {
      try {
        const existing = await partyModel.findUnique({
          where: { id: parsedId },
          select: { name: true, tradeNames: true },
        });
        if (existing && existing.name.trim().toUpperCase() !== cleanName.toUpperCase()) {
          const prevAliases = Array.isArray(existing.tradeNames)
            ? existing.tradeNames.map((t) => String(t).trim()).filter(Boolean)
            : [];
          if (!prevAliases.some((a) => a.toUpperCase() === cleanName.toUpperCase())) {
            await partyModel.update({
              where: { id: parsedId },
              data: { tradeNames: [...prevAliases, cleanName].slice(0, 20) },
            });
          }
        }
      } catch (e) {
        console.error('Failed to append alias name:', e.message);
      }
    }
    return parsedId;
  }

  if (!cleanName) return null;

  try {
    if (cleanGstin) {
      const matchedByGstin = await partyModel.findFirst({
        where: { gstin: { equals: cleanGstin, mode: 'insensitive' }, isActive: true },
        select: { id: true },
      });
      if (matchedByGstin) return matchedByGstin.id;
    }

    const matchedByName = await partyModel.findFirst({
      where: { name: { equals: cleanName, mode: 'insensitive' }, isActive: true },
      select: { id: true, gstin: true },
    });
    if (matchedByName) {
      if (cleanGstin && (!matchedByName.gstin || String(matchedByName.gstin).trim().toUpperCase() === 'URP')) {
        await partyModel.update({
          where: { id: matchedByName.id },
          data: { gstin: cleanGstin, migrationType: 'GST', group: null },
        });
      }
      return matchedByName.id;
    }

    if (/^[6-9]\d{9}$/.test(cleanPhone)) {
      const matchedByPhone = await partyModel.findFirst({
        where: {
          isActive: true,
          OR: [
            { phone: { endsWith: cleanPhone } },
            { deliveryPhones: { array_contains: [cleanPhone] } },
          ],
        },
        select: { id: true, name: true, tradeNames: true },
      });
      if (matchedByPhone) {
        if (matchedByPhone.name.trim().toUpperCase() !== cleanName.toUpperCase()) {
          const prevAliases = Array.isArray(matchedByPhone.tradeNames)
            ? matchedByPhone.tradeNames.map((t) => String(t).trim()).filter(Boolean)
            : [];
          if (!prevAliases.some((a) => a.toUpperCase() === cleanName.toUpperCase())) {
            await partyModel.update({
              where: { id: matchedByPhone.id },
              data: { tradeNames: [...prevAliases, cleanName].slice(0, 20) },
            });
          }
        }
        return matchedByPhone.id;
      }
    }

    const created = await partyModel.create({
      data: {
        name: cleanName.toUpperCase(),
        city: cleanCity || null,
        gstin: cleanGstin || null,
        deliveryPhones: /^[6-9]\d{9}$/.test(cleanPhone) ? [cleanPhone] : [],
        group: cleanGstin ? null : 'OWN_USE',
        migrationType: cleanGstin ? 'GST' : 'URP',
        branch: branch || 'MAIN',
      },
      select: { id: true },
    });
    return created.id;
  } catch (e) {
    console.error('Failed to auto-create Own Use party:', e.message);
    return null;
  }
}

app.post('/api/gcs', async (req, res) => {
  try {
    let { goods, consignorGstin, consigneeGstin, consignorAddressPreview, consigneeAddressPreview, branch = 'MAIN', ...gcData } = req.body;
    if (req.user && req.user.role !== 'admin') branch = req.user.branch;

    // Hard server-side guard: block saving a BELL EWB under AP (or vice versa)
    const ewbMismatchErr = validateEwbCompanyMatch(gcData.gcNumber, gcData.ewbRawData);
    if (ewbMismatchErr) {
      insertAuditLog(req, 'BLOCKED_EWB_MISMATCH', 'GCS', gcData.gcNumber || 'NEW', `${ewbMismatchErr} (EWB: ${gcData.ewbNumber || 'N/A'})`);
      return res.status(400).json({ error: ewbMismatchErr });
    }

    // Enforce mandatory Godown (1-8 or FACTORY) on every new GC
    const topGodown = (gcData.godown || '').toString().trim();
    const normalizedGoods = Array.isArray(goods) ? goods.map(item => ({
      ...item,
      godown: (item.godown || '').toString().trim() || topGodown,
    })) : [];
    const hasMissingItemGodown = normalizedGoods.some(item => !item.godown);
    if ((!topGodown && normalizedGoods.length === 0) || hasMissingItemGodown) {
      return res.status(400).json({ error: 'Godown (1-8 or FACTORY) is mandatory for every GC.' });
    }
    const distinctGodowns = [...new Set(normalizedGoods.map(i => i.godown).filter(Boolean))];
    if (distinctGodowns.length > 0) {
      gcData.godown = distinctGodowns.join(', ');
    }

    // Normalize Transhipment fields
    const isTranshipment = gcData.isTranshipment === true || gcData.isTranshipment === 'true';
    const transhipmentHub = isTranshipment ? (gcData.transhipmentHub || '').toString().trim().toUpperCase() : null;
    const transhipmentTransport = isTranshipment ? ((gcData.transhipmentTransport || '').toString().trim() || null) : null;
    if (isTranshipment && !transhipmentHub) {
      return res.status(400).json({ error: 'Transhipment Hub / Via City is required when Transhipment is enabled.' });
    }
    gcData.isTranshipment = isTranshipment;
    gcData.transhipmentHub = transhipmentHub;
    gcData.transhipmentTransport = transhipmentTransport;

    // Apply strict server-side calculation & consistency rules
    recalculateAndValidateGcFinancials(gcData, normalizedGoods);

    gcData.financialYear = (gcData.financialYear || getFinancialYear(gcData.date)).toString().trim();
    gcData.senderDisplayName = (gcData.senderDisplayName || '').toString().trim() || null;
    gcData.senderCity = (gcData.senderCity || '').toString().trim().toUpperCase() || null;
    gcData.receiverDisplayName = (gcData.receiverDisplayName || '').toString().trim() || null;
    gcData.receiverCity = (gcData.receiverCity || '').toString().trim().toUpperCase() || null;

    if (!gcData.consignorId && gcData.senderDisplayName) {
      gcData.consignorId = await resolveOrCreateOwnUseParty(prisma.consignor, {
        partyId: null,
        displayName: gcData.senderDisplayName,
        city: gcData.senderCity,
        phone: gcData.senderContactPhone,
        gstin: consignorGstin,
        branch,
      });
    } else if (gcData.consignorId && gcData.senderDisplayName) {
      await resolveOrCreateOwnUseParty(prisma.consignor, {
        partyId: gcData.consignorId,
        displayName: gcData.senderDisplayName,
      });
    }

    if (!gcData.consigneeId && gcData.receiverDisplayName) {
      gcData.consigneeId = await resolveOrCreateOwnUseParty(prisma.consignee, {
        partyId: null,
        displayName: gcData.receiverDisplayName,
        city: gcData.receiverCity,
        phone: gcData.receiverContactPhone,
        gstin: consigneeGstin,
        branch,
      });
    } else if (gcData.consigneeId && gcData.receiverDisplayName) {
      await resolveOrCreateOwnUseParty(prisma.consignee, {
        partyId: gcData.consigneeId,
        displayName: gcData.receiverDisplayName,
      });
    }

    const gc = await prisma.gC.create({
      data: {
        ...gcData,
        branch,
        goods: {
          create: normalizedGoods.map(item => ({
            articleCount: item.articles ? parseInt(item.articles) : null,
            units: item.units,
            hsn: item.hsn,
            godown: item.godown,
            description: item.description,
            weight: item.weight ? parseFloat(item.weight) : null,
            rate: item.rate ? parseFloat(item.rate) : null,
            amount: item.amount ? parseFloat(item.amount) : null,
          }))
        },
        // Only claim a stored copy when there is one; the safeguard logs its own later.
        ...(gcData.ewbNumber && gcData.ewbRawData ? {
          trackingLogs: {
            create: [{
              actionType: 'EWB_FETCHED',
              description: `E-Way Bill ${gcData.ewbNumber} fetched and raw data securely stored.`,
              metaData: gcData.ewbRawData
            }]
          }
        } : {})
      },
      include: {
        goods: true,
        consignor: true,
        consignee: true,
        trackingLogs: true
      }
    });
    if (gc.consignorId && gc.senderContactPhone) {
      await recordPartyDeliveryPhone(prisma.consignor, gc.consignorId, gc.senderContactPhone);
    }
    if (gc.consigneeId && gc.receiverContactPhone) {
      await recordPartyDeliveryPhone(prisma.consignee, gc.consigneeId, gc.receiverContactPhone);
    }
    res.json(gc);
    ewbSafeguard.check(gc.id); // not awaited: saving never waits for NIC
  } catch (error) {
    console.error("Error creating GC:", error);
    if (error.code === 'P2002') {
      return res.status(400).json({ error: `GC Number ${req.body.gcNumber} already exists. Please use a unique number.` });
    }
    res.status(500).json({ error: error.message || 'Failed to create GC' });
  }
});

app.put('/api/gcs/:id', async (req, res) => {
  try {
    const { goods, consignorId, consigneeId, consignorGstin, consigneeGstin, consignorAddressPreview, consigneeAddressPreview, ...gcData } = req.body;

    // Hard server-side guard: block saving a BELL EWB under AP (or vice versa)
    const ewbMismatchErr = validateEwbCompanyMatch(gcData.gcNumber, gcData.ewbRawData);
    if (ewbMismatchErr) {
      insertAuditLog(req, 'BLOCKED_EWB_MISMATCH', 'GCS', gcData.gcNumber || 'NEW', `${ewbMismatchErr} (EWB: ${gcData.ewbNumber || 'N/A'})`);
      return res.status(400).json({ error: ewbMismatchErr });
    }
    
    const topGodown = (gcData.godown || '').toString().trim();
    const normalizedGoods = Array.isArray(goods) ? goods.map(item => ({
      ...item,
      godown: (item.godown || '').toString().trim() || topGodown,
    })) : [];
    const hasMissingItemGodown = normalizedGoods.some(item => !item.godown);
    if ((!topGodown && normalizedGoods.length === 0) || hasMissingItemGodown) {
      return res.status(400).json({ error: 'Godown (1-8 or FACTORY) is mandatory for every GC.' });
    }
    const distinctGodowns = [...new Set(normalizedGoods.map(i => i.godown).filter(Boolean))];
    if (distinctGodowns.length > 0) {
      gcData.godown = distinctGodowns.join(', ');
    }

    // Normalize Transhipment fields
    const isTranshipment = gcData.isTranshipment === true || gcData.isTranshipment === 'true';
    const transhipmentHub = isTranshipment ? (gcData.transhipmentHub || '').toString().trim().toUpperCase() : null;
    const transhipmentTransport = isTranshipment ? ((gcData.transhipmentTransport || '').toString().trim() || null) : null;
    if (isTranshipment && !transhipmentHub) {
      return res.status(400).json({ error: 'Transhipment Hub / Via City is required when Transhipment is enabled.' });
    }
    gcData.isTranshipment = isTranshipment;
    gcData.transhipmentHub = transhipmentHub;
    gcData.transhipmentTransport = transhipmentTransport;

    // Apply strict server-side calculation & consistency rules
    recalculateAndValidateGcFinancials(gcData, normalizedGoods);

    gcData.financialYear = (gcData.financialYear || getFinancialYear(gcData.date)).toString().trim();
    gcData.senderDisplayName = (gcData.senderDisplayName || '').toString().trim() || null;
    gcData.senderCity = (gcData.senderCity || '').toString().trim().toUpperCase() || null;
    gcData.receiverDisplayName = (gcData.receiverDisplayName || '').toString().trim() || null;
    gcData.receiverCity = (gcData.receiverCity || '').toString().trim().toUpperCase() || null;

    const prevGc = await prisma.gC.findUnique({
      where: { id: parseInt(req.params.id) },
      select: { gcNumber: true, freightTotal: true, type: true, branch: true, ewbNumber: true }
    });

    const resolvedConsignorId = await resolveOrCreateOwnUseParty(prisma.consignor, {
      partyId: consignorId,
      displayName: gcData.senderDisplayName,
      city: gcData.senderCity,
      phone: gcData.senderContactPhone,
      gstin: consignorGstin,
      branch: prevGc?.branch || 'MAIN',
    });
    const resolvedConsigneeId = await resolveOrCreateOwnUseParty(prisma.consignee, {
      partyId: consigneeId,
      displayName: gcData.receiverDisplayName,
      city: gcData.receiverCity,
      phone: gcData.receiverContactPhone,
      gstin: consigneeGstin,
      branch: prevGc?.branch || 'MAIN',
    });

    const gc = await prisma.gC.update({
      where: { id: parseInt(req.params.id) },
      data: {
        ...applyGcEditRules(gcData, prevGc, Prisma.DbNull),
        ...(resolvedConsignorId ? { consignor: { connect: { id: resolvedConsignorId } } } : {}),
        ...(resolvedConsigneeId ? { consignee: { connect: { id: resolvedConsigneeId } } } : {}),
        goods: {
          deleteMany: {}, // Delete all existing goods for this GC
          create: normalizedGoods.map(item => ({
            articleCount: item.articles ? parseInt(item.articles) : null,
            units: item.units,
            hsn: item.hsn,
            godown: item.godown,
            description: item.description,
            weight: item.weight ? parseFloat(item.weight) : null,
            rate: item.rate ? parseFloat(item.rate) : null,
            amount: item.amount ? parseFloat(item.amount) : null,
          }))
        }
      },
      include: {
        goods: true,
        consignor: true,
        consignee: true
      }
    });
    if (gc.consignorId && gc.senderContactPhone) {
      await recordPartyDeliveryPhone(prisma.consignor, gc.consignorId, gc.senderContactPhone);
    }
    if (gc.consigneeId && gc.receiverContactPhone) {
      await recordPartyDeliveryPhone(prisma.consignee, gc.consigneeId, gc.receiverContactPhone);
    }
    if (prevGc) {
      const oldTotal = parseFloat(prevGc.freightTotal || 0);
      const newTotal = parseFloat(gc.freightTotal || 0);
      if (oldTotal > 0 && newTotal < oldTotal) {
        const drop = (oldTotal - newTotal).toFixed(0);
        insertAuditLog(req, 'FREIGHT_REDUCED', 'GCS', prevGc.gcNumber, `Freight reduced on ${prevGc.gcNumber}: ₹${oldTotal} → ₹${newTotal} (-₹${drop})`);
      }
    }
    res.json(gc);
    const numberChanged = String(gc.ewbNumber ?? '').trim() !== String(prevGc?.ewbNumber ?? '').trim();
    ewbSafeguard.check(gc.id, { numberChanged });
  } catch (error) {
    console.error("Error updating GC:", error);
    if (error.code === 'P2002') {
      return res.status(400).json({ error: `GC Number ${req.body.gcNumber} already exists.` });
    }
    res.status(500).json({ error: error.message || 'Failed to update GC' });
  }
});

// --- REPORTS ENDPOINTS ---
app.get('/api/reports/aggregations', async (req, res) => {
  try {
    let { branch, fromDate, toDate } = req.query;
    if (req.user && req.user.role !== 'admin') branch = req.user.branch;
    const whereClause = {};
    if (branch && branch !== 'ALL') whereClause.branch = branch;
    if (fromDate || toDate) {
      whereClause.date = {};
      if (fromDate) {
        const fd = new Date(fromDate);
        if (!isNaN(fd.getTime())) whereClause.date.gte = fd;
      }
      if (toDate) {
        const rawTo = toDate.toString().trim();
        const td = rawTo.length === 10 ? new Date(`${rawTo}T23:59:59.999Z`) : new Date(rawTo);
        if (!isNaN(td.getTime())) whereClause.date.lte = td;
      }
    }

    // Since SQLite/Prisma doesn't natively support full complex cross-table aggregations easily without raw queries,
    // and we want this to be fast, we will fetch the minimal necessary fields and group in JS.
    // NOTE: If data is massive (1M+ rows), you would use prisma.$queryRaw for pure DB aggregation.
    // For typical 10-50k rows ERP usage, doing minimal select and JS group by is practically instant.
    
    const [allGcs, allGdms] = await Promise.all([
      prisma.gC.findMany({
        where: whereClause,
        select: {
          freightTotal: true,
          consignor: { select: { name: true } },
          consignee: { select: { name: true } },
          goods: { select: { weight: true } }
        }
      }),
      prisma.gDM.findMany({
        where: whereClause,
        select: {
          advanceAmount: true,
          balanceAmount: true,
          vehicle: { select: { vehicleNumber: true } }
        }
      })
    ]);

    const consignorMap = {};
    const consigneeMap = {};
    allGcs.forEach(gc => {
      const cnor = gc.consignor?.name || 'Unknown';
      if (!consignorMap[cnor]) consignorMap[cnor] = { Name: cnor, TotalGCs: 0, TotalWeight: 0, TotalFreight: 0 };
      consignorMap[cnor].TotalGCs += 1;
      consignorMap[cnor].TotalFreight += parseFloat(gc.freightTotal || 0);
      gc.goods.forEach(g => { consignorMap[cnor].TotalWeight += parseFloat(g.weight || 0); });

      const cnee = gc.consignee?.name || 'Unknown';
      if (!consigneeMap[cnee]) consigneeMap[cnee] = { Name: cnee, TotalGCs: 0, TotalWeight: 0, TotalFreight: 0 };
      consigneeMap[cnee].TotalGCs += 1;
      consigneeMap[cnee].TotalFreight += parseFloat(gc.freightTotal || 0);
      gc.goods.forEach(g => { consigneeMap[cnee].TotalWeight += parseFloat(g.weight || 0); });
    });

    const vehicleMap = {};
    allGdms.forEach(gdm => {
      const veh = gdm.vehicle?.vehicleNumber || 'Unknown';
      if (!vehicleMap[veh]) vehicleMap[veh] = { Vehicle: veh, TotalTrips: 0, TotalAdvance: 0, TotalBalance: 0 };
      vehicleMap[veh].TotalTrips += 1;
      vehicleMap[veh].TotalAdvance += parseFloat(gdm.advanceAmount || 0);
      vehicleMap[veh].TotalBalance += parseFloat(gdm.balanceAmount || 0);
    });

    res.json({
      consignors: Object.values(consignorMap),
      consignees: Object.values(consigneeMap),
      vehicles: Object.values(vehicleMap)
    });
  } catch (error) {
    console.error("Aggregation Error:", error);
    res.status(500).json({ error: 'Failed to generate aggregations' });
  }
});

// --- GDM ENDPOINTS ---
app.get('/api/gdms/next-number', async (req, res) => {
  try {
    const branch = req.query.branch || 'MAIN';
    const mode = req.query.mode || 'A'; // 'A' or 'B'
    const financialYear = (req.query.financialYear || getFinancialYear(new Date())).toString().trim();
    const prefix = mode === 'A' ? 'AP-' : 'BELL-';
    const fyFilter = financialYear === '2026-2027'
      ? { OR: [{ financialYear }, { financialYear: null }] }
      : { financialYear };

    const gdms = await prisma.gDM.findMany({
      where: {
        branch,
        gdmNumber: { startsWith: prefix },
        ...fyFilter,
      },
      select: { gdmNumber: true }
    });

    if (gdms.length === 0) {
      return res.json({ nextNumber: '1001' });
    }

    let maxNumber = 1000;
    for (const gdm of gdms) {
      const numStr = gdm.gdmNumber.replace(prefix, '');
      const num = parseInt(numStr, 10);
      if (!isNaN(num) && num > maxNumber) {
        maxNumber = num;
      }
    }

    res.json({ nextNumber: (maxNumber + 1).toString() });
  } catch (error) {
    console.error("Error calculating next GDM number:", error);
    res.status(500).json({ error: 'Failed to calculate next GDM number' });
  }
});

app.get('/api/gdms', async (req, res) => {
  try {
    let branch = req.query.branch || 'MAIN';
    if (req.user && req.user.role !== 'admin') branch = req.user.branch;
    const limit = req.query.limit ? parseInt(req.query.limit) : undefined;
    const page = req.query.page ? parseInt(req.query.page) : undefined;

    const whereClause = {};
    if (branch !== 'ALL') {
      whereClause.branch = branch;
    }
    if (req.query.status) {
      whereClause.status = req.query.status;
    }
    if (req.query.fromDate || req.query.toDate) {
      whereClause.date = {};
      if (req.query.fromDate) {
        const fd = new Date(req.query.fromDate);
        if (!isNaN(fd.getTime())) whereClause.date.gte = fd;
      }
      if (req.query.toDate) {
        const rawTo = req.query.toDate.toString().trim();
        const td = rawTo.length === 10 ? new Date(`${rawTo}T23:59:59.999Z`) : new Date(rawTo);
        if (!isNaN(td.getTime())) whereClause.date.lte = td;
      }
    }
    if (req.query.searchQuery) {
      const sq = req.query.searchQuery;
      whereClause.OR = [
        { gdmNumber: { contains: sq, mode: 'insensitive' } },
        { vehicle: { vehicleNumber: { contains: sq, mode: 'insensitive' } } },
        { driverName: { contains: sq, mode: 'insensitive' } },
        { destination: { contains: sq, mode: 'insensitive' } },
        { toName: { contains: sq, mode: 'insensitive' } }
      ];
    }

    if (page) {
      const skip = (page - 1) * limit;
      const [gdms, total] = await Promise.all([
        prisma.gDM.findMany({ 
          where: whereClause,
          orderBy: { id: 'desc' },
          skip,
          take: limit,
          relationLoadStrategy: 'join',
          include: {
            vehicle: { select: { id: true, vehicleNumber: true } },
            gcs: { 
              include: { 
                consignor: { select: { name: true, city: true } }, 
                consignee: { select: { name: true, city: true } }, 
                goods: true 
              } 
            }
          }
        }),
        prisma.gDM.count({ where: whereClause })
      ]);
      const result = { data: gdms, total, page, totalPages: Math.ceil(total / limit) };
      if (req.query.summary === '1') result.summary = await gdmSummary(prisma, whereClause, total);
      return res.json(result);
    }

    // Legacy behavior
    const gdms = await prisma.gDM.findMany({
      where: whereClause,
      orderBy: { id: 'desc' },
      take: limit || 50,
      relationLoadStrategy: 'join',
      include: {
        vehicle: { select: { id: true, vehicleNumber: true } },
        gcs: {
          include: {
            consignor: { select: { name: true, city: true } },
            consignee: { select: { name: true, city: true } },
            goods: true
          }
        }
      }
    });
    res.json(gdms);
  } catch (error) {
    console.error("GET /api/gdms failed:", error);
    res.status(500).json({ error: 'Failed to fetch GDMs' });
  }
});

app.get('/api/gdms/:gdmNumber', async (req, res, next) => {
  if (req.params.gdmNumber === 'pending-cewb') return next();
  try {
    const gdmNumberParam = req.params.gdmNumber;
    let branchFilter = req.query.branch || req.headers['x-branch-id'];
    if (req.user && req.user.role !== 'admin') branchFilter = req.user.branch;
    const branchWhere = (branchFilter && branchFilter !== 'ALL') ? { branch: branchFilter } : {};
    
    // Support batch fetching for comma-separated GDM numbers
    if (gdmNumberParam.includes(',')) {
      const gdmNumbers = gdmNumberParam.split(',').map(n => n.trim()).filter(Boolean);
      const gdms = await prisma.gDM.findMany({
        where: { ...branchWhere, gdmNumber: { in: gdmNumbers } },
        include: {
          vehicle: true,
          gcs: {
            orderBy: [{ gdmOrder: 'asc' }, { id: 'asc' }],
            include: {
              consignor: true,
              consignee: true,
              goods: true
            }
          }
        },
        orderBy: { gdmNumber: 'asc' }
      });
      return res.json(gdms);
    }
    
    // Single fetching (latest FY first if duplicated across years)
    const fyWhere = req.query.financialYear ? { financialYear: String(req.query.financialYear).trim() } : {};
    let gdm = await prisma.gDM.findFirst({
      where: { ...branchWhere, ...fyWhere, gdmNumber: gdmNumberParam },
      orderBy: { id: 'desc' },
      include: {
        vehicle: true,
        gcs: {
          orderBy: [{ gdmOrder: 'asc' }, { id: 'asc' }],
          include: {
            consignor: true,
            consignee: true,
            goods: true
          }
        }
      }
    });

    if (!gdm && !isNaN(gdmNumberParam)) {
      gdm = await prisma.gDM.findFirst({
        where: {
          ...branchWhere,
          ...fyWhere,
          OR: [{ gdmNumber: `AP-${gdmNumberParam}` }, { gdmNumber: `BELL-${gdmNumberParam}` }]
        },
        orderBy: { id: 'desc' },
        include: {
          vehicle: true,
          gcs: {
            orderBy: [{ gdmOrder: 'asc' }, { id: 'asc' }],
            include: { consignor: true, consignee: true, goods: true }
          }
        }
      });
    }

    if (!gdm) return res.status(404).json({ error: 'GDM not found' });
    res.json(gdm);
  } catch (error) {
    res.status(500).json({ error: 'Failed to fetch GDM' });
  }
});

app.post('/api/gdms', async (req, res) => {
  try {
    let {
      gdmNumber, financialYear, date, time, vehicleId, driverName, driverPhone, startKm, 
      transportThrough, supplierName, supplierPhone,
      destination, fromLocation, toName, deliveryAt, memoAmount, advanceAmount, balanceAmount, gcIds, branch = 'MAIN', dlData, status
    } = req.body;
    if (req.user && req.user.role !== 'admin') branch = req.user.branch;
    const resolvedFy = (financialYear || getFinancialYear(date)).toString().trim();

    // Auto-Build Driver Profile
    if (dlData && dlData.licenseNumber) {
      await prisma.driver.upsert({
        where: { licenseNumber: dlData.licenseNumber },
        update: {
          name: dlData.name || undefined,
          phone: dlData.phone || undefined,
          rto: dlData.rto,
          status: dlData.status,
          validityNt: dlData.validityNt,
          validityTr: dlData.validityTr,
          vehicleClasses: dlData.vehicleClasses,
          dob: dlData.dob,
        },
        create: {
          licenseNumber: dlData.licenseNumber,
          name: dlData.name || driverName || 'Unknown',
          phone: dlData.phone || driverPhone,
          rto: dlData.rto,
          status: dlData.status,
          validityNt: dlData.validityNt,
          validityTr: dlData.validityTr,
          vehicleClasses: dlData.vehicleClasses,
          dob: dlData.dob,
        }
      });
    }

    // 1. Create the GDM record
    const gdm = await prisma.gDM.create({
      data: {
        gdmNumber,
        branch,
        financialYear: resolvedFy,
        date: date ? new Date(date) : null,
        time: time || null,
        vehicleId: vehicleId ? parseInt(vehicleId) : null,
        driverName: driverName || null,
        driverPhone: driverPhone || null,
        startKm: startKm !== undefined && startKm !== "" ? parseInt(startKm) : null,
        transportThrough: transportThrough === 'Lorry Supplier' ? 'Lorry Supplier' : 'Direct',
        supplierName: transportThrough === 'Lorry Supplier' ? ((supplierName || '').toString().trim() || null) : null,
        supplierPhone: transportThrough === 'Lorry Supplier' ? ((supplierPhone || '').toString().trim() || null) : null,
        destination: destination ? normalizeCitySync(destination) : null,
        fromLocation: fromLocation ? normalizeCitySync(fromLocation) : null,
        toName: toName || null,
        deliveryAt: deliveryAt ? normalizeCitySync(deliveryAt) : null,
        memoAmount: memoAmount !== undefined && memoAmount !== "" ? parseFloat(memoAmount) : null,
        advanceAmount: advanceAmount !== undefined && advanceAmount !== "" ? parseFloat(advanceAmount) : null,
        balanceAmount: balanceAmount !== undefined && balanceAmount !== "" ? parseFloat(balanceAmount) : null,
        cewbNumber: req.body.cewbNumber || null,
        status: status || 'Created'
      }
    });

    // 2. Attach the selected GCs to this newly created GDM in exact entry order
    // Draft GDMs keep GC status unchanged; Dispatched/Created GDMs move non-Delivered GCs to 'In Transit'
    const isDraftGdm = (status || '').toString().toLowerCase() === 'draft';
    if (gcIds && gcIds.length > 0) {
      await prisma.$transaction(
        gcIds.map((id, idx) =>
          prisma.gC.update({
            where: { id: parseInt(id) },
            data: {
              gdmId: gdm.id,
              gdmOrder: idx,
              ...(isDraftGdm ? {} : { status: 'In Transit' })
            }
          })
        )
      );
    }

    res.json(gdm);
  } catch (error) {
    console.error("Error creating GDM:", error);
    if (error.code === 'P2002') {
      return res.status(400).json({ error: `GDM Number ${req.body.gdmNumber} already exists.` });
    }
    res.status(500).json({ error: error.message || 'Failed to create GDM' });
  }
});
// ==============================
// UPDATE GDM
// ==============================
app.put('/api/gdms/:id', async (req, res) => {
  try {
    const gdmId = parseInt(req.params.id);
    const { 
      date, time, vehicleId, driverName, driverPhone, startKm, 
      transportThrough, supplierName, supplierPhone,
      destination, fromLocation, toName, deliveryAt, memoAmount, advanceAmount, balanceAmount, gcIds, dlData, status
    } = req.body;

    // Auto-Build Driver Profile
    if (dlData && dlData.licenseNumber) {
      await prisma.driver.upsert({
        where: { licenseNumber: dlData.licenseNumber },
        update: {
          name: dlData.name || undefined,
          phone: dlData.phone || undefined,
          rto: dlData.rto,
          status: dlData.status,
          validityNt: dlData.validityNt,
          validityTr: dlData.validityTr,
          vehicleClasses: dlData.vehicleClasses,
          dob: dlData.dob,
        },
        create: {
          licenseNumber: dlData.licenseNumber,
          name: dlData.name || driverName || 'Unknown',
          phone: dlData.phone || driverPhone,
          rto: dlData.rto,
          status: dlData.status,
          validityNt: dlData.validityNt,
          validityTr: dlData.validityTr,
          vehicleClasses: dlData.vehicleClasses,
          dob: dlData.dob,
        }
      });
    }

    // 1. Update the GDM record
    const gdm = await prisma.gDM.update({
      where: { id: gdmId },
      data: {
        date: date ? new Date(date) : null,
        time: time || null,
        vehicleId: vehicleId ? parseInt(vehicleId) : null,
        driverName: driverName || null,
        driverPhone: driverPhone || null,
        startKm: startKm !== undefined && startKm !== "" ? parseInt(startKm) : null,
        transportThrough: transportThrough === 'Lorry Supplier' ? 'Lorry Supplier' : 'Direct',
        supplierName: transportThrough === 'Lorry Supplier' ? ((supplierName || '').toString().trim() || null) : null,
        supplierPhone: transportThrough === 'Lorry Supplier' ? ((supplierPhone || '').toString().trim() || null) : null,
        destination: destination ? normalizeCitySync(destination) : null,
        fromLocation: fromLocation ? normalizeCitySync(fromLocation) : null,
        toName: toName || null,
        deliveryAt: deliveryAt ? normalizeCitySync(deliveryAt) : null,
        memoAmount: memoAmount !== undefined && memoAmount !== "" ? parseFloat(memoAmount) : null,
        advanceAmount: advanceAmount !== undefined && advanceAmount !== "" ? parseFloat(advanceAmount) : null,
        balanceAmount: balanceAmount !== undefined && balanceAmount !== "" ? parseFloat(balanceAmount) : null,
        cewbNumber: req.body.cewbNumber || null,
        status: status || 'Created'
      }
    });

    // 2. Detach ONLY removed GCs (never wipe 'Delivered' status on retained GCs!)
    const incomingIds = Array.isArray(gcIds) ? gcIds.map(id => parseInt(id)) : [];
    const isDraftGdm = (status || '').toString().toLowerCase() === 'draft';
    await prisma.gC.updateMany({
      where: {
        gdmId: gdmId,
        ...(incomingIds.length > 0 ? { id: { notIn: incomingIds } } : {}),
        status: { not: 'Delivered' }
      },
      data: { gdmId: null, gdmOrder: null, status: 'Created' }
    });
    if (incomingIds.length === 0) {
      await prisma.gC.updateMany({
        where: { gdmId: gdmId },
        data: { gdmId: null, gdmOrder: null }
      });
    }

    // 3. Attach GCs in exact entry order while preserving any already-'Delivered' GCs
    if (incomingIds.length > 0) {
      const existingStatuses = await prisma.gC.findMany({
        where: { id: { in: incomingIds } },
        select: { id: true, status: true }
      });
      const deliveredSet = new Set(existingStatuses.filter(g => g.status === 'Delivered').map(g => g.id));
      await prisma.$transaction(
        incomingIds.map((id, idx) =>
          prisma.gC.update({
            where: { id },
            data: {
              gdmId: gdm.id,
              gdmOrder: idx,
              ...(!isDraftGdm && !deliveredSet.has(id) ? { status: 'In Transit' } : {})
            }
          })
        )
      );
    }

    res.json(gdm);
  } catch (error) {
    console.error("Error updating GDM:", error);
    res.status(500).json({ error: error.message || 'Failed to update GDM' });
  }
});

// ==============================
// E-WAY BILL ENDPOINTS (WhiteBooks Live GSP)
// ==============================

// Helper: Parse NIC E-Way Bill date strings like "17/12/2026 11:59:00 PM" or "17/12/2026 12.00:00 PM"
function parseNicDateTime(raw) {
  if (!raw || typeof raw !== 'string') return null;
  const cleaned = raw.trim().replace(/\./g, ':');
  const m = cleaned.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM)?)?$/i);
  if (!m) {
    const fallback = new Date(raw);
    return isNaN(fallback.getTime()) ? null : fallback;
  }
  const day = parseInt(m[1], 10);
  const month = parseInt(m[2], 10) - 1;
  const year = parseInt(m[3], 10);
  let hour = m[4] ? parseInt(m[4], 10) : 23;
  const min = m[5] ? parseInt(m[5], 10) : 59;
  const sec = m[6] ? parseInt(m[6], 10) : 0;
  const ampm = m[7] ? m[7].toUpperCase() : null;
  if (ampm === 'PM' && hour < 12) hour += 12;
  if (ampm === 'AM' && hour === 12) hour = 0;
  // Interpret NIC timestamps in IST (+05:30)
  const utcMs = Date.UTC(year, month, day, hour, min, sec) - (5.5 * 60 * 60 * 1000);
  return new Date(utcMs);
}

// Helper: Today's date in IST as DD/MM/YYYY for NIC API
function getTodayNicDateIST() {
  const istNow = new Date(Date.now() + 5.5 * 60 * 60 * 1000);
  const dd = String(istNow.getUTCDate()).padStart(2, '0');
  const mm = String(istNow.getUTCMonth() + 1).padStart(2, '0');
  const yyyy = istNow.getUTCFullYear();
  return `${dd}/${mm}/${yyyy}`;
}

// In-memory WhiteBooks NIC session timestamp cache (tokens last ~6h on WhiteBooks; refresh every 5h or on expiry)
const whitebooksAuthCache = new Map();

async function ensureWhitebooksSession(comp, { force = false } = {}) {
  const { gstin, username, password, clientId, clientSecret, email } = getWhitebooksAuth(comp);
  if (!username || !password) {
    return { ok: false, message: `Missing WhiteBooks username/password for ${comp}` };
  }
  const lastAuth = whitebooksAuthCache.get(comp) || 0;
  if (!force && (Date.now() - lastAuth) < 5 * 60 * 60 * 1000) {
    return { ok: true };
  }
  const authUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/authenticate?email=${encodeURIComponent(email)}&username=${encodeURIComponent(username)}&password=${encodeURIComponent(password)}`;
  const authRes = await fetch(authUrl, {
    method: 'GET',
    headers: {
      'Content-Type': 'application/json',
      'client_id': clientId,
      'client_secret': clientSecret,
      'gstin': gstin,
      'ip_address': '127.0.0.1'
    }
  });
  let authData = {};
  try { authData = await authRes.json(); } catch (_) {}
  if (!authRes.ok || authData.status_cd === '0' || authData.status_cd === 0) {
    return { ok: false, message: authData.status_desc || authData.message || `WhiteBooks auth failed (HTTP ${authRes.status})` };
  }
  whitebooksAuthCache.set(comp, Date.now());
  return { ok: true };
}

// Shared WhiteBooks NIC request helper (5h cached session + user_name header + auto-retry on token expiry)
async function whitebooksRequest(companyStr, url, { method = 'GET', body = null } = {}) {
  const comp = String(companyStr || 'AP').toUpperCase() === 'BELL' ? 'BELL' : 'AP';
  const { gstin, username, clientId, clientSecret } = getWhitebooksAuth(comp);
  const session = await ensureWhitebooksSession(comp);
  if (!session.ok) {
    throw new Error(`WhiteBooks Auth Failed for ${comp}: ${session.message}`);
  }

  const doFetch = async () => {
    const headers = {
      'Content-Type': 'application/json',
      'client_id': clientId,
      'client_secret': clientSecret,
      'gstin': gstin,
      'ip_address': '127.0.0.1'
    };
    if (username) headers['user_name'] = username;
    const response = await fetch(url, {
      method,
      headers,
      ...(body !== null ? { body: typeof body === 'string' ? body : JSON.stringify(body) } : {})
    });
    let data = {};
    try { data = await response.json(); } catch (_) { data = {}; }
    return { response, data };
  };

  let { response, data } = await doFetch();
  const desc = String(data.status_desc || data.message || '').toLowerCase();
  if ((!response.ok || data.status_cd === '0' || data.status_cd === 0) && desc.includes('token')) {
    const reAuth = await ensureWhitebooksSession(comp, { force: true });
    if (reAuth.ok) {
      ({ response, data } = await doFetch());
    }
  }
  return { response, data };
}

// 1. Live NIC Portal: Get E-Way Bills Assigned to Transporter (AP / BELL / BOTH) by Date
// Cross-checked in real time against PostgreSQL GC & WarehouseInward tables
app.get('/api/ewaybill/assigned', paidApiLimiter, async (req, res) => {
  try {
    const companyParam = String(req.query.company || 'BOTH').toUpperCase();
    const dateStr = (req.query.date && String(req.query.date).trim()) || getTodayNicDateIST();

    if (!/^\d{2}\/\d{2}\/\d{4}$/.test(dateStr)) {
      return res.status(400).json({ error: 'Invalid date format. Expected DD/MM/YYYY.' });
    }

    const targets = companyParam === 'AP' ? ['AP']
      : companyParam === 'BELL' ? ['BELL']
      : ['AP', 'BELL'];

    const fetchForCompany = async (comp) => {
      try {
        const { gstin, username, clientId, clientSecret, email } = getWhitebooksAuth(comp);
        const session = await ensureWhitebooksSession(comp);
        if (!session.ok) {
          return { company: comp, gstin, items: [], status: 'ERROR', message: session.message };
        }

        const callAssigned = async () => {
          const url = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/getewaybillsfortransporter?email=${encodeURIComponent(email)}&date=${encodeURIComponent(dateStr)}`;
          const headers = {
            'Content-Type': 'application/json',
            'client_id': clientId,
            'client_secret': clientSecret,
            'gstin': gstin,
            'ip_address': '127.0.0.1'
          };
          if (username) headers['user_name'] = username;
          const response = await fetch(url, { method: 'GET', headers });
          let data = {};
          try { data = await response.json(); } catch (_) { data = {}; }
          return { response, data };
        };

        let { response, data } = await callAssigned();
        const firstDesc = String(data.status_desc || data.message || '').toLowerCase();
        if ((!response.ok || data.status_cd === '0' || data.status_cd === 0) && firstDesc.includes('token')) {
          const reAuth = await ensureWhitebooksSession(comp, { force: true });
          if (reAuth.ok) {
            ({ response, data } = await callAssigned());
          }
        }

        const errCode = String(data.error?.error_cd || data.errorCodes || '').trim();
        const statusDesc = String(data.status_desc || data.error?.message || data.message || '').trim();
        let parsedDesc = statusDesc;
        if (statusDesc.startsWith('{')) {
          try {
            const inner = JSON.parse(statusDesc);
            parsedDesc = inner.errorCodes || inner.message || statusDesc;
          } catch (_) {}
        }

        if (!response.ok || data.status_cd === '0' || data.status_cd === 0) {
          const lower = `${parsedDesc} ${errCode}`.toLowerCase();
          // NIC error codes 359 / 360 / 604 / empty status_desc on HTTP 200 simply mean 0 EWBs assigned on this date
          if (
            (response.ok && !parsedDesc && !errCode) ||
            lower.includes('no record') ||
            lower.includes('not found') ||
            lower.includes('359') ||
            lower.includes('360') ||
            lower.includes('604') ||
            lower.includes('no e-way') ||
            lower.includes('no eway')
          ) {
            return { company: comp, gstin, items: [], status: 'EMPTY', message: 'No E-Way Bills assigned on this date' };
          }
          return { company: comp, gstin, items: [], status: 'ERROR', message: parsedDesc || errCode || `NIC returned HTTP ${response.status}` };
        }

        logApiUsage('WhiteBooks', `Assigned EWBs (${comp})`, 'Success', 0.10);
        const list = Array.isArray(data.data) ? data.data : (Array.isArray(data) ? data : []);
        return {
          company: comp,
          gstin,
          items: list.map((row) => ({ ...row, _company: comp, _transporterGstin: gstin })),
          status: 'OK',
          message: `${list.length} E-Way Bill(s) fetched`
        };
      } catch (err) {
        return { company: comp, gstin: null, items: [], status: 'ERROR', message: err.message };
      }
    };

    const companyResults = await Promise.all(targets.map(fetchForCompany));
    const rawItems = companyResults.flatMap((r) => r.items);

    const ewbNos = [...new Set(rawItems.map((i) => String(i.ewbNo || '').trim()).filter(Boolean))];
    const genGstins = [...new Set(rawItems.map((i) => String(i.genGstin || '').trim().toUpperCase()).filter(Boolean))];

    // Cross-check against ERP database (zero extra API cost)
    const [matchedGcs, matchedInwards, matchedConsignors] = await Promise.all([
      ewbNos.length > 0
        ? prisma.gC.findMany({
            where: { ewbNumber: { in: ewbNos } },
            select: {
              id: true,
              gcNumber: true,
              date: true,
              status: true,
              godown: true,
              invoiceValue: true,
              ewbNumber: true,
              ewbRawData: true,
              consignor: { select: { name: true, city: true } },
              consignee: { select: { name: true, city: true } },
              gdm: {
                select: {
                  id: true,
                  gdmNumber: true,
                  status: true,
                  cewbNumber: true,
                  vehicle: { select: { vehicleNumber: true } }
                }
              }
            }
          })
        : [],
      ewbNos.length > 0
        ? prisma.warehouseInward.findMany({
            where: { ewayBillNo: { in: ewbNos } },
            select: {
              id: true,
              receiptNo: true,
              ewayBillNo: true,
              consignorName: true,
              consigneeName: true,
              consigneeCity: true,
              articles: true,
              godownNo: true,
              createdAt: true
            }
          })
        : [],
      genGstins.length > 0
        ? prisma.consignor.findMany({
            where: { gstin: { in: genGstins } },
            select: { id: true, name: true, gstin: true, city: true, phone: true, group: true }
          })
        : []
    ]);

    const gcByEwb = new Map(matchedGcs.map((g) => [String(g.ewbNumber).trim(), g]));
    const inwardByEwb = new Map(matchedInwards.map((w) => [String(w.ewayBillNo).trim(), w]));
    const consignorByGstin = new Map(matchedConsignors.map((c) => [String(c.gstin).trim().toUpperCase(), c]));

    const apOwnGstin = (process.env.WHITEBOOKS_GSTIN || process.env.TRANSPORTER_GSTIN || '33AADHP9192F1Z0').trim().toUpperCase();
    const bellOwnGstin = (process.env.BELL_WHITEBOOKS_GSTIN || '33AGKPK2374D1ZN').trim().toUpperCase();
    const ownGstins = new Set([apOwnGstin, bellOwnGstin]);

    const nowMs = Date.now();
    const enriched = rawItems.map((item) => {
      const ewbNo = String(item.ewbNo || '').trim();
      const genGstin = String(item.genGstin || '').trim().toUpperCase();
      const isSelfGenerated = ownGstins.has(genGstin);
      const gc = gcByEwb.get(ewbNo) || null;
      const inward = inwardByEwb.get(ewbNo) || null;
      const knownConsignor = isSelfGenerated ? null : (consignorByGstin.get(genGstin) || null);

      let erpStatus = 'EXPECTED';
      if (gc) erpStatus = 'BOOKED';
      else if (inward) erpStatus = 'IN_GODOWN';

      const validDate = parseNicDateTime(item.validUpto);
      const hoursLeft = validDate ? Math.round(((validDate.getTime() - nowMs) / 3600000) * 10) / 10 : null;
      let expiryState = 'ACTIVE';
      if (hoursLeft !== null) {
        if (hoursLeft <= 0) expiryState = 'EXPIRED';
        else if (hoursLeft <= 24) expiryState = 'EXPIRING_24H';
        else if (hoursLeft <= 48) expiryState = 'EXPIRING_48H';
      }

      return {
        ewbNo,
        ewbDate: item.ewbDate || '',
        genGstin,
        consignorName: knownConsignor?.name || gc?.consignor?.name || inward?.consignorName || null,
        consignorCity: knownConsignor?.city || gc?.consignor?.city || null,
        consignorPhone: knownConsignor?.phone || null,
        consignorGroup: knownConsignor?.group || null,
        inConsignorMaster: Boolean(knownConsignor),
        isSelfGenerated,
        company: item._company,
        transporterGstin: item._transporterGstin,
        docNo: item.docNo || '',
        docDate: item.docDate || '',
        delPlace: item.delPlace || '',
        delPinCode: item.delPinCode ? String(item.delPinCode) : '',
        delStateCode: item.delStateCode ? String(item.delStateCode) : '',
        validUpto: item.validUpto || '',
        hoursLeft,
        expiryState,
        extendedTimes: item.extendedTimes ?? 0,
        nicStatus: item.status || 'ACT',
        rejectStatus: item.rejectStatus || 'N',
        erpStatus,
        gc: gc ? {
          id: gc.id,
          gcNumber: gc.gcNumber,
          status: gc.status,
          godown: gc.godown,
          invoiceValue: gc.invoiceValue,
          consigneeName: gc.consignee?.name || null,
          consigneeCity: gc.consignee?.city || null,
          gdmNumber: gc.gdm?.gdmNumber || null,
          vehicleNumber: gc.gdm?.vehicle?.vehicleNumber || null,
          cewbNumber: gc.gdm?.cewbNumber || null,
          hasCachedRawData: Boolean(gc.ewbRawData)
        } : null,
        inward: inward ? {
          id: inward.id,
          receiptNo: inward.receiptNo,
          godownNo: inward.godownNo,
          articles: inward.articles,
          consigneeName: inward.consigneeName,
          consigneeCity: inward.consigneeCity,
          createdAt: inward.createdAt
        } : null
      };
    });

    // Sort: EXPECTED first, then IN_GODOWN, then BOOKED; newest EWB first inside each bucket
    const statusRank = { EXPECTED: 0, IN_GODOWN: 1, BOOKED: 2 };
    enriched.sort((a, b) => {
      const r = (statusRank[a.erpStatus] ?? 9) - (statusRank[b.erpStatus] ?? 9);
      if (r !== 0) return r;
      return b.ewbNo.localeCompare(a.ewbNo);
    });

    const summary = {
      total: enriched.length,
      expected: enriched.filter((e) => e.erpStatus === 'EXPECTED').length,
      inGodown: enriched.filter((e) => e.erpStatus === 'IN_GODOWN').length,
      booked: enriched.filter((e) => e.erpStatus === 'BOOKED').length,
      apCount: enriched.filter((e) => e.company === 'AP').length,
      bellCount: enriched.filter((e) => e.company === 'BELL').length
    };

    res.json({
      date: dateStr,
      company: companyParam,
      summary,
      companyStatus: companyResults.map(({ company, gstin, status, message, items }) => ({
        company,
        gstin,
        status,
        message,
        count: items.length
      })),
      items: enriched
    });
  } catch (error) {
    console.error('Assigned EWBs API Error:', error.message);
    res.status(500).json({ error: error.message || 'Failed to fetch assigned E-Way Bills from NIC' });
  }
});

// 2. Zero-Cost DB E-Way Bill Reports (Expiring Soon, Pending Part-B, CEWB Register)
app.get('/api/ewaybill/reports', async (req, res) => {
  try {
    const companyParam = String(req.query.company || 'ALL').toUpperCase();
    const days = Math.min(Math.max(parseInt(req.query.days, 10) || 30, 1), 180);
    const sinceDate = new Date(Date.now() - days * 24 * 60 * 60 * 1000);

    const apGstin = (process.env.WHITEBOOKS_GSTIN || process.env.TRANSPORTER_GSTIN || '33AADHP9192F1Z0').trim().toUpperCase();
    const bellGstin = (process.env.BELL_WHITEBOOKS_GSTIN || '33AGKPK2374D1ZN').trim().toUpperCase();

    const [ewbGcs, cewbGdms] = await Promise.all([
      prisma.gC.findMany({
        where: {
          ewbNumber: { not: null },
          NOT: { ewbNumber: '' },
          date: { gte: sinceDate }
        },
        orderBy: { date: 'desc' },
        take: 400,
        select: {
          id: true,
          gcNumber: true,
          date: true,
          status: true,
          branch: true,
          godown: true,
          invoiceNumber: true,
          invoiceValue: true,
          ewbNumber: true,
          ewbRawData: true,
          gdmId: true,
          consignor: { select: { name: true, gstin: true, city: true } },
          consignee: { select: { name: true, gstin: true, city: true } },
          gdm: {
            select: {
              id: true,
              gdmNumber: true,
              status: true,
              cewbNumber: true,
              vehicle: { select: { vehicleNumber: true } }
            }
          }
        }
      }),
      prisma.gDM.findMany({
        where: {
          cewbNumber: { not: null },
          NOT: { cewbNumber: '' },
          date: { gte: sinceDate }
        },
        orderBy: { date: 'desc' },
        take: 150,
        select: {
          id: true,
          gdmNumber: true,
          date: true,
          status: true,
          branch: true,
          fromLocation: true,
          toName: true,
          deliveryAt: true,
          destination: true,
          cewbNumber: true,
          vehicle: { select: { vehicleNumber: true } },
          gcs: {
            select: {
              id: true,
              gcNumber: true,
              ewbNumber: true,
              invoiceValue: true
            }
          }
        }
      })
    ]);

    const nowMs = Date.now();
    const mappedGcs = [];
    for (const gc of ewbGcs) {
      const raw = (gc.ewbRawData && typeof gc.ewbRawData === 'object') ? gc.ewbRawData : {};
      const tId = String(raw.transporterId || '').trim().toUpperCase();
      let detectedCompany = 'AP';
      if (tId === bellGstin || String(gc.gcNumber || '').toUpperCase().startsWith('B')) {
        detectedCompany = 'BELL';
      } else if (tId === apGstin) {
        detectedCompany = 'AP';
      }
      if (companyParam !== 'ALL' && detectedCompany !== companyParam) continue;

      const validUptoStr = raw.validUpto || '';
      const validDate = parseNicDateTime(validUptoStr);
      const hoursLeft = validDate ? Math.round(((validDate.getTime() - nowMs) / 3600000) * 10) / 10 : null;
      let expiryState = 'UNKNOWN';
      if (hoursLeft !== null) {
        if (hoursLeft <= 0) expiryState = 'EXPIRED';
        else if (hoursLeft <= 24) expiryState = 'EXPIRING_24H';
        else if (hoursLeft <= 48) expiryState = 'EXPIRING_48H';
        else expiryState = 'ACTIVE';
      }

      mappedGcs.push({
        gcId: gc.id,
        gcNumber: gc.gcNumber,
        gcDate: gc.date,
        gcStatus: gc.status,
        branch: gc.branch,
        godown: gc.godown,
        company: detectedCompany,
        ewbNo: gc.ewbNumber,
        ewayBillDate: raw.ewayBillDate || '',
        validUpto: validUptoStr,
        hoursLeft,
        expiryState,
        invoiceNumber: gc.invoiceNumber || raw.docNo || '',
        invoiceValue: gc.invoiceValue || raw.totInvValue || 0,
        consignorName: gc.consignor?.name || raw.fromTrdName || '',
        consignorCity: gc.consignor?.city || raw.fromPlace || '',
        consigneeName: gc.consignee?.name || raw.toTrdName || '',
        consigneeCity: gc.consignee?.city || raw.toPlace || '',
        gdmId: gc.gdmId,
        gdmNumber: gc.gdm?.gdmNumber || null,
        vehicleNumber: gc.gdm?.vehicle?.vehicleNumber || null,
        cewbNumber: gc.gdm?.cewbNumber || null,
        ewbRawData: Object.keys(raw).length > 0 ? raw : null
      });
    }

    const isOpenGc = (g) => !['Delivered', 'Cancelled'].includes(g.gcStatus || '');
    const expiringWatchlist = mappedGcs
      .filter((g) => isOpenGc(g) && ['EXPIRED', 'EXPIRING_24H', 'EXPIRING_48H'].includes(g.expiryState))
      .sort((a, b) => (a.hoursLeft ?? 9999) - (b.hoursLeft ?? 9999));

    const pendingPartB = mappedGcs.filter((g) => isOpenGc(g) && !g.gdmId);

    const cewbs = cewbGdms.map((g) => ({
      gdmId: g.id,
      gdmNumber: g.gdmNumber,
      date: g.date,
      status: g.status,
      branch: g.branch,
      fromLocation: g.fromLocation || 'SIVAKASI',
      destination: g.deliveryAt || g.toName || g.destination || '',
      vehicleNumber: g.vehicle?.vehicleNumber || '',
      cewbNumber: g.cewbNumber,
      gcCount: g.gcs.length,
      ewbCount: g.gcs.filter((x) => x.ewbNumber).length,
      totalValue: g.gcs.reduce((sum, x) => sum + (Number(x.invoiceValue) || 0), 0),
      ewbNumbers: g.gcs.map((x) => x.ewbNumber).filter(Boolean)
    }));

    res.json({
      days,
      company: companyParam,
      summary: {
        totalTrackedEwbs: mappedGcs.length,
        expiringCount: expiringWatchlist.length,
        expiredCount: expiringWatchlist.filter((e) => e.expiryState === 'EXPIRED').length,
        pendingPartBCount: pendingPartB.length,
        cewbCount: cewbs.length
      },
      expiringWatchlist,
      pendingPartB,
      cewbs
    });
  } catch (error) {
    console.error('EWB Reports API Error:', error.message);
    res.status(500).json({ error: error.message || 'Failed to generate E-Way Bill reports' });
  }
});

// Fetches one E-Way Bill from NIC, trying the preferred company first.
async function fetchEwbFromNic(ewaybillno, priorityIsBell) {
  // Credentials
  const clientId = process.env.WHITEBOOKS_CLIENT_ID?.trim();
  const clientSecret = process.env.WHITEBOOKS_CLIENT_SECRET?.trim();
  const email = process.env.WHITEBOOKS_EMAIL?.trim();
  
  if (!clientId || !clientSecret || !email) {
    throw new Error(`Missing WhiteBooks Core Credentials`);
  }

  async function attemptFetch(isBell) {
    const comp = isBell ? 'BELL' : 'AP';
    const { gstin, username } = getWhitebooksAuth(comp);

    // 1. Ensure WhiteBooks NIC session is active (5h cached)
    const session = await ensureWhitebooksSession(comp);
    if (!session.ok) {
      throw new Error(`WhiteBooks Auth Failed for ${comp}: ${session.message}`);
    }

    const callGetEwb = async () => {
      const ewbUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/getewaybill?email=${encodeURIComponent(email)}&ewbNo=${ewaybillno}`;
      const headers = {
        "Content-Type": "application/json",
        "client_id": clientId,
        "client_secret": clientSecret,
        "gstin": gstin,
        "ip_address": "127.0.0.1"
      };
      if (username) headers["user_name"] = username;
      const response = await fetch(ewbUrl, { method: "GET", headers });
      let data = {};
      try { data = await response.json(); } catch (_) { data = {}; }
      return { response, data };
    };

    // 2. Fetch E-Way Bill (auto-retry once if token expired)
    let { response, data } = await callGetEwb();
    const firstDesc = String(data.status_desc || data.message || '').toLowerCase();
    if ((!response.ok || data.status_cd === "0" || data.status_cd === 0) && firstDesc.includes('token')) {
      const reAuth = await ensureWhitebooksSession(comp, { force: true });
      if (reAuth.ok) {
        ({ response, data } = await callGetEwb());
      }
    }

    if (!response.ok || data.status_cd === "0" || data.status_cd === 0) {
      const reason = data.status_desc || data.error?.message || data.message || `HTTP ${response.status}`;
      throw new Error(`EWB Fetch Failed for ${comp}: ${reason}`);
    }
    logApiUsage('WhiteBooks', 'Fetch E-Way Bill (NIC)', 'Success', 0.10); // Log only on success
    return { ewb: data.data || data, detectedCompany: isBell ? 'B' : 'A' };
  }

  let result;
  try {
    // 1. Try the company they already selected in the UI first (Fastest)
    result = await attemptFetch(priorityIsBell);
  } catch (firstErr) {
    console.log(`Primary Fetch Failed (${priorityIsBell ? 'BELL' : 'AP'}):`, firstErr.message);
    try {
      // 2. Auto-fallback to the other company if the first one failed
      result = await attemptFetch(!priorityIsBell);
    } catch (secondErr) {
      console.log(`Fallback Fetch Failed (${!priorityIsBell ? 'BELL' : 'AP'}):`, secondErr.message);
      throw new Error("Could not retrieve E-Way bill from either AP or BELL. Please check the E-Way bill number.");
    }
  }

  return result;
}

const ewbSafeguard = createEwbSafeguard({ prisma, fetchEwb: fetchEwbFromNic });
setInterval(() => { ewbSafeguard.sweep(); }, 60 * 60 * 1000).unref();

// Used by bulk heal: the stored details belong to the old bill, so drop them and fetch the new ones.
async function saveHealedEwb(gcId, ewbNumber) {
  await prisma.gC.update({
    where: { id: gcId },
    data: { ewbNumber, privateMark: ewbNumber, ...(ewbNumber ? { ewbRawData: Prisma.DbNull } : {}) }
  });
  if (ewbNumber) ewbSafeguard.check(gcId, { numberChanged: true });
}

app.get('/api/ewaybill/:ewaybillno', paidApiLimiter, async (req, res) => {
  try {
    const ewaybillno = req.params.ewaybillno?.replace(/\s+/g, '');
    const result = await fetchEwbFromNic(ewaybillno, req.query.company === 'BELL');
    const { ewb, detectedCompany } = result;

    // Check if actual consignor (fromGstin) already exists in Consignor Master (zero extra API cost)
    const cleanFromGstin = String(ewb.fromGstin || '').trim().toUpperCase();
    let matchedConsignor = null;
    if (cleanFromGstin.length === 15) {
      matchedConsignor = await prisma.consignor.findFirst({
        where: { gstin: { equals: cleanFromGstin, mode: 'insensitive' } },
        select: { id: true, name: true, city: true, group: true }
      });
    }

    // 3. Map to existing frontend schema
    res.json({
      detectedCompany,
      consignorInMaster: Boolean(matchedConsignor),
      matchedConsignorName: matchedConsignor?.name || null,
      matchedConsignorCity: matchedConsignor?.city || null,
      matchedConsignorGroup: matchedConsignor?.group || null,
      status: ewb.status,
      validUpto: ewb.validUpto,
      transporterId: ewb.transporterId,
      ewayBillNo: ewb.ewbNo || ewaybillno,
      ewayBillDate: ewb.ewayBillDate || new Date().toISOString(),
      docNo: ewb.docNo || ewb.documentNo,
      docDate: ewb.docDate || ewb.documentDate,
      totInvValue: ewb.totInvValue,
      fromGstin: ewb.fromGstin,
      fromTrdName: ewb.fromTrdName || ewb.fromTradeName || ewb.transporterName,
      fromAddr1: ewb.fromAddr1 || ewb.fromAddress1,
      fromAddr2: ewb.fromAddr2 || ewb.fromAddress2,
      fromPlace: ewb.fromPlace || ewb.fromAddr2 || '',
      fromPincode: ewb.fromPincode,
      fromStateCode: ewb.fromStateCode,
      toGstin: ewb.toGstin,
      toTrdName: ewb.toTrdName || ewb.toTradeName,
      toAddr1: ewb.toAddr1 || ewb.toAddress1,
      toAddr2: ewb.toAddr2 || ewb.toAddress2,
      toPlace: ewb.toPlace || ewb.toAddr2 || '',
      toPincode: ewb.toPincode,
      toStateCode: ewb.toStateCode,
      itemList: ewb.itemList || [],
      rawData: ewb // Critical for Bucket 2 Regeneration
    });

  } catch (error) {
    console.error("WhiteBooks API Error:", error.message);
    res.status(500).json({ error: error.message || 'Failed to fetch E-Way Bill details from WhiteBooks' });
  }
});

function getWhitebooksAuth(companyStr) {
  const clientId = process.env.WHITEBOOKS_CLIENT_ID?.trim();
  const clientSecret = process.env.WHITEBOOKS_CLIENT_SECRET?.trim();
  const email = process.env.WHITEBOOKS_EMAIL?.trim();

  let gstin, username, password;
  if (companyStr === 'BELL') {
    gstin = process.env.BELL_WHITEBOOKS_GSTIN?.trim();
    username = process.env.BELL_WHITEBOOKS_USERNAME?.trim();
    password = process.env.BELL_WHITEBOOKS_PASSWORD?.trim();
  } else {
    gstin = process.env.WHITEBOOKS_GSTIN?.trim() || process.env.TRANSPORTER_GSTIN?.trim();
    username = process.env.WHITEBOOKS_USERNAME?.trim();
    password = process.env.WHITEBOOKS_PASSWORD?.trim();
  }
  
  if (!gstin || !clientId || !clientSecret || !email) {
    throw new Error(`Missing WhiteBooks Credentials for ${companyStr}`);
  }

  return { gstin, username, password, clientId, clientSecret, email };
}

app.post('/api/ewaybill/generate', paidApiLimiter, async (req, res) => {
  try {
    const { company, gcData, taxInfo, vehicleNo } = req.body;
    const companyStr = req.query.company || company || 'AP';
    const { gstin, clientId, clientSecret, email } = getWhitebooksAuth(companyStr);
    
    // Convert dates to NIC dd/mm/yyyy
    const formatDateNIC = (dateStr) => {
      if (!dateStr) return new Date().toLocaleDateString('en-IN', { day: '2-digit', month: '2-digit', year: 'numeric' }).replace(/-/g, '/');
      const d = new Date(dateStr);
      return d.toLocaleDateString('en-IN', { day: '2-digit', month: '2-digit', year: 'numeric' }).replace(/-/g, '/');
    };

    // Calculate rates
    let igstRate = 0, cgstRate = 0, sgstRate = 0;
    if (taxInfo && taxInfo.totalTaxable > 0) {
      if (taxInfo.totalIgst > 0) igstRate = Math.round((taxInfo.totalIgst / taxInfo.totalTaxable) * 100);
      else if (taxInfo.totalCgst > 0) {
        cgstRate = Math.round((taxInfo.totalCgst / taxInfo.totalTaxable) * 100);
        sgstRate = Math.round((taxInfo.totalSgst / taxInfo.totalTaxable) * 100);
      }
    }

    const payload = {
      supplyType: "O",
      subSupplyType: "1",
      docType: "INV",
      docNo: (gcData.invoiceNumber || gcData.gcNumber).toUpperCase(),
      docDate: formatDateNIC(gcData.invoiceDate || gcData.date),
      
      fromGstin: (gcData.consignor?.gstin || "URP").toUpperCase(),
      fromTrdName: gcData.consignor?.name || "CONSIGNOR",
      fromAddr1: gcData.consignor?.address1 || gcData.consignor?.city || "Sivakasi",
      fromAddr2: gcData.consignor?.address2 || "",
      fromPlace: gcData.consignor?.city || "Sivakasi",
      fromPincode: Number(gcData.ewbRawData?.fromPincode) || Number(gcData.consignor?.pincode) || 626123,
      fromStateCode: Number(gcData.ewbRawData?.fromStateCode) || resolveStateCode(gcData.consignor?.gstin, gcData.consignor?.state, gcData.consignor?.stateCode) || 33,
      actualFromStateCode: Number(gcData.ewbRawData?.fromStateCode) || resolveStateCode(gcData.consignor?.gstin, gcData.consignor?.state, gcData.consignor?.stateCode) || 33,
      
      toGstin: (gcData.consignee?.gstin || "URP").toUpperCase(),
      toTrdName: gcData.consignee?.name || "CONSIGNEE",
      toAddr1: gcData.consignee?.address1 || gcData.consignee?.city || "Destination",
      toAddr2: gcData.consignee?.address2 || "",
      toPlace: gcData.consignee?.city || "Destination",
      toPincode: Number(gcData.ewbRawData?.toPincode) || Number(gcData.consignee?.pincode) || 626123,
      toStateCode: Number(gcData.ewbRawData?.toStateCode) || resolveStateCode(gcData.consignee?.gstin, gcData.consignee?.state, gcData.consignee?.stateCode) || 33,
      actualToStateCode: Number(gcData.ewbRawData?.toStateCode) || resolveStateCode(gcData.consignee?.gstin, gcData.consignee?.state, gcData.consignee?.stateCode) || 33,
      
      totalValue: Math.round(taxInfo?.totalTaxable || 0),
      cgstValue: Math.round(taxInfo?.totalCgst || 0),
      sgstValue: Math.round(taxInfo?.totalSgst || 0),
      igstValue: Math.round(taxInfo?.totalIgst || 0),
      cessValue: 0,
      totInvValue: Math.round(gcData.invoiceValue || 0),
      
      transporterId: gstin.toUpperCase(),
      transporterName: companyStr === 'BELL' ? "BELL COMPANY" : "AP TRANSPORT",
      transMode: "1",
      transDistance: "0", 
      vehicleNo: vehicleNo || "",
      vehicleType: "R",
      
      itemList: (gcData.goods && gcData.goods.length > 0 ? gcData.goods : [{ hsn: 3604, description: 'Goods', articleCount: 1 }]).map(item => ({
        productName: item.description || "Goods",
        productDesc: item.description || "Goods",
        hsnCode: Number(item.hsn) || 3604,
        quantity: Number(item.articleCount) || 1,
        qtyUnit: "NOS",
        taxableAmount: Math.round(taxInfo?.totalTaxable || 0),
        sgstRate, cgstRate, igstRate, cessRate: 0
      }))
    };
    
    if (!payload.vehicleNo) delete payload.vehicleNo;
    if (!payload.fromAddr2) delete payload.fromAddr2;
    if (!payload.toAddr2) delete payload.toAddr2;
    delete payload.transDocNo;
    delete payload.transDocDate;

    const genUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/generateewaybill?email=${encodeURIComponent(email)}`;
    const { response, data } = await whitebooksRequest(companyStr, genUrl, { method: 'POST', body: payload });
    if (!response.ok || data.status_cd === "0" || data.status_cd === 0) {
       throw new Error(parseNICError(data, "Failed to generate EWB"));
    }

    const newEwbNo = data.data?.ewayBillNo || data.ewayBillNo;
    res.json({ success: true, ewayBillNo: newEwbNo, status: 'Generated', rawPayload: data });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/ewaybill/regenerate', paidApiLimiter, async (req, res) => {
  try {
    const { company, ewbRawData, vehicleNo } = req.body;
    const companyStr = req.query.company || company || 'AP';
    const { gstin, clientId, clientSecret, email } = getWhitebooksAuth(companyStr);
    
    if (!ewbRawData) throw new Error("No raw data provided for regeneration.");

    // Parse existing EWB payload
    const oldEwb = typeof ewbRawData === 'string' ? JSON.parse(ewbRawData) : ewbRawData;

    // Convert dates to NIC dd/mm/yyyy
    const formatDateNIC = (dateStr) => {
      if (!dateStr) return new Date().toLocaleDateString('en-IN', { day: '2-digit', month: '2-digit', year: 'numeric' }).replace(/-/g, '/');
      const d = new Date(dateStr);
      return d.toLocaleDateString('en-IN', { day: '2-digit', month: '2-digit', year: 'numeric' }).replace(/-/g, '/');
    };
    
    const payload = {
      supplyType: oldEwb.supplyType || "O",
      subSupplyType: oldEwb.subSupplyType || "1",
      docType: oldEwb.docType || "INV",
      docNo: oldEwb.docNo || oldEwb.documentNo || `REG-${Math.floor(Date.now() / 1000)}`,
      docDate: oldEwb.docDate || oldEwb.documentDate || formatDateNIC(new Date()), // Retain original invoice date!
      
      fromGstin: oldEwb.fromGstin || "URP",
      fromTrdName: oldEwb.fromTrdName || oldEwb.fromTradeName || "",
      fromAddr1: oldEwb.fromAddr1 || oldEwb.fromAddress1 || "",
      fromAddr2: oldEwb.fromAddr2 || oldEwb.fromAddress2 || "",
      fromPlace: oldEwb.fromPlace || "",
      fromPincode: Number(oldEwb.fromPincode),
      fromStateCode: Number(oldEwb.fromStateCode),
      actualFromStateCode: Number(oldEwb.actualFromStateCode || oldEwb.fromStateCode),
      
      toGstin: oldEwb.toGstin || "URP",
      toTrdName: oldEwb.toTrdName || oldEwb.toTradeName || "",
      toAddr1: oldEwb.toAddr1 || oldEwb.toAddress1 || "",
      toAddr2: oldEwb.toAddr2 || oldEwb.toAddress2 || "",
      toPlace: oldEwb.toPlace || "",
      toPincode: Number(oldEwb.toPincode),
      toStateCode: Number(oldEwb.toStateCode),
      actualToStateCode: Number(oldEwb.actualToStateCode || oldEwb.toStateCode),
      
      totalValue: Number(oldEwb.totalValue),
      cgstValue: Number(oldEwb.cgstValue),
      sgstValue: Number(oldEwb.sgstValue),
      igstValue: Number(oldEwb.igstValue),
      cessValue: Number(oldEwb.cessValue || 0),
      totInvValue: Number(oldEwb.totInvValue),
      
      transporterId: gstin, // Reassign to current GSTIN securely
      transporterName: companyStr === 'BELL' ? "BELL COMPANY" : "AP TRANSPORT",
      transMode: "1",
      transDistance: "0", // Auto calc
      vehicleNo: vehicleNo || "",
      vehicleType: oldEwb.vehicleType || "R",
      
      itemList: (oldEwb.itemList || []).map(i => ({
        productName: i.productName,
        productDesc: i.productDesc,
        hsnCode: Number(i.hsnCode),
        quantity: Number(i.quantity),
        qtyUnit: i.qtyUnit || "NOS",
        taxableAmount: Number(i.taxableAmount),
        sgstRate: Number(i.sgstRate),
        cgstRate: Number(i.cgstRate),
        igstRate: Number(i.igstRate),
        cessRate: Number(i.cessRate || 0)
      }))
    };

    const genUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/generateewaybill?email=${encodeURIComponent(email)}`;
    const { response, data } = await whitebooksRequest(companyStr, genUrl, { method: 'POST', body: payload });
    if (!response.ok || data.status_cd === "0" || data.status_cd === 0) {
       throw new Error(parseNICError(data, "Failed to regenerate EWB"));
    }

    const newEwbNo = data.data?.ewayBillNo || data.ewayBillNo;
    res.json({ success: true, ewayBillNo: newEwbNo, status: 'Regenerated', rawPayload: data });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// BULK VERIFY EWBs FOR GDM / GATE CHECK
app.post('/api/ewaybill/bulk-verify', paidApiLimiter, async (req, res) => {
  try {
    const { ewbs } = req.body; // Array of { ewbNo, company }
    if (!ewbs || !Array.isArray(ewbs) || ewbs.length === 0) {
      return res.json({ results: [] });
    }

    const extractNicError = (data, status) => {
      if (!data) return `HTTP ${status}`;
      let raw = data.status_desc || data.message || data.error?.message || data.error?.errorDesc || (typeof data.error === 'string' ? data.error : '');
      if (typeof raw === 'string' && raw.trim().startsWith('{')) {
        try {
          const parsed = JSON.parse(raw);
          raw = parsed.errorCodes || parsed.message || parsed.errorDesc || raw;
        } catch (_) {}
      }
      const clean = String(raw || '').trim();
      return clean || `NIC rejected (status_cd=${data.status_cd ?? 'none'}, HTTP ${status})`;
    };

    const results = [];
    for (const item of ewbs) {
      if (!item.ewbNo) continue;
      
      const cleanEwbNo = item.ewbNo.toString().replace(/\s+/g, '');
      if (!/^\d{12,15}$/.test(cleanEwbNo)) {
         results.push({ ewbNo: item.ewbNo, error: 'Invalid EWB Number (expected 12-14 digits)', status: 'UNKNOWN' });
         continue;
      }
      
      try {
        const compStr = (item.company || 'AP').toString().toUpperCase() === 'BELL' ? 'BELL' : 'AP';
        const callVerify = async (comp) => {
          const { email } = getWhitebooksAuth(comp);
          const ewbUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/getewaybill?email=${encodeURIComponent(email)}&ewbNo=${cleanEwbNo}`;
          return whitebooksRequest(comp, ewbUrl, { method: 'GET' });
        };

        const { response, data } = await callVerify(compStr);
        
        if (response.ok && (data.status_cd === "1" || data.status_cd === 1)) {
           logApiUsage('WhiteBooks', 'Bulk Verify E-Way Bill (NIC)', 'Success', 0.10);
           const ewbData = data.data || data;
           results.push({
             ewbNo: cleanEwbNo,
             status: ewbData.status, // 'ACT', 'REJ', 'CNL'
             validUpto: ewbData.validUpto || ewbData.ewbValidUpto || null,
             transporterId: ewbData.transporterId || null,
             rejectStatus: ewbData.rejectStatus, // 'Y' or 'N'
             rejectDate: ewbData.ewbRejectedDate || ewbData.rejectDate,
             rejectReason: ewbData.rejectRemark || ewbData.rejectReasonCode || 'No Reason Provided',
           });
        } else {
           const primaryReason = extractNicError(data, response.status);
           // Check if this EWB actually belongs to the other company (AP <-> BELL)
           const otherComp = compStr === 'BELL' ? 'AP' : 'BELL';
           let finalReason = primaryReason;
           try {
             const alt = await callVerify(otherComp);
             if (alt.response.ok && (alt.data.status_cd === "1" || alt.data.status_cd === 1)) {
               finalReason = `EWB belongs to ${otherComp} (not ${compStr}) — Reassign transporter to ${compStr} or move to ${otherComp} GDM`;
             }
           } catch (_) {}
           console.log(`[BulkVerify] ${cleanEwbNo} (${compStr}) failed:`, finalReason, 'raw:', JSON.stringify(data).slice(0, 220));
           results.push({ ewbNo: cleanEwbNo, error: finalReason, status: 'UNKNOWN' });
        }
      } catch (e) {
         console.log(`[BulkVerify] ${cleanEwbNo} exception:`, e.message);
         results.push({ ewbNo: cleanEwbNo, error: e.message, status: 'ERROR' });
      }
    }
    
    res.json({ results });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// BULK HEAL EWBs (Phase 1 of GDM) - Moves the heavy frontend loop to the backend
// Initialize BullMQ Queue and Worker for E-Way Bills
let ewaybillQueue = null;

if (redisConnected && redis) {
  console.log('✅ Initializing BullMQ E-Way Bill Queue...');
  ewaybillQueue = new Queue('ewaybill-queue', { connection: redis });
  
  const ewaybillWorker = new Worker('ewaybill-queue', async (job) => {
    if (job.name === 'bulk-heal') {
      const { gcs, vehicleNo, authHeader, serverPort } = job.data;
      const healedGcs = [];
      
      const calculateTaxFromHsn = async (gc) => {
        let totalIgst = 0, totalCgst = 0, totalSgst = 0, totalTaxable = 0;
        const totalInvoiceValue = parseFloat(gc.invoiceValue) || 0;
        
        for (const item of (gc.goods || [])) {
          const hsnCode = item.hsn;
          let taxRate = 18;
          try {
            const hsnRec = await prisma.hSNMaster.findFirst({ where: { hsnCode } });
            if (hsnRec && hsnRec.gstRate) taxRate = hsnRec.gstRate;
          } catch (e) { /* ignore */ }
          
          const itemBaseValue = totalInvoiceValue / (1 + (taxRate / 100));
          const itemTax = totalInvoiceValue - itemBaseValue;
          totalTaxable += itemBaseValue;
          
          const isInterstate = gc.consignor?.state !== gc.consignee?.state;
          if (isInterstate) {
            totalIgst += itemTax;
          } else {
            totalCgst += itemTax / 2;
            totalSgst += itemTax / 2;
          }
        }
        return { totalTaxable, totalIgst, totalCgst, totalSgst };
      };

      for (let i = 0; i < gcs.length; i++) {
        const gc = gcs[i];
        let currentEwb = (gc.ewbNumber && gc.ewbNumber !== 'NO_EWB') ? gc.ewbNumber : ((gc.privateMark && gc.privateMark !== 'NO_EWB') ? gc.privateMark : null);
        const companyStr = gc.gcNumber?.startsWith('B') ? 'BELL' : 'AP';
        const vNo = (vehicleNo || '').replace(/[^A-Z0-9]/gi, '');
        
        try {
          if (!currentEwb) {
             const taxInfo = await calculateTaxFromHsn(gc);
             const genRes = await fetch(`http://127.0.0.1:${serverPort}/api/ewaybill/generate?company=${companyStr}`, {
               method: 'POST',
               headers: { 'Content-Type': 'application/json', 'Authorization': authHeader },
               body: JSON.stringify({ company: companyStr, gcData: gc, taxInfo, vehicleNo: vNo })
             });
             const genData = await genRes.json();
             if (!genRes.ok) throw new Error(genData.error || 'Generate Failed');
             
             currentEwb = genData.ewayBillNo;
             await saveHealedEwb(gc.id, currentEwb);
          } 
          else if (gc.ewbAge > 15) {
             const regRes = await fetch(`http://127.0.0.1:${serverPort}/api/ewaybill/regenerate?company=${companyStr}`, {
               method: 'POST',
               headers: { 'Content-Type': 'application/json', 'Authorization': authHeader },
               body: JSON.stringify({ company: companyStr, ewbRawData: gc.ewbRawData, vehicleNo: vNo })
             });
             const regData = await regRes.json();
             if (!regRes.ok) throw new Error(regData.error || 'Regenerate Failed');
             
             currentEwb = regData.ewayBillNo;
             await saveHealedEwb(gc.id, currentEwb);
          }
          else {
             const updRes = await fetch(`http://127.0.0.1:${serverPort}/api/ewaybill/update-part-b?company=${companyStr}`, {
               method: 'POST',
               headers: { 'Content-Type': 'application/json', 'Authorization': authHeader },
               body: JSON.stringify({ company: companyStr, ewbNo: currentEwb, vehicleNo: vNo })
             });
             const updData = await updRes.json();
             
             if (!updRes.ok) {
                const errorMsg = (updData.error || '').toLowerCase();
                if (errorMsg.includes('expired') || errorMsg.includes('validity') || errorMsg.includes('343')) {
                   const regRes = await fetch(`http://127.0.0.1:${serverPort}/api/ewaybill/regenerate?company=${companyStr}`, {
                     method: 'POST',
                     headers: { 'Content-Type': 'application/json', 'Authorization': authHeader },
                     body: JSON.stringify({ company: companyStr, ewbRawData: gc.ewbRawData, vehicleNo: vNo })
                   });
                   const regData = await regRes.json();
                   if (!regRes.ok) throw new Error(regData.error || 'Regenerate Fallback Failed');
                   
                   currentEwb = regData.ewayBillNo;
                   await saveHealedEwb(gc.id, currentEwb);
                } else {
                   throw new Error(updData.error || 'Part B Update Failed');
                }
             }
          }
          
          healedGcs.push({ ...gc, privateMark: currentEwb, ewbStatus: 'Valid', ewbAge: 0 });
          // Emit socket update for real-time frontend tracking
          io.emit('bulk-heal-progress', { total: gcs.length, current: i + 1, gcNumber: gc.gcNumber });
        } catch (e) {
          console.error("Internal GC Error:", e);
          io.emit('bulk-heal-error', { gcNumber: gc.gcNumber, error: e.message });
        }
      }
      return { healedGcs };
    }
  }, { connection: redis });

  ewaybillWorker.on('completed', (job, returnvalue) => {
    console.log(`✅ Job ${job.id} completed successfully`);
    io.emit('bulk-heal-completed', returnvalue);
  });
  ewaybillWorker.on('failed', (job, err) => {
    console.error(`❌ Job ${job.id} failed with error:`, err.message);
  });
}

app.post('/api/ewaybill/bulk-heal', paidApiLimiter, async (req, res) => {
  try {
    const { gcs, vehicleNo } = req.body;
    if (!gcs || !Array.isArray(gcs)) return res.json({ healedGcs: [] });
    
    const serverPort = process.env.PORT || 5005;
    const authHeader = req.headers.authorization || '';

    // If Redis is connected, offload to background queue!
    if (ewaybillQueue) {
       const job = await ewaybillQueue.add('bulk-heal', { gcs, vehicleNo, authHeader, serverPort });
       return res.status(202).json({ 
         status: 'processing', 
         message: 'Bulk Heal job added to queue. Listening for socket updates...',
         jobId: job.id 
       });
    }

    // GRACEFUL FALLBACK: Synchronous execution if Redis is not available
    const healedGcs = [];
    
    // Internal helper to calculate tax based on Prisma HSN
    const calculateTaxFromHsn = async (gc) => {
      let totalIgst = 0, totalCgst = 0, totalSgst = 0, totalTaxable = 0;
      const totalInvoiceValue = parseFloat(gc.invoiceValue) || 0;
      
      for (const item of (gc.goods || [])) {
        const hsnCode = item.hsn;
        let taxRate = 18;
        try {
          const hsnRec = await prisma.hSNMaster.findFirst({ where: { hsnCode } });
          if (hsnRec && hsnRec.gstRate) taxRate = hsnRec.gstRate;
        } catch (e) { /* ignore */ }
        
        const itemBaseValue = totalInvoiceValue / (1 + (taxRate / 100));
        const itemTax = totalInvoiceValue - itemBaseValue;
        totalTaxable += itemBaseValue;
        
        const isInterstate = gc.consignor?.state !== gc.consignee?.state;
        if (isInterstate) {
          totalIgst += itemTax;
        } else {
          totalCgst += itemTax / 2;
          totalSgst += itemTax / 2;
        }
      }
      return { totalTaxable, totalIgst, totalCgst, totalSgst };
    };

    // We use node-fetch to call our OWN internal routes to reuse the exact tested logic safely
    
    for (let i = 0; i < gcs.length; i++) {
      const gc = gcs[i];
      let currentEwb = (gc.ewbNumber && gc.ewbNumber !== 'NO_EWB') ? gc.ewbNumber : ((gc.privateMark && gc.privateMark !== 'NO_EWB') ? gc.privateMark : null);
      const companyStr = gc.gcNumber?.startsWith('B') ? 'BELL' : 'AP';
      const vNo = (vehicleNo || '').replace(/[^A-Z0-9]/gi, '');
      
      try {
        if (!currentEwb) {
           // BUCKET 3: Generate
           const taxInfo = await calculateTaxFromHsn(gc);
           const genRes = await fetch(`http://127.0.0.1:${serverPort}/api/ewaybill/generate?company=${companyStr}`, {
             method: 'POST',
             headers: { 'Content-Type': 'application/json', 'Authorization': authHeader },
             body: JSON.stringify({ company: companyStr, gcData: gc, taxInfo, vehicleNo: vNo })
           });
           const genData = await genRes.json();
           if (!genRes.ok) throw new Error(genData.error || 'Generate Failed');
           
           currentEwb = genData.ewayBillNo;
           await saveHealedEwb(gc.id, currentEwb);
        } 
        else if (gc.ewbAge > 15) {
           // BUCKET 2: Regenerate
           const regRes = await fetch(`http://127.0.0.1:${serverPort}/api/ewaybill/regenerate?company=${companyStr}`, {
             method: 'POST',
             headers: { 'Content-Type': 'application/json', 'Authorization': authHeader },
             body: JSON.stringify({ company: companyStr, ewbRawData: gc.ewbRawData, vehicleNo: vNo })
           });
           const regData = await regRes.json();
           if (!regRes.ok) throw new Error(regData.error || 'Regenerate Failed');
           
           currentEwb = regData.ewayBillNo;
           await saveHealedEwb(gc.id, currentEwb);
        }
        else {
           // BUCKET 1: Update Part B
           const updRes = await fetch(`http://127.0.0.1:${serverPort}/api/ewaybill/update-part-b?company=${companyStr}`, {
             method: 'POST',
             headers: { 'Content-Type': 'application/json', 'Authorization': authHeader },
             body: JSON.stringify({ company: companyStr, ewbNo: currentEwb, vehicleNo: vNo })
           });
           const updData = await updRes.json();
           
           if (!updRes.ok) {
              const errorMsg = (updData.error || '').toLowerCase();
              if (errorMsg.includes('expired') || errorMsg.includes('validity') || errorMsg.includes('343')) {
                 // Fallback to Regenerate
                 const regRes = await fetch(`http://127.0.0.1:${serverPort}/api/ewaybill/regenerate?company=${companyStr}`, {
                   method: 'POST',
                   headers: { 'Content-Type': 'application/json', 'Authorization': authHeader },
                   body: JSON.stringify({ company: companyStr, ewbRawData: gc.ewbRawData, vehicleNo: vNo })
                 });
                 const regData = await regRes.json();
                 if (!regRes.ok) throw new Error(regData.error || 'Regenerate Fallback Failed');
                 
                 currentEwb = regData.ewayBillNo;
                 await saveHealedEwb(gc.id, currentEwb);
              } else {
                 throw new Error(updData.error || 'Part B Update Failed');
              }
           }
        }
        
        healedGcs.push({ ...gc, privateMark: currentEwb, ewbStatus: 'Valid', ewbAge: 0 });
      } catch (e) {
        console.error("Internal GC Error:", e);
        throw new Error(`GC ${gc.gcNumber} Failed: ${e.message}`);
      }
    }
    
    res.json({ healedGcs });
  } catch (err) {
    console.error("Bulk Heal Fatal Error:", err);
    res.status(500).json({ error: err.message });
  }
});

// ==========================================
// PURE DATABASE LATENCY TESTER
// ==========================================
app.get('/api/test-db-ping', async (req, res) => {
  try {
    const start = Date.now();
    await prisma.$queryRaw`SELECT 1`;
    const dbLatencyMs = Date.now() - start;
    res.json({ 
      serverRegion: "Railway (Singapore)",
      databaseRegion: "Supabase (Mumbai)",
      trueDatabaseLatency: `${dbLatencyMs} ms`,
      message: "This represents the actual speed between your backend server and your database, completely ignoring your local Wi-Fi speed."
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/ewaybill/update-part-b', paidApiLimiter, async (req, res) => {
  try {
    const { company, ewbNo, vehicleNo } = req.body;
    const companyStr = req.query.company || company || 'AP';
    const { gstin, clientId, clientSecret, email } = getWhitebooksAuth(companyStr);

    const updUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/vehewb?email=${encodeURIComponent(email)}`;
    
    const payload = {
      ewbNo: Number(ewbNo?.toString().replace(/\s+/g, '')),
      vehicleNo: vehicleNo,
      fromPlace: "Sivakasi", // Assuming Origin
      fromState: 33, // TN Code
      reasonCode: "1", // 1 = Due to Break Down / First Time
      reasonRem: "Initial Lorry Assignment",
      transMode: "1" // 1 = Road
    };

    const { response, data } = await whitebooksRequest(companyStr, updUrl, { method: 'POST', body: payload });
    if (!response.ok || data.status_cd === "0" || data.status_cd === 0) {
      const errMsg = parseNICError(data, "Failed to update Part B");
      insertAuditLog(req, 'EWB_PARTB_FAILED', 'EWAYBILL', String(ewbNo || ''), `Part-B failed (${companyStr}, ${vehicleNo || '-'}): ${errMsg}`);
      throw new Error(errMsg);
    }

    insertAuditLog(req, 'EWB_PARTB_UPDATED', 'EWAYBILL', String(ewbNo || ''), `Part-B updated (${companyStr}) → Vehicle ${vehicleNo || '-'}`);
    res.json({ success: true, ewayBillNo: ewbNo, data: data.data || data, status: 'Updated' });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/ewaybill/reassign', paidApiLimiter, async (req, res) => {
  try {
    const { ewbNo, currentCompany, targetCompany } = req.body;
    
    if (!ewbNo || !currentCompany || !targetCompany) {
      return res.status(400).json({ error: 'Missing required parameters' });
    }
    
    const clientId = process.env.WHITEBOOKS_CLIENT_ID?.trim();
    const clientSecret = process.env.WHITEBOOKS_CLIENT_SECRET?.trim();
    const email = process.env.WHITEBOOKS_EMAIL?.trim();

    let username, password, gstin;
    if (currentCompany === 'BELL') {
      username = process.env.BELL_WHITEBOOKS_USERNAME?.trim();
      password = process.env.BELL_WHITEBOOKS_PASSWORD?.trim();
      gstin = process.env.BELL_WHITEBOOKS_GSTIN?.trim();
    } else {
      username = process.env.WHITEBOOKS_USERNAME?.trim();
      password = process.env.WHITEBOOKS_PASSWORD?.trim();
      gstin = process.env.WHITEBOOKS_GSTIN?.trim() || process.env.TRANSPORTER_GSTIN?.trim();
    }
    
    let targetGstin;
    if (targetCompany === 'BELL') {
      targetGstin = process.env.BELL_WHITEBOOKS_GSTIN?.trim();
    } else {
      targetGstin = process.env.WHITEBOOKS_GSTIN?.trim() || process.env.TRANSPORTER_GSTIN?.trim();
    }

    if (!gstin || !targetGstin) {
      throw new Error(`Missing WhiteBooks Credentials for reassignment`);
    }

    // 2. Reassign to TARGET company GSTIN
    const updUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/updatetransporter?email=${encodeURIComponent(email)}`;
    const { response, data } = await whitebooksRequest(currentCompany, updUrl, {
      method: 'POST',
      body: {
        ewbNo: Number(ewbNo?.toString().replace(/\s+/g, '')),
        transporterId: targetGstin
      }
    });
    if (!response.ok || data.status_cd === "0" || data.status_cd === 0) {
       const errMsg = parseNICError(data, "Failed to reassign transporter");
       insertAuditLog(req, 'EWB_REASSIGN_FAILED', 'EWAYBILL', String(ewbNo || ''), `Reassign ${currentCompany} → ${targetCompany} failed: ${errMsg}`);
       throw new Error(errMsg);
    }

    insertAuditLog(req, 'EWB_REASSIGNED', 'EWAYBILL', String(ewbNo || ''), `Reassigned transporter ${currentCompany} → ${targetCompany}`);
    res.json({ success: true, message: `Successfully reassigned to ${targetCompany}` });

  } catch (error) {
    console.error("Transporter Reassign Error:", error);
    res.status(500).json({ error: error.message || 'Failed to reassign transporter' });
  }
});

app.post('/api/ewaybill/cewb', paidApiLimiter, async (req, res) => {
  try {
    const { vehicleNo, fromPlace, transDocNo, transDocDate, ewbNos } = req.body;
    const isBell = req.query.company === 'BELL';
    
    // Select credentials
    const clientId = process.env.WHITEBOOKS_CLIENT_ID?.trim();
    const clientSecret = process.env.WHITEBOOKS_CLIENT_SECRET?.trim();
    const email = process.env.WHITEBOOKS_EMAIL?.trim();
    
    let username, password, gstin;
    if (isBell) {
      username = process.env.BELL_WHITEBOOKS_USERNAME?.trim();
      password = process.env.BELL_WHITEBOOKS_PASSWORD?.trim();
      gstin = process.env.BELL_WHITEBOOKS_GSTIN?.trim();
    } else {
      username = process.env.WHITEBOOKS_USERNAME?.trim();
      password = process.env.WHITEBOOKS_PASSWORD?.trim();
      gstin = process.env.WHITEBOOKS_GSTIN?.trim() || process.env.TRANSPORTER_GSTIN?.trim();
    }

    if (!clientId || !clientSecret || !email || !gstin) {
      throw new Error(`Missing WhiteBooks Credentials for ${isBell ? 'BELL' : 'AP'}`);
    }

    // 2. Build CEWB Payload (auto-detect Karnataka state 29 for Bengaluru dispatches)
    const resolvedFromPlace = (fromPlace || "Sivakasi").toString().trim();
    const isKarnataka = resolvedFromPlace.toUpperCase().includes('BENGALURU') || resolvedFromPlace.toUpperCase().includes('BANGALORE');
    const cewbPayload = {
      vehicleNo: vehicleNo,
      fromPlace: resolvedFromPlace,
      fromState: isKarnataka ? 29 : 33,
      transMode: "1", // Road
      ...(transDocNo ? { transDocNo } : {}),
      ...(transDocDate ? { transDocDate } : {}),
      tripSheetEwbBills: ewbNos.map(no => ({ ewbNo: Number(no?.toString().replace(/\s+/g, '')) }))
    };

    // 3. Post to WhiteBooks CEWB URL
    const cewbUrl = `https://api.whitebooks.in/ewaybillapi/v1.03/ewayapi/gencewb?email=${encodeURIComponent(email)}`;
    const { response, data: cewbData } = await whitebooksRequest(isBell ? 'BELL' : 'AP', cewbUrl, {
      method: 'POST',
      body: cewbPayload
    });
    if (!response.ok || cewbData.status_cd === "0" || cewbData.status_cd === 0) {
       const errMsg = parseNICError(cewbData, "Failed to generate CEWB");
       insertAuditLog(req, 'CEWB_FAILED', 'EWAYBILL', String(transDocNo || vehicleNo || 'CEWB'), `CEWB failed (${isBell ? 'BELL' : 'AP'}, ${(ewbNos || []).length} EWBs): ${errMsg}`);
       throw new Error(errMsg);
    }

    const outCewb = cewbData.data || cewbData;
    const cewbNo = outCewb?.cEwbNo || outCewb?.cewbNo || outCewb?.tripSheetNo || 'GENERATED';
    insertAuditLog(req, 'CEWB_GENERATED', 'EWAYBILL', String(cewbNo), `CEWB #${cewbNo} generated (${isBell ? 'BELL' : 'AP'}) for ${vehicleNo || '-'} with ${(ewbNos || []).length} EWBs`);
    res.json(outCewb);
  } catch (error) {
    res.status(500).json({ error: error.message });
  }
});

// Log GC/GDM Print or Share events (for reprint tracking & full GC lifeline)
app.post('/api/audit/print-event', async (req, res) => {
  try {
    const entity = String(req.body?.entity || 'GCS').toUpperCase();
    const entityId = String(req.body?.entityId || '').trim();
    const mode = String(req.body?.mode || 'PRINT').toUpperCase(); // PRINT or SHARE
    if (!entityId) return res.status(400).json({ error: 'entityId required' });
    await insertAuditLog(req, mode === 'SHARE' ? 'PDF_SHARED' : 'PDF_PRINTED', entity, entityId, `${mode === 'SHARE' ? 'Shared' : 'Printed'} ${entity} PDF for ${entityId}`);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ error: 'Failed to log print event' });
  }
});

// Complete chronological lifeline for any GC (Admin-Only: Booking → Edits → Freight → Prints → EWB/CEWB → GDM Dispatch → Delivery)
app.get('/api/gcs/:gcNumber/lifeline', async (req, res) => {
  try {
    if (String(req.user?.role || '').toLowerCase() !== 'admin') {
      return res.status(403).json({ error: 'Admin access required to view GC Lifeline.' });
    }
    const rawParam = String(req.params.gcNumber || '').trim();
    const isNumericId = /^\d+$/.test(rawParam);
    const gc = await prisma.gC.findFirst({
      where: isNumericId
        ? { id: parseInt(rawParam, 10) }
        : { gcNumber: { equals: rawParam, mode: 'insensitive' } },
      include: {
        consignor: { select: { name: true, city: true } },
        consignee: { select: { name: true, city: true } },
        goods: true,
        gdm: { include: { vehicle: { select: { vehicleNumber: true } } } },
        trackingLogs: { orderBy: { timestamp: 'asc' } },
      },
      orderBy: { id: 'desc' },
    });
    if (!gc) return res.status(404).json({ error: 'GC not found' });

    const idCandidates = [gc.gcNumber, String(gc.id)];
    if (gc.ewbNumber) idCandidates.push(String(gc.ewbNumber));
    if (gc.gdm?.gdmNumber) idCandidates.push(gc.gdm.gdmNumber);
    if (gc.gdm?.cewbNumber) idCandidates.push(gc.gdm.cewbNumber);

    const auditLogs = await prisma.auditLog.findMany({
      where: {
        OR: [
          { entityId: { in: idCandidates } },
          { details: { contains: gc.gcNumber, mode: 'insensitive' } },
          ...(gc.ewbNumber ? [{ details: { contains: String(gc.ewbNumber), mode: 'insensitive' } }] : []),
        ],
      },
      orderBy: { createdAt: 'asc' },
      take: 100,
    });

    const timeline = [];
    // 1. Booking event
    timeline.push({
      timestamp: gc.date,
      stage: 'BOOKED',
      actor: 'ERP',
      title: `GC ${gc.gcNumber} Created (${gc.type || 'Regular'})`,
      details: `${gc.consignor?.name || '-'} → ${gc.consignee?.name || '-'} (${gc.consignee?.city || '-'}) • Godown ${gc.godown || '-'} • ${gc.freightType || 'To Pay'} ₹${gc.freightTotal || 0}`,
    });

    // 2. TrackingLogs (EWB fetched, status changes)
    for (const tl of gc.trackingLogs || []) {
      timeline.push({
        timestamp: tl.timestamp,
        stage: tl.actionType || 'TRACKING',
        actor: 'System',
        title: tl.actionType || 'Tracking Update',
        details: tl.description || '',
      });
    }

    // 3. AuditLogs (Creates, Edits, Freight Drops, Prints, Shares, EWB Reassign/Part-B/CEWB)
    for (const al of auditLogs) {
      timeline.push({
        timestamp: al.createdAt,
        stage: al.action,
        actor: al.username || al.userRole || 'System',
        title: `${al.action} (${al.entity})`,
        details: al.details || '',
      });
    }

    // 4. GDM Dispatch event
    if (gc.gdm) {
      timeline.push({
        timestamp: gc.gdm.date,
        stage: 'DISPATCHED',
        actor: gc.gdm.driverName || 'Dispatch',
        title: `Loaded & Dispatched on GDM ${gc.gdm.gdmNumber}`,
        details: `Lorry ${gc.gdm.vehicle?.vehicleNumber || '-'} • Driver ${gc.gdm.driverName || '-'} • CEWB: ${gc.gdm.cewbNumber || 'Not Generated'}`,
      });
    }

    timeline.sort((a, b) => new Date(a.timestamp) - new Date(b.timestamp));

    res.json({
      gcNumber: gc.gcNumber,
      status: gc.status,
      ewbNumber: gc.ewbNumber,
      gdmNumber: gc.gdm?.gdmNumber || null,
      printCount: auditLogs.filter((a) => a.action === 'PDF_PRINTED').length,
      shareCount: auditLogs.filter((a) => a.action === 'PDF_SHARED').length,
      eventCount: timeline.length,
      timeline,
    });
  } catch (err) {
    console.error('[GC Lifeline] Error:', err);
    res.status(500).json({ error: 'Failed to load GC lifeline' });
  }
});

// ==========================================
// TRIPS & UNASSIGNED GDMS API
// ==========================================

// Get GDMs pending CEWB generation
app.get('/api/gdms/pending-cewb', async (req, res) => {
  try {
    const branch = req.query.branch || 'MAIN';
    // We want GDMs that do NOT have a cewbNumber, but have a vehicleId (meaning they are assigned to a lorry)
    const gdms = await prisma.gDM.findMany({
      where: { 
        branch,
        OR: [
          { cewbNumber: null },
          { cewbNumber: '' }
        ],
        vehicleId: { not: null }
      },
      include: {
        vehicle: true,
        gcs: {
          include: {
            consignee: true,
            goods: true,
            consignor: true
          }
        }
      },
      orderBy: { id: 'desc' }
    });
    res.json(gdms);
  } catch (error) {
    console.error('Pending CEWB Error:', error);
    res.status(500).json({ error: 'Failed to fetch pending GDMs' });
  }
});

// Attach Master CEWB to multiple GDMs
app.post('/api/gdms/attach-master-cewb', async (req, res) => {
  try {
    const { gdmIds, cewbNumber } = req.body;
    
    if (!gdmIds || !Array.isArray(gdmIds) || gdmIds.length === 0 || !cewbNumber) {
      return res.status(400).json({ error: 'Missing gdmIds or cewbNumber' });
    }

    await prisma.gDM.updateMany({
      where: { id: { in: gdmIds } },
      data: { cewbNumber }
    });

    res.json({ success: true, message: 'Master CEWB attached to selected GDMs' });
  } catch (error) {
    console.error('Attach Master CEWB Error:', error);
    res.status(500).json({ error: 'Failed to attach Master CEWB' });
  }
});

// Get all unassigned GDMs (GDMs without a Trip)
app.get('/api/gdms-unassigned', async (req, res) => {
  try {
    let branch = req.query.branch || req.headers['x-branch-id'] || 'MAIN';
    if (req.user && req.user.role !== 'admin') branch = req.user.branch;
    const showAll = req.query.all === '1' && req.user?.role === 'admin';
    const whereClause = { tripId: null };
    if (!showAll && branch && branch !== 'ALL') whereClause.branch = branch;
    const gdms = await prisma.gDM.findMany({
      where: whereClause,
      include: {
        vehicle: true,
        gcs: {
          include: {
            consignor: true,
            consignee: true
          }
        }
      },
      orderBy: { id: 'desc' }
    });
    res.json(gdms);
  } catch (error) {
    res.status(500).json({ error: 'Failed to fetch unassigned GDMs' });
  }
});

async function generateNextTripNumber() {
  const year = new Date().getFullYear();
  const prefix = `TRIP-${year}-`;
  const lastTrip = await prisma.trip.findFirst({
    where: { tripNumber: { startsWith: prefix } },
    orderBy: { id: 'desc' },
    select: { tripNumber: true }
  });
  let nextSeq = 1;
  if (lastTrip?.tripNumber) {
    const tail = parseInt(lastTrip.tripNumber.slice(prefix.length), 10);
    if (!isNaN(tail) && tail >= 1) nextSeq = tail + 1;
  }
  return `${prefix}${String(nextSeq).padStart(4, '0')}`;
}

app.get('/api/trips/next-number', async (req, res) => {
  try {
    const tripNumber = await generateNextTripNumber();
    res.json({ tripNumber });
  } catch (error) {
    res.status(500).json({ error: 'Failed to generate trip number' });
  }
});

// Create a new Trip and assign GDMs
app.post('/api/trips', async (req, res) => {
  try {
    const {
      tripNumber, date, vehicleId, driverName, driverPhone,
      lorryHire, advancePaid, balanceAmount, additions, deductions, remarks, gdmIds,
      sourcedBy, brokerName, loadingPayer, loadingCharge, commissionAmount, commissionDetails, branch
    } = req.body;

    const finalTripNumber = (!tripNumber || String(tripNumber).trim().toUpperCase() === 'AUTO')
      ? await generateNextTripNumber()
      : String(tripNumber).trim();

    const parsedVehicleId = vehicleId ? parseInt(vehicleId, 10) : null;
    const hire = parseFloat(lorryHire) || 0;
    const adv = parseFloat(advancePaid) || 0;
    const comm = parseFloat(commissionAmount) || 0;
    const add = parseFloat(additions) || 0;
    const ded = parseFloat(deductions) || 0;
    const computedBalance = balanceAmount !== undefined && balanceAmount !== null
      ? (parseFloat(balanceAmount) || 0)
      : Math.max(0, hire + add - ded - comm - adv);

    const trip = await prisma.trip.create({
      data: {
        tripNumber: finalTripNumber,
        branch: branch || req.user?.branch || req.headers['x-branch-id'] || 'MAIN',
        date: date ? new Date(date) : new Date(),
        vehicleId: parsedVehicleId,
        driverName: driverName || '',
        driverPhone: driverPhone || '',
        lorryHire: hire,
        advancePaid: adv,
        balanceAmount: computedBalance,
        sourcedBy: sourcedBy || 'Direct',
        brokerName: brokerName || '',
        loadingPayer: loadingPayer || 'Transport',
        loadingCharge: parseFloat(loadingCharge) || 0,
        commissionAmount: comm,
        commissionDetails: commissionDetails || '',
        additions: add,
        deductions: ded,
        remarks: remarks || '',
        status: 'Active'
      }
    });

    if (Array.isArray(gdmIds) && gdmIds.length > 0) {
      const cleanIds = gdmIds.map((id) => parseInt(id, 10)).filter((id) => !isNaN(id) && id > 0);
      if (cleanIds.length > 0) {
        await prisma.gDM.updateMany({
          where: { id: { in: cleanIds } },
          data: { tripId: trip.id }
        });
      }
    }

    res.json({ message: 'Trip created successfully', trip });
  } catch (error) {
    console.error('Create Trip error:', error);
    res.status(500).json({ error: 'Failed to create Trip' });
  }
});

// Update an Active Trip
app.put('/api/trips/:id', async (req, res) => {
  try {
    const tripId = parseInt(req.params.id, 10);
    if (isNaN(tripId) || tripId <= 0) return res.status(400).json({ error: 'Valid Trip ID required' });

    const existing = await prisma.trip.findUnique({ where: { id: tripId } });
    if (!existing) return res.status(404).json({ error: 'Trip not found' });
    if (existing.status === 'Settled') {
      return res.status(400).json({ error: 'Cannot edit an already settled Trip' });
    }

    const {
      vehicleId, driverName, driverPhone, lorryHire, advancePaid, balanceAmount,
      additions, deductions, remarks, sourcedBy, brokerName,
      loadingPayer, loadingCharge, commissionAmount, commissionDetails
    } = req.body;

    const hire = lorryHire !== undefined ? (parseFloat(lorryHire) || 0) : (existing.lorryHire || 0);
    const adv = advancePaid !== undefined ? (parseFloat(advancePaid) || 0) : (existing.advancePaid || 0);
    const comm = commissionAmount !== undefined ? (parseFloat(commissionAmount) || 0) : (existing.commissionAmount || 0);
    const add = additions !== undefined ? (parseFloat(additions) || 0) : (existing.additions || 0);
    const ded = deductions !== undefined ? (parseFloat(deductions) || 0) : (existing.deductions || 0);
    const computedBalance = balanceAmount !== undefined && balanceAmount !== null
      ? (parseFloat(balanceAmount) || 0)
      : Math.max(0, hire + add - ded - comm - adv);

    const parsedVehicleId = vehicleId !== undefined && vehicleId !== null && vehicleId !== ''
      ? parseInt(vehicleId, 10)
      : undefined;

    const updated = await prisma.trip.update({
      where: { id: tripId },
      data: {
        ...(parsedVehicleId && !isNaN(parsedVehicleId) ? { vehicle: { connect: { id: parsedVehicleId } } } : {}),
        ...(driverName !== undefined && { driverName }),
        ...(driverPhone !== undefined && { driverPhone }),
        lorryHire: hire,
        advancePaid: adv,
        balanceAmount: computedBalance,
        additions: add,
        deductions: ded,
        ...(remarks !== undefined && { remarks }),
        ...(sourcedBy !== undefined && { sourcedBy }),
        ...(brokerName !== undefined && { brokerName }),
        ...(loadingPayer !== undefined && { loadingPayer }),
        ...(loadingCharge !== undefined && { loadingCharge: parseFloat(loadingCharge) || 0 }),
        commissionAmount: comm,
        ...(commissionDetails !== undefined && { commissionDetails }),
      }
    });
    res.json({ message: 'Trip updated successfully', trip: updated });
  } catch (error) {
    console.error('Update Trip error:', error);
    res.status(500).json({ error: 'Failed to update Trip' });
  }
});

// Delete an Active Trip (unlinks its GDMs cleanly)
app.delete('/api/trips/:id', async (req, res) => {
  try {
    const tripId = parseInt(req.params.id, 10);
    if (isNaN(tripId) || tripId <= 0) return res.status(400).json({ error: 'Valid Trip ID required' });

    const existing = await prisma.trip.findUnique({ where: { id: tripId } });
    if (!existing) return res.status(404).json({ error: 'Trip not found' });
    if (existing.status === 'Settled') {
      return res.status(400).json({ error: 'Cannot delete a Settled Trip' });
    }

    await prisma.$transaction([
      prisma.gDM.updateMany({ where: { tripId }, data: { tripId: null } }),
      prisma.trip.delete({ where: { id: tripId } })
    ]);
    res.json({ ok: true, message: 'Trip deleted and GDMs unlinked' });
  } catch (error) {
    console.error('Delete Trip error:', error);
    res.status(500).json({ error: 'Failed to delete Trip' });
  }
});

// Get all trips
app.get('/api/trips', async (req, res) => {
  try {
    const trips = await prisma.trip.findMany({
      include: {
        vehicle: true,
        gdms: {
          include: {
            gcs: {
              include: { consignee: true, goods: true }
            }
          }
        }
      },
      orderBy: { id: 'desc' }
    });
    res.json(trips);
  } catch (error) {
    res.status(500).json({ error: 'Failed to fetch Trips' });
  }
});

// Settle Trip (Attach GDMs and Allocate Consignee Payments)
app.post('/api/trips/:id/settle', async (req, res) => {
  try {
    const tripId = parseInt(req.params.id);
    if (isNaN(tripId) || tripId <= 0) {
      return res.status(400).json({ error: 'Valid Trip ID is required.' });
    }

    const existingTrip = await prisma.trip.findUnique({
      where: { id: tripId },
      select: { id: true, status: true, tripNumber: true }
    });
    if (!existingTrip) {
      return res.status(404).json({ error: 'Trip not found.' });
    }
    if (existingTrip.status === 'Settled') {
      return res.status(400).json({ error: `Trip ${existingTrip.tripNumber} is already settled and closed.` });
    }

    const { gdmIds, allocations, crossingAmount, returnAmount, additions, deductions, balanceAmount, remarks } = req.body;

    const transactionOps = [];

    // 1. Attach GDMs to the Trip if not already attached
    if (gdmIds && gdmIds.length > 0) {
      transactionOps.push(
        prisma.gDM.updateMany({
          where: { id: { in: gdmIds } },
          data: { tripId }
        })
      );
    }

    // 2. Update GC allocations (paidToDriver, paidToTransport)
    if (allocations && Array.isArray(allocations)) {
      for (const alloc of allocations) {
        transactionOps.push(
          prisma.gC.update({
            where: { id: alloc.gcId },
            data: {
              paidToDriver: alloc.paidToDriver || 0,
              paidToTransport: alloc.paidToTransport || 0
            }
          })
        );
      }
    }

    // 3. Mark Trip as Settled and store Crossing/Return & adjustments
    transactionOps.push(
      prisma.trip.update({
        where: { id: tripId },
        data: {
          status: 'Settled',
          crossingAmount: parseFloat(crossingAmount) || 0,
          returnAmount: parseFloat(returnAmount) || 0,
          ...(additions !== undefined && { additions: parseFloat(additions) || 0 }),
          ...(deductions !== undefined && { deductions: parseFloat(deductions) || 0 }),
          ...(balanceAmount !== undefined && { balanceAmount: parseFloat(balanceAmount) || 0 }),
          ...(remarks !== undefined && { remarks: String(remarks || '') }),
          settledDate: new Date()
        }
      })
    );

    const results = await prisma.$transaction(transactionOps);
    const updatedTrip = results[results.length - 1];

    res.json({ message: 'Trip settled successfully', trip: updatedTrip });
  } catch (error) {
    console.error('Settlement Error:', error);
    res.status(500).json({ error: 'Failed to settle Trip' });
  }
});

// ==========================================
// PARTY ACCOUNTS (LEDGER & PAYMENTS)
// ==========================================

// Log a lump sum payment
// Log a lump sum payment
app.post('/api/party-payments', async (req, res) => {
  try {
    const { partyType, partyId, amount, paymentMode, reference, remarks, date } = req.body;
    
    const parsedAmount = parseFloat(amount);
    if (isNaN(parsedAmount) || parsedAmount <= 0) {
      return res.status(400).json({ error: 'Payment amount must be greater than zero.' });
    }

    const parsedPartyId = parseInt(partyId);
    if (isNaN(parsedPartyId) || parsedPartyId <= 0) {
      return res.status(400).json({ error: 'Valid Party ID is required.' });
    }

    const rawType = (partyType || '').toLowerCase();
    const normalizedType = rawType.startsWith('consignee') ? 'Consignee' : 'Consignor';
    const branch = req.user?.branch || req.headers['x-branch-id'] || 'MAIN';

    const payment = await prisma.partyPayment.create({
      data: {
        partyType: normalizedType,
        partyId: parsedPartyId,
        amount: parsedAmount,
        paymentMode: paymentMode || 'Cash',
        reference: reference || null,
        remarks: remarks || null,
        branch,
        date: date ? new Date(date) : new Date()
      }
    });
    
    res.json({ message: 'Payment recorded successfully', payment });
  } catch (error) {
    console.error('Payment Error:', error);
    res.status(500).json({ error: 'Failed to record payment' });
  }
});

// Fetch running ledger for a party (Normalized for Consignee / Consignor)
app.get('/api/party-ledger/:partyType/:partyId', async (req, res) => {
  try {
    const rawType = (req.params.partyType || '').toLowerCase();
    const isConsignee = rawType.startsWith('consignee');
    const partyId = parseInt(req.params.partyId);

    if (isNaN(partyId) || partyId <= 0) {
      return res.status(400).json({ error: 'Invalid Party ID' });
    }

    // 1. Fetch all GCs for this party to build GC Debits & Credits
    const gcs = await prisma.gC.findMany({
      where: isConsignee ? { consigneeId: partyId } : { consignorId: partyId },
      include: {
        gdm: {
          include: { trip: true }
        }
      }
    });

    const ledgerEntries = [];

    gcs.forEach(gc => {
      // Create a Debit entry for the Freight (Only for applicable Freight Types)
      const freight = parseFloat(gc.freightTotal) || 0;
      let shouldDebit = false;
      if (!isConsignee && (gc.freightType === 'T.B.B.' || gc.freightType === 'To Be Billed' || gc.freightType === 'Billed')) shouldDebit = true;
      if (isConsignee && (gc.freightType === 'To Pay' || gc.freightType === 'ToPay')) shouldDebit = true;

      if (freight > 0 && shouldDebit) {
        ledgerEntries.push({
          id: `gc-debit-${gc.id}`,
          date: gc.date || new Date(),
          type: 'DEBIT',
          amount: freight,
          reference: `GC: ${gc.gcNumber}`,
          remarks: 'Freight Charges'
        });

        // If party paid an advance at booking, credit it to ledger
        const advancePaid = parseFloat(gc.advancePaid) || 0;
        if (advancePaid > 0) {
          ledgerEntries.push({
            id: `gc-adv-${gc.id}`,
            date: gc.date || new Date(),
            type: 'CREDIT',
            amount: advancePaid,
            reference: `GC Advance: ${gc.gcNumber}`,
            remarks: 'Advance Paid at Booking'
          });
        }
      }

      // Only credit trip-settlement collections to the party actually debited for this GC!
      if (shouldDebit) {
        const paidToDriver = parseFloat(gc.paidToDriver) || 0;
        if (paidToDriver > 0) {
          ledgerEntries.push({
            id: `gc-driver-${gc.id}`,
            date: gc.gdm?.trip?.settledDate || gc.gdm?.trip?.date || gc.date || new Date(),
            type: 'CREDIT',
            amount: paidToDriver,
            reference: `GC: ${gc.gcNumber}`,
            remarks: 'Paid to Driver (Trip Settlement)'
          });
        }

        const paidToTransport = parseFloat(gc.paidToTransport) || 0;
        if (paidToTransport > 0) {
          ledgerEntries.push({
            id: `gc-us-${gc.id}`,
            date: gc.gdm?.trip?.settledDate || gc.gdm?.trip?.date || gc.date || new Date(),
            type: 'CREDIT',
            amount: paidToTransport,
            reference: `GC: ${gc.gcNumber}`,
            remarks: 'Paid to Us (Trip Settlement)'
          });
        }
      }
    });

    // 2. Fetch all direct payments (supporting plural or singular casing in DB)
    const payments = await prisma.partyPayment.findMany({
      where: {
        partyType: {
          in: isConsignee 
            ? ['Consignee', 'consignee', 'consignees', 'CONSIGNEE']
            : ['Consignor', 'consignor', 'consignors', 'CONSIGNOR']
        },
        partyId
      }
    });

    payments.forEach(payment => {
      ledgerEntries.push({
        id: `pay-${payment.id}`,
        date: payment.date,
        type: 'CREDIT',
        amount: parseFloat(payment.amount),
        reference: payment.reference || `Payment: ${payment.paymentMode}`,
        remarks: payment.remarks
      });
    });

    // 3. Sort chronologically
    ledgerEntries.sort((a, b) => new Date(a.date) - new Date(b.date));

    // 4. Calculate running balance across full history
    let runningBalance = 0;
    const ledgerWithBalance = ledgerEntries.map(entry => {
      if (entry.type === 'DEBIT') runningBalance += entry.amount;
      if (entry.type === 'CREDIT') runningBalance -= entry.amount;
      return { ...entry, balance: runningBalance };
    });

    // Optional period filter with Opening Balance Brought Forward
    const fromDateRaw = req.query.fromDate ? new Date(`${String(req.query.fromDate).slice(0, 10)}T00:00:00.000Z`) : null;
    const toDateRaw = req.query.toDate ? new Date(`${String(req.query.toDate).slice(0, 10)}T23:59:59.999Z`) : null;
    const hasFrom = fromDateRaw && !Number.isNaN(fromDateRaw.getTime());
    const hasTo = toDateRaw && !Number.isNaN(toDateRaw.getTime());

    let openingBalance = 0;
    let periodRows = ledgerWithBalance;
    if (hasFrom || hasTo) {
      if (hasFrom) {
        for (const entry of ledgerWithBalance) {
          if (new Date(entry.date) < fromDateRaw) {
            openingBalance = entry.balance;
          } else {
            break;
          }
        }
      }
      periodRows = ledgerWithBalance.filter(entry => {
        const d = new Date(entry.date);
        if (hasFrom && d < fromDateRaw) return false;
        if (hasTo && d > toDateRaw) return false;
        return true;
      });
      if (hasFrom) {
        periodRows = [
          {
            id: 'opening-balance',
            date: fromDateRaw,
            type: openingBalance >= 0 ? 'DEBIT' : 'CREDIT',
            amount: Math.abs(openingBalance),
            balance: openingBalance,
            reference: 'Opening Balance (B/F)',
            remarks: 'Balance carried forward before selected period',
          },
          ...periodRows,
        ];
      }
    }

    const closingBalance = periodRows.length > 0 ? periodRows[periodRows.length - 1].balance : openingBalance;

    // 5. In-Memory Pagination
    const page = req.query.page ? parseInt(req.query.page) : undefined;
    const limit = req.query.limit ? parseInt(req.query.limit) : undefined;
    
    const total = periodRows.length;
    
    if (page && limit) {
      const skip = (page - 1) * limit;
      const paginatedLedger = periodRows.slice(skip, skip + limit);
      return res.json({ 
        ledger: paginatedLedger, 
        openingBalance,
        currentBalance: closingBalance,
        total,
        page,
        totalPages: Math.ceil(total / limit)
      });
    }

    // Fallback for unpaginated requests
    res.json({ ledger: periodRows, openingBalance, currentBalance: closingBalance, total });
  } catch (error) {
    console.error('Ledger Error:', error);
    res.status(500).json({ error: 'Failed to fetch ledger' });
  }
});

// ==========================================
// GODOWN PLANNER (VOICE AI SUPPORT)
// ==========================================
app.get('/api/godown-stock', async (req, res) => {
  try {
    let branch = req.query.branch || req.headers['x-branch-id'];
    if (req.user && req.user.role !== 'admin') branch = req.user.branch;
    // Opt-in: older apps get free stock only, in the same list format as before
    const includeDrafts = req.query.includeDrafts === '1';
    const whereClause = includeDrafts
      ? { OR: [stockWhere({ branch }), stockWhere({ branch, state: 'draft' })] }
      : stockWhere({ branch });
    const pendingGcs = await prisma.gC.findMany({
      where: whereClause,
      include: {
        consignor: true,
        consignee: true,
        goods: true,
        ...(includeDrafts ? { gdm: { select: { status: true } } } : {})
      },
      orderBy: { date: 'desc' }
    });

    // Optional bay-wise stock view: ?groupBy=godown (reads row-level GCItem.godown first)
    if (req.query.groupBy === 'godown') {
      const bayMap = {};
      pendingGcs.filter(gc => stockState(gc) === 'free').forEach(gc => {
        godownItems(gc).forEach(item => {
          const bay = ((item.godown || gc.godown || 'Unassigned') + '').trim() || 'Unassigned';
          if (!bayMap[bay]) {
            bayMap[bay] = {
              godown: bay,
              totalGCs: 0,
              totalArticles: 0,
              totalWeight: 0,
              _gcSet: new Set(),
              items: []
            };
          }
          bayMap[bay]._gcSet.add(gc.gcNumber);
          bayMap[bay].totalGCs = bayMap[bay]._gcSet.size;
          bayMap[bay].totalArticles += (item.articleCount || 0);
          bayMap[bay].totalWeight += (item.weight || 0);
          bayMap[bay].items.push({
            gcId: gc.id,
            gcNumber: gc.gcNumber,
            date: gc.date,
            consignorName: gc.consignor?.name || '-',
            consigneeName: gc.consignee?.name || '-',
            destination: gc.consignee?.city || '-',
            articles: item.articleCount || 0,
            units: item.units || '',
            description: item.description || '',
            weight: item.weight || 0
          });
        });
      });
      const result = Object.values(bayMap).map(({ _gcSet, ...rest }) => rest);
      return res.json(result);
    }
    
    // Group by Consignee
    const stockMap = {};
    pendingGcs.forEach(gc => {
      const items = godownItems(gc);
      if (items.length === 0) return;
      const { articles, weight } = sumItems(items);
      const cId = gc.consignee?.id || 'unknown';
      if (!stockMap[cId]) {
        stockMap[cId] = {
          consigneeName: gc.consignee?.name || 'Unknown',
          totalGCs: 0,
          totalArticles: 0,
          totalWeight: 0,
          gcs: [],
          ...(includeDrafts ? { draftGCs: 0, draftArticles: 0, draftWeight: 0 } : {})
        };
      }
      if (stockState(gc) === 'draft') {
        stockMap[cId].draftGCs += 1;
        stockMap[cId].draftArticles += articles;
        stockMap[cId].draftWeight += weight;
        return;
      }
      stockMap[cId].totalGCs += 1;
      stockMap[cId].totalArticles += articles;
      stockMap[cId].totalWeight += weight;
      stockMap[cId].gcs.push(gc.gcNumber);
    });

    const groupedStock = Object.values(stockMap);
    res.json(groupedStock);
  } catch (error) {
    console.error('Godown Error:', error);
    res.status(500).json({ error: 'Failed to fetch godown stock' });
  }
});

// ==========================================
// OCR / VISION AI (Gemini)
// ==========================================
app.post('/api/scan-ewb', async (req, res) => {
  try {
    const { imageBase64 } = req.body;
    if (!process.env.GEMINI_API_KEY) {
      return res.status(500).json({ error: 'Gemini API key is missing in backend.' });
    }

    const genAI = new GoogleGenerativeAI(process.env.GEMINI_API_KEY);
    const model = genAI.getGenerativeModel({ model: "gemini-2.5-flash" });

    const prompt = `Extract the E-Way Bill number (12 to 14 digits) from this image. 
    It is typically a 12 or 14 digit number without spaces, though it might be formatted with spaces or dashes. 
    Return ONLY the digits as a continuous string. If you cannot find a 12-14 digit E-Way Bill number, return "ERROR".`;

    const imagePart = {
      inlineData: {
        data: imageBase64.split(',')[1] || imageBase64,
        mimeType: "image/jpeg"
      }
    };

    const result = await model.generateContent([prompt, imagePart]);
    const response = await result.response;
    const text = response.text().trim().replace(/[^0-9]/g, '');

    if (text.length >= 12 && text.length <= 15) {
      res.json({ ewbNo: text });
    } else if (text.length > 15) {
      res.json({ ewbNo: text.substring(0, 14) });
    } else {
      res.status(400).json({ error: 'Could not find a clear 12-14 digit E-Way bill number.' });
    }
  } catch (error) {
    console.error('AI Scan Error:', error);
    res.status(500).json({ error: 'AI processing failed on the server.' });
  }
});

// Retail Quick Bill Photo OCR (Gemini Vision) — extracts Sender, Receiver, Phone, City, Articles & Invoice
app.post('/api/scan-retail-bill', async (req, res) => {
  try {
    const { imageBase64, mimeType } = req.body || {};
    if (!imageBase64 || typeof imageBase64 !== 'string') {
      return res.status(400).json({ error: 'Please provide a bill photo.' });
    }
    if (!process.env.GEMINI_API_KEY) {
      return res.status(500).json({ error: 'Gemini API key is missing in backend.' });
    }

    const genAI = new GoogleGenerativeAI(process.env.GEMINI_API_KEY);
    const model = genAI.getGenerativeModel({
      model: 'gemini-2.5-flash',
      generationConfig: { responseMimeType: 'application/json' },
    });

    const prompt = `You are an Indian transport logistics data-entry assistant (Tamil Nadu / Sivakasi).
Read the attached photo of a retail invoice, cash bill, parcel label, or handwritten slip (English or Tamil).
Extract the consignment details into this exact JSON schema (use "" for missing text and 0 for missing numbers):
{
  "senderName": "Shop or sender name (From / Consignor)",
  "senderPhone": "10-digit Indian mobile number of sender (digits only, or empty string)",
  "senderCity": "Sender city/town",
  "senderAddress": "Short sender address if printed",
  "senderGstin": "15-char GSTIN of sender if printed, else empty string",
  "receiverName": "Buyer or receiver name (To / Consignee)",
  "receiverPhone": "10-digit Indian mobile number of receiver (digits only, or empty string)",
  "receiverCity": "Destination city/town of receiver (important!)",
  "receiverAddress": "Short receiver address if printed",
  "receiverPincode": "6-digit pincode if printed",
  "receiverGstin": "15-char GSTIN of receiver if printed, else empty string",
  "invoiceNumber": "Bill / Invoice number if printed",
  "invoiceValue": 0,
  "articles": 1,
  "goodsDescription": "Short goods description (e.g. Crackers, Printing, Parcels, Textile)"
}
Rules:
- Strip +91 / 0 prefix from phone numbers so each phone is 10 digits if possible.
- If multiple numbers exist for a party, pick the primary mobile number (starts with 6, 7, 8, or 9).
- If only "To" (receiver) is written on a parcel slip, leave sender fields empty.
- Keep names clean and uppercase/title-case without extra noise like "M/s" or "To:".
- If articles / boxes / bundles count is mentioned, put that integer in "articles", otherwise 1.`;

    const cleanBase64 = imageBase64.includes(',') ? imageBase64.split(',')[1] : imageBase64;
    const imagePart = {
      inlineData: {
        data: cleanBase64,
        mimeType: mimeType || 'image/jpeg',
      },
    };

    const result = await model.generateContent([prompt, imagePart]);
    const rawText = result.response.text().trim();
    const jsonMatch = rawText.match(/\{[\s\S]*\}/);
    const parsed = JSON.parse(jsonMatch ? jsonMatch[0] : rawText);

    const cleanPhone = (val) => {
      const digits = String(val || '').replace(/\D/g, '');
      if (digits.length > 10) return digits.slice(-10);
      return digits;
    };

    const data = {
      senderName: String(parsed.senderName || '').trim(),
      senderPhone: cleanPhone(parsed.senderPhone),
      senderCity: String(parsed.senderCity || '').trim(),
      senderAddress: String(parsed.senderAddress || '').trim(),
      senderGstin: String(parsed.senderGstin || '').trim().toUpperCase(),
      receiverName: String(parsed.receiverName || '').trim(),
      receiverPhone: cleanPhone(parsed.receiverPhone),
      receiverCity: String(parsed.receiverCity || '').trim(),
      receiverAddress: String(parsed.receiverAddress || '').trim(),
      receiverPincode: String(parsed.receiverPincode || '').replace(/\D/g, '').slice(0, 6),
      receiverGstin: String(parsed.receiverGstin || '').trim().toUpperCase(),
      invoiceNumber: String(parsed.invoiceNumber || '').trim(),
      invoiceValue: Number(parsed.invoiceValue) || 0,
      articles: Math.max(1, parseInt(parsed.articles, 10) || 1),
      goodsDescription: String(parsed.goodsDescription || 'Retail Goods').trim() || 'Retail Goods',
    };

    res.json({ ok: true, data });
  } catch (error) {
    console.error('Retail Bill AI Scan Error:', error);
    res.status(500).json({ error: error.message || 'Could not read bill photo. Please try a clearer photo.' });
  }
});

app.post('/api/godown-ai', async (req, res) => {
  try {
    const { audioData, queryText, mimeType, stockContext } = req.body;
    
    if (!process.env.GEMINI_API_KEY) {
      return res.status(500).json({ reply: 'Gemini API key is missing in backend.' });
    }

    const genAI = new GoogleGenerativeAI(process.env.GEMINI_API_KEY);
    const model = genAI.getGenerativeModel({ model: "gemini-2.5-flash" });

    const hasAudio = audioData && typeof audioData === 'string' && audioData.trim().length > 0;
    const prompt = `
      You are a helpful Tamil warehouse assistant for a 70-year-old owner.
      He will ask a question about the pending godown stock (${hasAudio ? 'in the attached Tamil audio' : `text query: "${queryText || ''}"`}).
      Here is the current live stock data: ${JSON.stringify(stockContext)}
      
      Figure out which consignee or total he is asking about.
      You MUST reply ONLY with a JSON object in this exact format. Do not use markdown blocks (\`\`\`json):
      {
        "reply": "The short, natural, polite Tamil sentence answering his question. Use numbers clearly.",
        "filteredConsignees": ["Exact Consignee Name 1", "Exact Consignee Name 2"] 
      }
      Rule: 'filteredConsignees' should be an array of the exact consigneeName strings from the data that match his query. Leave it empty [] if he asks for total/all.
    `;

    let parts = [prompt];
    if (hasAudio) {
      parts.push({
        inlineData: {
          data: audioData.split(',')[1] || audioData,
          mimeType: mimeType || 'audio/webm'
        }
      });
    }

    const result = await model.generateContent(parts);
    const response = await result.response;
    let responseText = response.text().trim();
    
    // Strip markdown if the AI includes it despite instructions
    if (responseText.startsWith('\`\`\`json')) {
      responseText = responseText.replace(/\`\`\`json/g, '').replace(/\`\`\`/g, '').trim();
    }
    if (responseText.startsWith('\`\`\`')) {
       responseText = responseText.replace(/\`\`\`/g, '').trim();
    }

    const aiJson = JSON.parse(responseText);
    const textReply = aiJson.reply;
    const filteredConsignees = aiJson.filteredConsignees || [];

    let audioBase64 = null;
    
    // If Google Cloud TTS is configured, convert text to premium audio
    if (process.env.GOOGLE_CLOUD_API_KEY) {
      try {
        const ttsRes = await fetch(`https://texttospeech.googleapis.com/v1/text:synthesize?key=${process.env.GOOGLE_CLOUD_API_KEY}`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            input: { text: textReply },
            voice: { languageCode: 'ta-IN', name: 'ta-IN-Standard-B' }, // High quality Male Tamil Voice
            audioConfig: { audioEncoding: 'MP3' }
          })
        });
        
        if (ttsRes.ok) {
          const ttsData = await ttsRes.json();
          audioBase64 = ttsData.audioContent;
        } else {
          console.error("TTS Failed", await ttsRes.text());
        }
      } catch (ttsErr) {
        console.error("TTS Request Error", ttsErr);
      }
    }

    res.json({ reply: textReply, audioBase64, filteredConsignees });
  } catch (error) {
    console.error('AI Error:', error);
    res.status(500).json({ reply: "மன்னிக்கவும், AI சிஸ்டமில் பிழை ஏற்பட்டுள்ளது. (AI System Error)" });
  }
});

// ==========================================
// DAILY ACCOUNTS (EXPENSES & INCOME)
// ==========================================

// Get all daily transactions (with optional date filtering later)
app.get('/api/daily-transactions', async (req, res) => {
  try {
    const page = req.query.page ? parseInt(req.query.page) : undefined;
    const limit = req.query.limit ? parseInt(req.query.limit) : undefined;
    let branch = req.query.branch || req.headers['x-branch-id'];
    if (req.user && req.user.role !== 'admin') branch = req.user.branch;
    const baseWhere = (branch && branch !== 'ALL') ? { branch } : {};
    const fromDateRaw = req.query.fromDate ? new Date(`${String(req.query.fromDate).slice(0, 10)}T00:00:00.000Z`) : null;
    const toDateRaw = req.query.toDate ? new Date(`${String(req.query.toDate).slice(0, 10)}T23:59:59.999Z`) : null;
    const hasFrom = fromDateRaw && !Number.isNaN(fromDateRaw.getTime());
    const hasTo = toDateRaw && !Number.isNaN(toDateRaw.getTime());

    const whereClause = { ...baseWhere };
    if (hasFrom || hasTo) {
      whereClause.date = {
        ...(hasFrom ? { gte: fromDateRaw } : {}),
        ...(hasTo ? { lte: toDateRaw } : {}),
      };
    }

    let openingBalance = 0;
    if (hasFrom) {
      const priorAggregates = await prisma.dailyTransaction.groupBy({
        by: ['type'],
        where: { ...baseWhere, date: { lt: fromDateRaw } },
        _sum: { amount: true },
      });
      let priorIn = 0;
      let priorOut = 0;
      priorAggregates.forEach(agg => {
        if (agg.type === 'INCOME') priorIn = agg._sum.amount || 0;
        if (agg.type === 'EXPENSE') priorOut = agg._sum.amount || 0;
      });
      openingBalance = priorIn - priorOut;
    }

    // Calculate branch-scoped totals regardless of pagination
    const allAggregates = await prisma.dailyTransaction.groupBy({
      by: ['type'],
      where: whereClause,
      _sum: { amount: true }
    });
    
    let totalIncome = 0;
    let totalExpense = 0;
    
    allAggregates.forEach(agg => {
      if (agg.type === 'INCOME') totalIncome = agg._sum.amount || 0;
      if (agg.type === 'EXPENSE') totalExpense = agg._sum.amount || 0;
    });

    if (page && limit) {
      const skip = (page - 1) * limit;
      const [transactions, total] = await Promise.all([
        prisma.dailyTransaction.findMany({
          where: whereClause,
          orderBy: { date: 'desc' },
          skip,
          take: limit
        }),
        prisma.dailyTransaction.count({ where: whereClause })
      ]);
      
      return res.json({
        data: transactions,
        openingBalance,
        totalIncome,
        totalExpense,
        netBalance: openingBalance + totalIncome - totalExpense,
        total,
        page,
        totalPages: Math.ceil(total / limit)
      });
    }

    // Fallback for unpaginated
    const transactions = await prisma.dailyTransaction.findMany({
      where: whereClause,
      orderBy: { date: 'desc' }
    });
    res.json({
       data: transactions,
       openingBalance,
       totalIncome,
       totalExpense,
       netBalance: openingBalance + totalIncome - totalExpense,
       total: transactions.length
    });
  } catch (error) {
    console.error('Daily Tx Error:', error);
    res.status(500).json({ error: 'Failed to fetch transactions' });
  }
});

// Create a new daily transaction
app.post('/api/daily-transactions', async (req, res) => {
  try {
    const { date, type, category, amount, paymentMode, description, reference } = req.body;
    
    const parsedAmount = parseFloat(amount);
    if (isNaN(parsedAmount) || parsedAmount <= 0) {
      return res.status(400).json({ error: 'Transaction amount must be greater than zero.' });
    }

    const normalizedType = (type || '').toUpperCase();
    if (normalizedType !== 'INCOME' && normalizedType !== 'EXPENSE') {
      return res.status(400).json({ error: 'Transaction type must be INCOME or EXPENSE.' });
    }

    const branch = req.user?.branch || req.headers['x-branch-id'] || 'MAIN';

    const transaction = await prisma.dailyTransaction.create({
      data: {
        date: date ? new Date(date) : new Date(),
        type: normalizedType,
        category: category || 'Other',
        amount: parsedAmount,
        paymentMode: paymentMode || 'Cash',
        description: description ? description.toString().slice(0, 500) : null,
        reference: reference ? reference.toString().slice(0, 100) : null,
        branch
      }
    });
    res.json(transaction);
  } catch (error) {
    res.status(500).json({ error: 'Failed to record transaction' });
  }
});

// Delete a daily transaction
app.delete('/api/daily-transactions/:id', async (req, res) => {
  try {
    const parsedId = parseInt(req.params.id);
    if (isNaN(parsedId) || parsedId <= 0) {
      return res.status(400).json({ error: 'Valid Transaction ID required.' });
    }

    const existing = await prisma.dailyTransaction.findUnique({
      where: { id: parsedId }
    });
    if (!existing) {
      return res.status(404).json({ error: 'Transaction not found.' });
    }

    await prisma.dailyTransaction.delete({
      where: { id: parsedId }
    });
    res.json({ message: 'Transaction deleted successfully', deleted: existing });
  } catch (error) {
    res.status(500).json({ error: 'Failed to delete transaction' });
  }
});

// ==============================
// ADMIN DASHBOARD ENDPOINTS
// ==============================

// Ensure only admins can access these routes
const authorizeAdmin = (req, res, next) => {
  if (req.user?.role !== 'admin') {
    return res.status(403).json({ error: 'Forbidden: Admins only' });
  }
  next();
};

app.get('/api/admin/users', authorizeAdmin, async (req, res) => {
  try {
    const users = await prisma.user.findMany({
      orderBy: { id: 'desc' }
    });
    res.json(users);
  } catch (error) {
    res.status(500).json({ error: 'Failed to fetch users' });
  }
});

app.post('/api/admin/users', authorizeAdmin, async (req, res) => {
  try {
    const bcrypt = require('bcryptjs');
    const { username, pin, role, branch, permissions } = req.body;
    
    // Hash the PIN before saving
    const hashedPin = bcrypt.hashSync(pin, 10);
    
    const user = await prisma.user.create({
      data: { username, pin: hashedPin, role, branch, permissions }
    });
    res.json(user);
  } catch (error) {
    if (error.code === 'P2002') return res.status(400).json({ error: 'Username already exists' });
    res.status(500).json({ error: 'Failed to create user' });
  }
});

app.put('/api/admin/users/:id', authorizeAdmin, async (req, res) => {
  try {
    const bcrypt = require('bcryptjs');
    const { username, pin, role, branch, status, permissions } = req.body;
    
    const dataToUpdate = { username, role, branch, status, permissions };
    
    // Only update and hash the PIN if a new one was provided
    if (pin && pin.length >= 4 && !pin.startsWith('$2')) {
      dataToUpdate.pin = bcrypt.hashSync(pin, 10);
    }

    const userId = parseInt(req.params.id);
    const user = await prisma.user.update({
      where: { id: userId },
      data: dataToUpdate
    });
    // Immediately revoke active sessions if user was suspended
    if (status && status !== 'Active') {
      await prisma.session.deleteMany({ where: { userId } });
    }
    res.json(user);
  } catch (error) {
    if (error.code === 'P2002') return res.status(400).json({ error: 'Username already exists' });
    res.status(500).json({ error: 'Failed to update user' });
  }
});

app.delete('/api/admin/users/:id', authorizeAdmin, async (req, res) => {
  try {
    await prisma.user.delete({ where: { id: parseInt(req.params.id) } });
    res.json({ success: true });
  } catch (error) {
    res.status(500).json({ error: 'Failed to delete user' });
  }
});

app.post('/api/logout', authenticate, async (req, res) => {
  try {
    const authHeader = req.headers['authorization'];
    const token = authHeader && authHeader.split(' ')[1];
    if (token) {
      await prisma.session.deleteMany({ where: { token } }).catch(() => {});
    }
    const deviceId = String(req.headers['x-device-id'] || '').trim();
    if (deviceId) {
      connectedDevices.delete(deviceId);
    }
    res.json({ ok: true });
  } catch (error) {
    res.status(500).json({ error: 'Failed to logout cleanly' });
  }
});

app.get('/api/admin/sessions', authorizeAdmin, async (req, res) => {
  try {
    // Only get sessions active in the last 30 minutes (matching the 30m inactivity timeout)
    const thirtyMinsAgo = new Date(Date.now() - 30 * 60 * 1000);
    const sessions = await prisma.session.findMany({
      where: { lastActive: { gte: thirtyMinsAgo } },
      include: {
        user: { select: { username: true, role: true, branch: true } }
      },
      orderBy: { lastActive: 'desc' }
    });
    res.json(sessions);
  } catch (error) {
    res.status(500).json({ error: 'Failed to fetch active sessions' });
  }
});

app.get('/api/stats/overview', authorizeAdmin, async (req, res) => {
  try {
    const today = new Date();
    today.setHours(0, 0, 0, 0);
    const firstDayOfMonth = new Date(today.getFullYear(), today.getMonth(), 1);

    const [
      dailyGcs,
      monthlyGcs,
      activeTrucks,
      branchStats
    ] = await Promise.all([
      prisma.gC.aggregate({
        where: { date: { gte: today } },
        _sum: { freightTotal: true },
        _count: { id: true }
      }),
      prisma.gC.aggregate({
        where: { date: { gte: firstDayOfMonth } },
        _sum: { freightTotal: true },
        _count: { id: true }
      }),
      prisma.gDM.count({
        where: { status: { not: 'Delivered' } }
      }),
      prisma.gC.groupBy({
        by: ['branch'],
        where: { date: { gte: today } },
        _count: { id: true }
      })
    ]);

    res.json({
      dailyRevenue: dailyGcs._sum.freightTotal || 0,
      dailyCount: dailyGcs._count.id || 0,
      monthlyRevenue: monthlyGcs._sum.freightTotal || 0,
      monthlyCount: monthlyGcs._count.id || 0,
      activeTrucks,
      branchStats: branchStats.reduce((acc, curr) => {
        acc[curr.branch] = curr._count.id;
        return acc;
      }, { MAIN: 0, AP_BNG: 0, ALL: 0 })
    });
  } catch (error) {
    console.error('Analytics Error:', error);
    res.status(500).json({ error: 'Failed to fetch analytics' });
  }
});

app.delete('/api/admin/sessions/:id', authorizeAdmin, async (req, res) => {
  try {
    await prisma.session.delete({ where: { id: parseInt(req.params.id) } });
    res.json({ success: true });
  } catch (error) {
    res.status(500).json({ error: 'Failed to delete session' });
  }
});

const { collectFullBackupData, buildExcelBackupBuffer } = require('./utils/backupGenerator');
const { startBackupScheduler, sendBackupEmail } = require('./utils/backupScheduler');

function authorizeAdminOrBackupKey(req, res, next) {
  if (hasValidBackupKey(req)) {
    return next();
  }
  return authorizeAdmin(req, res, next);
}

// Registered BEFORE app.use('/api/admin', authorizeAdmin, qaRoutes) so x-backup-key isn't blocked by authorizeAdmin
app.get('/api/admin/backup', authorizeAdminOrBackupKey, async (req, res) => {
  try {
    const snapshot = await collectFullBackupData(prisma);
    const buffer = buildExcelBackupBuffer(snapshot);
    const dateStr = new Date().toISOString().split('T')[0];
    res.setHeader('Content-Disposition', `attachment; filename="ERP_Backup_${dateStr}.xlsx"`);
    res.setHeader('Content-Type', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    res.send(buffer);
  } catch (error) {
    console.error('Backup Error:', error);
    res.status(500).json({ error: 'Failed to generate backup' });
  }
});

app.get('/api/admin/backup-json', authorizeAdminOrBackupKey, async (req, res) => {
  try {
    const snapshot = await collectFullBackupData(prisma);
    const dateStr = new Date().toISOString().split('T')[0];
    res.setHeader('Content-Disposition', `attachment; filename="ERP_Snapshot_${dateStr}.json"`);
    res.setHeader('Content-Type', 'application/json; charset=utf-8');
    res.send(JSON.stringify(snapshot, null, 2));
  } catch (error) {
    console.error('JSON Backup Error:', error);
    res.status(500).json({ error: 'Failed to generate JSON backup' });
  }
});

app.post('/api/admin/send-backup-email', authorizeAdminOrBackupKey, async (req, res) => {
  try {
    const result = await sendBackupEmail(prisma, { triggerLabel: 'Manual Test (Railway)' });
    if (!result.sent) {
      return res.status(400).json({ status: 'skipped', ...result });
    }
    res.json({ status: 'ok', ...result });
  } catch (error) {
    console.error('Manual Backup Email Error:', error);
    res.status(500).json({ error: error.message || 'Failed to send backup email' });
  }
});

app.post('/api/admin/normalize-cities', authorizeAdminOrBackupKey, async (req, res) => {
  try {
    const result = await cleanupExistingCities(prisma);
    res.json({ status: 'ok', ...result });
  } catch (error) {
    console.error('Normalize Cities Error:', error);
    res.status(500).json({ error: error.message || 'Failed to normalize cities' });
  }
});

app.post('/api/admin/backfill-gst-verify', authorizeAdminOrBackupKey, async (req, res) => {
  try {
    const { enrichPartyWithGstVerification, GSTIN_REGEX } = require('./utils/gstAutoVerify');
    const { invalidateCache } = require('./middleware/cache');

    const includeApiOnly = req.query.includeApiOnly === 'true' || req.body?.includeApiOnly === true;
    const target = (req.query.target || req.body?.target || 'both').toString().toLowerCase();
    const limit = parseInt(req.query.limit || req.body?.limit || (includeApiOnly ? '50' : '200'), 10);
    const afterId = parseInt(req.query.afterId || req.body?.afterId || '0', 10);
    const allowedTypes = includeApiOnly
      ? ['EWB_LITE', 'EWB_LITE_WH', 'MANUAL', 'API_ONLY']
      : ['EWB_LITE', 'EWB_LITE_WH', 'MANUAL'];

    async function backfillModel(model, label) {
      const rows = await model.findMany({
        where: {
          id: { gt: afterId },
          isActive: true,
          migrationType: { in: allowedTypes },
          gstin: { not: null }
        },
        orderBy: { id: 'asc' },
        take: limit
      });
      const eligible = rows.filter(r => GSTIN_REGEX.test((r.gstin || '').trim().toUpperCase()));
      const lastId = rows.length > 0 ? rows[rows.length - 1].id : afterId;
      const verified = [];
      const failed = [];

      // Process 5 at a time for fast, polite throughput
      const CONCURRENCY = 5;
      for (let i = 0; i < eligible.length; i += CONCURRENCY) {
        const chunk = eligible.slice(i, i + CONCURRENCY);
        await Promise.all(chunk.map(async (r) => {
          const enriched = await enrichPartyWithGstVerification({
            name: r.name,
            stateCode: r.stateCode,
            rest: { gstin: r.gstin, migrationType: r.migrationType }
          });
          if (!enriched.verified) {
            failed.push({ id: r.id, name: r.name, gstin: (r.gstin || '').trim().toUpperCase() });
            return;
          }
          const updateData = {
            gstin: enriched.rest.gstin,
            legalName: enriched.rest.legalName || r.legalName,
            panNumber: enriched.rest.panNumber || r.panNumber,
            address: enriched.rest.address || r.address,
            city: enriched.rest.city || r.city,
            district: enriched.rest.district || r.district,
            state: enriched.rest.state || r.state,
            stateCode: enriched.stateCode || r.stateCode,
            pincode: enriched.rest.pincode || r.pincode,
            ...(enriched.rest.addresses ? { addresses: enriched.rest.addresses } : {}),
            migrationType: 'GST_VERIFIED'
          };
          try {
            await model.update({
              where: { id: r.id },
              data: { name: enriched.name || r.name, ...updateData }
            });
            verified.push({ id: r.id, oldName: r.name, newName: enriched.name || r.name, gstin: enriched.rest.gstin });
          } catch (err) {
            if (err.code === 'P2002') {
              // Keep existing name if verified trade name collides with another party in same branch
              await model.update({ where: { id: r.id }, data: updateData });
              verified.push({ id: r.id, oldName: r.name, newName: r.name, gstin: enriched.rest.gstin, keptNameDueToDuplicate: true });
            } else {
              failed.push({ id: r.id, name: r.name, gstin: enriched.rest.gstin, error: err.message });
            }
          }
        }));
      }

      const remaining = await model.count({
        where: {
          id: { gt: lastId },
          isActive: true,
          migrationType: { in: allowedTypes },
          gstin: { not: null }
        }
      });

      console.log(`[GST Backfill] ${label}: verified ${verified.length}/${eligible.length}, failed ${failed.length}, remaining ${remaining}`);
      return {
        batchFetched: rows.length,
        eligible: eligible.length,
        verifiedCount: verified.length,
        failedCount: failed.length,
        lastId,
        remaining,
        failed
      };
    }

    const consignors = (target === 'both' || target === 'consignors')
      ? await backfillModel(prisma.consignor, 'Consignors')
      : null;
    const consignees = (target === 'both' || target === 'consignees')
      ? await backfillModel(prisma.consignee, 'Consignees')
      : null;

    if (consignors) await invalidateCache('/api/consignors*');
    if (consignees) await invalidateCache('/api/consignees*');

    res.json({ status: 'ok', consignors, consignees });
  } catch (error) {
    console.error('GST Backfill Error:', error);
    res.status(500).json({ error: error.message || 'GST backfill failed' });
  }
});

// Admin-only QA Test Pack Seed & Cleanup (remove before final go-live)
const qaRoutes = require('./routes/qa');
app.use('/api/admin', authorizeAdmin, qaRoutes);

// ==============================
// FLUTTER WEB & UPDATER STATIC HOSTING
// ==============================
const path = require('path');
const fs = require('fs');
const downloadsDir = path.join(__dirname, 'downloads');
const flutterWebDir = path.join(__dirname, 'public');

if (fs.existsSync(downloadsDir)) {
  app.use('/downloads', express.static(downloadsDir));
}

if (fs.existsSync(flutterWebDir)) {
  app.use(express.static(flutterWebDir, {
    maxAge: '1h',
    setHeaders: (res, filePath) => {
      if (
        filePath.endsWith('.html') ||
        filePath.endsWith('flutter_bootstrap.js') ||
        filePath.endsWith('flutter_service_worker.js') ||
        filePath.endsWith('main.dart.js') ||
        filePath.endsWith('version.json')
      ) {
        res.setHeader('Cache-Control', 'no-cache, no-store, must-revalidate');
      }
    }
  }));
  app.use((req, res, next) => {
    if (req.method === 'GET' && !req.path.startsWith('/api') && !req.path.startsWith('/downloads') && !req.path.startsWith('/socket.io')) {
      const indexHtml = path.join(flutterWebDir, 'index.html');
      if (fs.existsSync(indexHtml)) {
        res.setHeader('Cache-Control', 'no-cache');
        return res.sendFile(indexHtml);
      }
    }
    next();
  });
}

// Global Error Handling Middleware
app.use((err, req, res, next) => {
  console.error('[Global Error Logger] Unhandled Exception:', err);
  const status = err.status || 500;
  res.status(status).json({
    error: 'Internal Server Error',
    message: process.env.NODE_ENV === 'development' ? err.message : 'An unexpected error occurred. Our team has been notified.',
    ...(process.env.NODE_ENV === 'development' && { stack: err.stack })
  });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`Server is running on http://0.0.0.0:${PORT}`);
  // Start exact 2:00 AM IST & 2:00 PM IST automated Gmail backup scheduler
  startBackupScheduler(prisma);
  // Idempotent safe archive of unused legacy RETAIL_NO_PHONE consignees (0 GCs, 0 payments, no GSTIN, no phone)
  const consigneeRouter = require('./routes/masters/consignees');
  if (typeof consigneeRouter.archiveUnusedRetailNoPhone === 'function') {
    consigneeRouter.archiveUnusedRetailNoPhone()
      .then((res) => {
        if (res.archivedCount > 0) {
          console.log(`[Consignee Cleanup] Safely archived ${res.archivedCount} unused RETAIL_NO_PHONE consignees (kept ${res.keptCount} with GCs/phone/GSTIN/payments).`);
        }
      })
      .catch((err) => console.error('[Consignee Cleanup] Error:', err.message));
  }
});
