let lastTriggeredSlotKey = null;
let lastPulseSlotKey = null;
let isTriggering = false;

const GITHUB_OWNER = 'arunapla-gif';
const GITHUB_REPO = 'Transport-ERP';
const WORKFLOW_FILE = 'daily_db_backup.yml';
const PULSE_WORKFLOW_FILE = 'daily_owner_pulse.yml';

function getIstParts(date = new Date()) {
  const fmt = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Kolkata',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  });
  const parts = Object.fromEntries(fmt.formatToParts(date).map((p) => [p.type, p.value]));
  const hour24 = parseInt(parts.hour, 10) % 24;
  const minute = parseInt(parts.minute, 10);
  const ampm = hour24 >= 12 ? 'PM' : 'AM';
  const hour12 = (hour24 % 12 === 0 ? 12 : hour24 % 12).toString().padStart(2, '0');
  const dateStr = `${parts.year}-${parts.month}-${parts.day}`;
  const label = `${dateStr} ${hour12}:${parts.minute} ${ampm} IST`;
  const slotKey = `${dateStr}_${String(hour24).padStart(2, '0')}`;
  return { dateStr, hour24, minute, label, slotKey };
}

async function sendBackupEmail(_prisma, { triggerLabel = 'Scheduled' } = {}) {
  const token = (process.env.GITHUB_BACKUP_TOKEN || '').trim();
  if (!token) {
    return {
      sent: false,
      reason: 'GITHUB_BACKUP_TOKEN is not set in Railway Variables yet.',
    };
  }

  if (isTriggering) {
    return { sent: false, reason: 'Backup trigger already in progress.' };
  }

  isTriggering = true;
  try {
    const ist = getIstParts();
    const url = `https://api.github.com/repos/${GITHUB_OWNER}/${GITHUB_REPO}/actions/workflows/${WORKFLOW_FILE}/dispatches`;
    const resp = await fetch(url, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${token}`,
        Accept: 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        'User-Agent': 'Transport-ERP-Backup-Scheduler',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ ref: 'main' }),
      signal: AbortSignal.timeout(15000),
    });

    if (resp.status !== 204) {
      const errText = await resp.text().catch(() => '');
      throw new Error(`GitHub Actions dispatch failed (HTTP ${resp.status}): ${errText}`);
    }

    console.log(`[Auto-Backup] Triggered GitHub Actions backup (${triggerLabel}) at ${ist.label}`);
    return {
      sent: true,
      method: 'github_workflow_dispatch',
      triggeredAtIst: ist.label,
      workflowUrl: `https://github.com/${GITHUB_OWNER}/${GITHUB_REPO}/actions/workflows/${WORKFLOW_FILE}`,
    };
  } finally {
    isTriggering = false;
  }
}

function startBackupScheduler(prisma) {
  const token = (process.env.GITHUB_BACKUP_TOKEN || '').trim();
  if (!token) {
    console.log('[Auto-Backup] Scheduler standby: set GITHUB_BACKUP_TOKEN on Railway to enable exact 2:00 AM & 2:00 PM IST backups.');
  } else {
    console.log('[Auto-Backup] Scheduler active: exact 2:00 AM IST & 2:00 PM IST -> GitHub Actions HTTPS dispatch (Gmail + 90-day Archive)');
  }

  // Exact IST clock check every 30s: triggers backups at 02:00 & 14:00 IST, and Owner Pulse email at 21:00 (9 PM) IST
  const TARGET_HOURS_IST = new Set([2, 14]);
  const timer = setInterval(async () => {
    try {
      const ist = getIstParts();
      if (ist.minute !== 0) return;

      // 9:00 PM IST Daily Owner Pulse Email
      if (ist.hour24 === 21 && lastPulseSlotKey !== ist.slotKey) {
        lastPulseSlotKey = ist.slotKey;
        const ghToken = (process.env.GITHUB_BACKUP_TOKEN || '').trim();
        if (ghToken) {
          const pulseUrl = `https://api.github.com/repos/${GITHUB_OWNER}/${GITHUB_REPO}/actions/workflows/${PULSE_WORKFLOW_FILE}/dispatches`;
          const resp = await fetch(pulseUrl, {
            method: 'POST',
            headers: {
              Authorization: `Bearer ${ghToken}`,
              Accept: 'application/vnd.github+json',
              'X-GitHub-Api-Version': '2022-11-28',
              'User-Agent': 'Transport-ERP-Pulse-Scheduler',
              'Content-Type': 'application/json',
            },
            body: JSON.stringify({ ref: 'main' }),
            signal: AbortSignal.timeout(15000),
          });
          if (resp.status === 204) {
            console.log(`[Owner-Pulse] Triggered 9 PM IST Daily Owner Pulse at ${ist.label}`);
          } else {
            console.warn(`[Owner-Pulse] Dispatch HTTP ${resp.status}`);
          }
        }
      }

      if (!TARGET_HOURS_IST.has(ist.hour24)) return;
      if (lastTriggeredSlotKey === ist.slotKey) return;
      lastTriggeredSlotKey = ist.slotKey;

      const result = await sendBackupEmail(prisma, { triggerLabel: 'Scheduled (Railway IST)' });
      if (!result.sent) {
        console.warn('[Auto-Backup] Scheduled trigger skipped:', result.reason);
      }
    } catch (err) {
      console.error('[Auto-Backup] Scheduled trigger failed:', err.message);
      lastTriggeredSlotKey = null;
    }
  }, 30 * 1000);

  if (typeof timer.unref === 'function') timer.unref();
  return timer;
}

module.exports = { startBackupScheduler, sendBackupEmail, getIstParts };
