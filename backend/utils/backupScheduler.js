const zlib = require('zlib');
const nodemailer = require('nodemailer');
const { collectFullBackupData, buildExcelBackupBuffer } = require('./backupGenerator');

let lastSentSlotKey = null;
let isSending = false;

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
  const stamp = `${dateStr}_${String(hour24).padStart(2, '0')}${parts.minute}`;
  const label = `${dateStr} ${hour12}:${parts.minute} ${ampm} IST`;
  const slotKey = `${dateStr}_${String(hour24).padStart(2, '0')}`;
  return { dateStr, hour24, minute, stamp, label, slotKey };
}

async function sendBackupEmail(prisma, { triggerLabel = 'Scheduled' } = {}) {
  const user = (process.env.BACKUP_EMAIL_USER || '').trim();
  const pass = (process.env.BACKUP_EMAIL_PASS || '').trim();
  const to = (process.env.BACKUP_EMAIL_TO || user).trim();

  if (!user || !pass || !to) {
    return {
      sent: false,
      reason: 'BACKUP_EMAIL_USER / BACKUP_EMAIL_PASS not configured on Railway yet.',
    };
  }

  if (isSending) {
    return { sent: false, reason: 'Backup email already in progress.' };
  }

  isSending = true;
  try {
    const ist = getIstParts();
    const snapshot = await collectFullBackupData(prisma);
    const xlsxBuffer = buildExcelBackupBuffer(snapshot);
    const jsonGzBuffer = zlib.gzipSync(Buffer.from(JSON.stringify(snapshot, null, 2), 'utf8'), { level: 9 });

    const totalRows = Object.values(snapshot.counts || {}).reduce((sum, n) => sum + (Number(n) || 0), 0);
    const tableCount = Object.keys(snapshot.tables || {}).length;

    const transporter = nodemailer.createTransport({
      host: 'smtp.gmail.com',
      port: 465,
      secure: true,
      auth: { user, pass },
    });

    const subject = `AP.BELL ERP Auto-Backup — ${ist.label}`;
    const info = await transporter.sendMail({
      from: `"AP.BELL ERP Auto-Backup" <${user}>`,
      to,
      subject,
      text: [
        `Automated ${triggerLabel} backup for AP.BELL ERP (${ist.label}).`,
        '',
        `Tables backed up: ${tableCount} (${totalRows} total records)`,
        '',
        'Attached:',
        `1. ERP_Backup_${ist.stamp}.xlsx (All ${tableCount} tables — Excel readable)`,
        `2. ERP_Snapshot_${ist.stamp}.json.gz (Full compressed JSON snapshot)`,
        '',
        'Sent directly from your 24/7 Railway backend (zero disk usage, exact IST schedule: 2:00 AM & 2:00 PM IST).',
      ].join('\n'),
      attachments: [
        {
          filename: `ERP_Backup_${ist.stamp}.xlsx`,
          content: xlsxBuffer,
          contentType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        },
        {
          filename: `ERP_Snapshot_${ist.stamp}.json.gz`,
          content: jsonGzBuffer,
          contentType: 'application/gzip',
        },
      ],
    });

    console.log(`[Auto-Backup] Email sent (${triggerLabel}) -> ${to} | ${ist.label} | xlsx=${(xlsxBuffer.length / 1024).toFixed(1)}KB | json.gz=${(jsonGzBuffer.length / 1024).toFixed(1)}KB | msgId=${info.messageId}`);
    return {
      sent: true,
      to,
      subject,
      tableCount,
      totalRows,
      xlsxBytes: xlsxBuffer.length,
      jsonGzBytes: jsonGzBuffer.length,
      messageId: info.messageId,
    };
  } finally {
    isSending = false;
  }
}

function startBackupScheduler(prisma) {
  const user = (process.env.BACKUP_EMAIL_USER || '').trim();
  const pass = (process.env.BACKUP_EMAIL_PASS || '').trim();
  if (!user || !pass) {
    console.log('[Auto-Backup] Scheduler standby: set BACKUP_EMAIL_USER, BACKUP_EMAIL_PASS, BACKUP_EMAIL_TO on Railway to enable automatic 2:00 AM & 2:00 PM IST emails.');
  } else {
    console.log(`[Auto-Backup] Scheduler active: exact 2:00 AM IST & 2:00 PM IST email backups -> ${(process.env.BACKUP_EMAIL_TO || user).trim()}`);
  }

  // Check every 30 seconds against exact IST clock (02:00 and 14:00)
  const TARGET_HOURS_IST = new Set([2, 14]);
  const timer = setInterval(async () => {
    try {
      const ist = getIstParts();
      if (!TARGET_HOURS_IST.has(ist.hour24) || ist.minute !== 0) return;
      if (lastSentSlotKey === ist.slotKey) return;
      lastSentSlotKey = ist.slotKey;

      const result = await sendBackupEmail(prisma, { triggerLabel: 'Scheduled (Railway)' });
      if (!result.sent) {
        console.warn('[Auto-Backup] Scheduled run skipped:', result.reason);
      }
    } catch (err) {
      console.error('[Auto-Backup] Scheduled email failed:', err.message);
      // Allow retry once if transient error occurred within the same minute
      lastSentSlotKey = null;
    }
  }, 30 * 1000);

  if (typeof timer.unref === 'function') timer.unref();
  return timer;
}

module.exports = { startBackupScheduler, sendBackupEmail, getIstParts };
