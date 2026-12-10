const fs = require('fs');
const path = require('path');
const zlib = require('zlib');
require('dotenv').config({ path: path.join(__dirname, '..', '.env') });
const { PrismaClient } = require('@prisma/client');
const { collectFullBackupData, buildExcelBackupBuffer } = require('../utils/backupGenerator');

async function main() {
  const outDir = process.argv[2] || path.join(__dirname, '..', 'backups');
  fs.mkdirSync(outDir, { recursive: true });
  const dateStr = new Date().toISOString().split('T')[0];

  const prisma = new PrismaClient();
  try {
    console.log('[Backup] Collecting full ERP database snapshot...');
    const snapshot = await collectFullBackupData(prisma);

    const xlsxPath = path.join(outDir, `ERP_Backup_${dateStr}.xlsx`);
    const xlsxBuf = buildExcelBackupBuffer(snapshot);
    fs.writeFileSync(xlsxPath, xlsxBuf);

    const jsonGzPath = path.join(outDir, `ERP_Snapshot_${dateStr}.json.gz`);
    const jsonGzBuf = zlib.gzipSync(Buffer.from(JSON.stringify(snapshot), 'utf8'));
    fs.writeFileSync(jsonGzPath, jsonGzBuf);

    const totalRows = Object.values(snapshot.tables).reduce((a, b) => a + b.length, 0);
    console.log(`[Backup] Done! ${totalRows} total rows across ${Object.keys(snapshot.tables).length} tables.`);
    console.log(`[Backup] Excel: ${xlsxPath} (${(xlsxBuf.length / 1024).toFixed(1)} KB)`);
    console.log(`[Backup] JSON.GZ: ${jsonGzPath} (${(jsonGzBuf.length / 1024).toFixed(1)} KB)`);
  } finally {
    await prisma.$disconnect();
  }
}

main().catch((err) => {
  console.error('[Backup] Failed:', err);
  process.exit(1);
});

