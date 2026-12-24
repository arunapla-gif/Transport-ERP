const express = require('express');
const router = express.Router();
const prisma = require('../../db');
const { cacheMiddleware, invalidateCache } = require('../../middleware/cache');
const { enrichPartyWithGstVerification } = require('../../utils/gstAutoVerify');
const { normalizeCitySync, normalizePartyName, normalizeAddressTitle } = require('../../utils/cityNormalizer');

router.use((req, res, next) => {
  if (req.method !== 'GET') {
    res.on('finish', () => {
      if (res.statusCode >= 200 && res.statusCode < 300) {
        invalidateCache('/api/consignees*');
      }
    });
  }
  next();
});

router.get('/', cacheMiddleware(3600), async (req, res) => {
  try {
    const branch = req.query.branch || 'MAIN';
    const page = req.query.page ? parseInt(req.query.page, 10) : null;
    const limit = req.query.limit ? parseInt(req.query.limit, 10) : 50;
    const q = req.query.q ? req.query.q.trim() : '';

    const branchCondition = (branch && branch !== 'ALL') ? {
      OR: [
        { branch: branch },
        { branch: 'ALL' },
        { branch: null }
      ]
    } : {};

    const searchCondition = q ? {
      OR: [
        { name: { contains: q, mode: 'insensitive' } },
        { legalName: { contains: q, mode: 'insensitive' } },
        { city: { contains: q, mode: 'insensitive' } },
        { gstin: { contains: q, mode: 'insensitive' } },
        { phone: { contains: q, mode: 'insensitive' } }
      ]
    } : {};

    const activeCondition = req.query.includeArchived === 'true'
      ? {}
      : (req.query.archivedOnly === 'true' ? { isActive: false } : { isActive: true });

    const andConditions = [
      ...(activeCondition.isActive !== undefined ? [activeCondition] : []),
      ...(branchCondition.OR ? [branchCondition] : []),
      ...(searchCondition.OR ? [searchCondition] : []),
    ];
    const where = andConditions.length > 1
      ? { AND: andConditions }
      : (andConditions.length === 1 ? andConditions[0] : {});

    const ownUseGroups = await prisma.gC.groupBy({
      by: ['consigneeId'],
      where: { type: 'Retail', consigneeId: { not: null } },
      _count: { _all: true },
    });
    const ownUseMap = new Map(ownUseGroups.map((g) => [g.consigneeId, g._count._all]));
    const attachOwnUse = (rows) => rows.map((r) => ({ ...r, ownUseCount: ownUseMap.get(r.id) || 0 }));

    if (!page) {
      const consignees = await prisma.consignee.findMany({
        where,
        orderBy: { id: 'desc' },
        ...(req.query.limit ? { take: limit } : {})
      });
      return res.json(attachOwnUse(consignees));
    }

    const skip = (page - 1) * limit;
    const [paginatedData, total] = await Promise.all([
      prisma.consignee.findMany({
        where,
        orderBy: { id: 'desc' },
        skip,
        take: limit
      }),
      prisma.consignee.count({ where })
    ]);

    res.json({
      data: attachOwnUse(paginatedData),
      total,
      hasMore: (skip + paginatedData.length) < total,
      nextCursor: (skip + paginatedData.length) < total ? page + 1 : null
    });
  } catch (error) {
    console.error('Error fetching consignees:', error);
    res.status(500).json({ error: 'Failed to fetch consignees' });
  }
});

router.get('/search', async (req, res) => {
  try {
    const { branch = 'MAIN', q = '' } = req.query;
    if (!q || q.trim() === '') return res.json([]);
    const results = await prisma.consignee.findMany({
      where: {
        branch,
        isActive: true,
        OR: [
          { name: { contains: q, mode: 'insensitive' } },
          { gstin: { contains: q, mode: 'insensitive' } }
        ]
      },
      take: 50,
      orderBy: { name: 'asc' }
    });
    res.json(results);
  } catch (error) {
    res.status(500).json({ error: 'Search failed' });
  }
});

router.get('/duplicates', async (req, res) => {
  try {
    const rows = await prisma.consignee.findMany({
      select: {
        id: true,
        name: true,
        gstin: true,
        branch: true,
        city: true,
        isActive: true,
        migrationType: true,
        _count: { select: { gcs: true } }
      },
      orderBy: { id: 'asc' }
    });

    const byName = new Map();
    const byGstin = new Map();
    for (const r of rows) {
      const normKey = (r.name || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
      const gstinKey = (r.gstin || '').trim().toUpperCase();
      const item = {
        id: r.id,
        name: r.name,
        gstin: r.gstin || '',
        branch: r.branch || 'MAIN',
        city: r.city || '',
        isActive: r.isActive !== false,
        migrationType: r.migrationType || 'MANUAL',
        gcCount: r._count?.gcs || 0
      };
      if (normKey) {
        if (!byName.has(normKey)) byName.set(normKey, []);
        byName.get(normKey).push(item);
      }
      if (gstinKey.length >= 10) {
        if (!byGstin.has(gstinKey)) byGstin.set(gstinKey, []);
        byGstin.get(gstinKey).push(item);
      }
    }

    const dupGstin = [...byGstin.entries()]
      .filter(([, list]) => list.length > 1)
      .map(([key, items]) => ({ key, items }));
    const dupName = [...byName.entries()]
      .filter(([, list]) => list.length > 1)
      .map(([key, items]) => ({ key, items }));

    res.json({
      total: rows.length,
      activeCount: rows.filter(r => r.isActive !== false).length,
      dupGstinCount: dupGstin.length,
      dupNameCount: dupName.length,
      dupGstin,
      dupName
    });
  } catch (error) {
    console.error('Error checking duplicate consignees:', error);
    res.status(500).json({ error: 'Failed to check duplicate consignees' });
  }
});

router.post('/merge', async (req, res) => {
  try {
    const keepId = parseInt(req.body.keepId, 10);
    const mergeIds = Array.isArray(req.body.mergeIds)
      ? req.body.mergeIds.map(id => parseInt(id, 10)).filter(id => Number.isInteger(id) && id !== keepId)
      : [];

    if (!Number.isInteger(keepId) || mergeIds.length === 0) {
      return res.status(400).json({ error: 'Valid keepId and non-empty mergeIds are required.' });
    }

    const result = await prisma.$transaction(async (tx) => {
      const kept = await tx.consignee.findUnique({ where: { id: keepId } });
      if (!kept) throw new Error('Target consignee not found');

      const movedGcs = await tx.gC.updateMany({
        where: { consigneeId: { in: mergeIds } },
        data: { consigneeId: keepId }
      });

      const movedPayments = await tx.partyPayment.updateMany({
        where: { partyType: 'Consignee', partyId: { in: mergeIds } },
        data: { partyId: keepId }
      });

      await tx.consignee.updateMany({
        where: { parentId: { in: mergeIds } },
        data: { parentId: keepId }
      });

      await tx.consignee.update({
        where: { id: keepId },
        data: { isActive: true }
      });

      const deleted = await tx.consignee.deleteMany({
        where: { id: { in: mergeIds } }
      });

      return {
        keepId,
        movedGcs: movedGcs.count,
        movedPayments: movedPayments.count,
        deletedCount: deleted.count
      };
    });

    res.json({ status: 'ok', ...result });
  } catch (error) {
    console.error('Error merging consignees:', error);
    res.status(500).json({ error: error.message || 'Failed to merge consignees' });
  }
});

router.post('/', async (req, res) => {
  try {
    const { name, branch = 'MAIN', stateCode, ...rest } = req.body;
    const cleanGstin = (rest.gstin || '').toString().trim().toUpperCase();
    if (cleanGstin) rest.gstin = cleanGstin;
    const isEwbAutoCreate = rest.migrationType === 'EWB_LITE' || rest.migrationType === 'EWB_LITE_WH';

    // Same-GSTIN duplicate prevention guard (15-char valid GSTIN only; allows blank / URP)
    if (cleanGstin.length === 15 && cleanGstin !== 'URP') {
      const existingByGstin = await prisma.consignee.findFirst({
        where: {
          branch,
          isActive: true,
          gstin: { equals: cleanGstin, mode: 'insensitive' }
        }
      });
      if (existingByGstin) {
        if (isEwbAutoCreate || rest.migrationType === 'RETAIL_WITH_PHONE') {
          // Reuse existing party and only backfill blank fields
          const patch = {};
          if (!existingByGstin.phone && rest.phone) patch.phone = rest.phone;
          if (!existingByGstin.address && rest.address) patch.address = rest.address;
          if (!existingByGstin.city && rest.city) patch.city = normalizeCitySync(rest.city);
          if (!existingByGstin.pincode && rest.pincode) patch.pincode = rest.pincode;
          if (!existingByGstin.state && rest.state) patch.state = rest.state;
          if (!existingByGstin.stateCode && stateCode) patch.stateCode = stateCode;
          const updated = Object.keys(patch).length > 0
            ? await prisma.consignee.update({ where: { id: existingByGstin.id }, data: patch })
            : existingByGstin;
          return res.json(updated);
        }
        return res.status(400).json({
          error: `A Consignee with GSTIN ${cleanGstin} already exists ("${existingByGstin.name}"). Please use or edit the existing record.`
        });
      }
    }

    // Auto-verify brand-new 15-char GSTIN via AppyFlow (sets migrationType = 'GST_VERIFIED' on success)
    const enriched = await enrichPartyWithGstVerification({ name, stateCode, rest });
    const finalName = normalizePartyName(enriched.name);
    const finalStateCode = enriched.stateCode;
    const finalRest = enriched.rest;
    if (finalRest.city) finalRest.city = normalizeCitySync(finalRest.city);
    if (finalRest.address) finalRest.address = normalizeAddressTitle(finalRest.address);

    const consignee = isEwbAutoCreate
      ? await prisma.consignee.upsert({
          where: { name_branch: { name: finalName, branch } },
          update: { ...finalRest, branch, ...(finalStateCode !== undefined ? { stateCode: finalStateCode || null } : {}) },
          create: { name: finalName, branch, stateCode: finalStateCode || null, ...finalRest }
        })
      : await prisma.consignee.create({
          data: { name: finalName, branch, stateCode: finalStateCode || null, ...finalRest }
        });
    res.json(consignee);
  } catch (error) {
    console.error("Error creating consignee:", error);
    if (error.code === 'P2002') {
      return res.status(400).json({ error: 'A Consignee with this Name already exists in this branch.' });
    }
    res.status(500).json({ error: error.message || 'Failed to create consignee' });
  }
});

router.put('/:id', async (req, res) => {
  try {
    const id = parseInt(req.params.id, 10);
    const existing = await prisma.consignee.findUnique({ where: { id } });
    if (!existing) return res.status(404).json({ error: 'Consignee not found' });

    const { name, stateCode, ...rest } = req.body;
    const cleanGstin = (rest.gstin !== undefined ? rest.gstin : existing.gstin || '').toString().trim().toUpperCase();
    if (rest.gstin !== undefined) rest.gstin = cleanGstin;

    const existingGstin = (existing.gstin || '').trim().toUpperCase();
    const needsAutoVerify =
      cleanGstin.length === 15 &&
      cleanGstin !== 'URP' &&
      rest.migrationType !== 'GST_VERIFIED' &&
      (existing.migrationType !== 'GST_VERIFIED' || existingGstin !== cleanGstin);

    if (cleanGstin.length === 15 && cleanGstin !== 'URP' && cleanGstin !== existingGstin) {
      const dup = await prisma.consignee.findFirst({
        where: {
          id: { not: id },
          branch: rest.branch || existing.branch || 'MAIN',
          isActive: true,
          gstin: { equals: cleanGstin, mode: 'insensitive' }
        }
      });
      if (dup) {
        return res.status(400).json({
          error: `Another Consignee with GSTIN ${cleanGstin} already exists ("${dup.name}"). Please merge them instead.`
        });
      }
    }

    let updateData = {
      ...rest,
      ...(name !== undefined ? { name } : {}),
      stateCode: stateCode !== undefined ? stateCode : undefined
    };

    if (needsAutoVerify) {
      const enriched = await enrichPartyWithGstVerification({
        name: name !== undefined ? name : existing.name,
        stateCode: stateCode !== undefined ? stateCode : existing.stateCode,
        rest: { ...rest, gstin: cleanGstin }
      });
      if (enriched.verified) {
        updateData = {
          ...enriched.rest,
          name: enriched.name || name || existing.name,
          stateCode: enriched.stateCode || stateCode || existing.stateCode
        };
      }
    }
    if (updateData.name !== undefined && updateData.name !== null && String(updateData.name).trim() !== '') {
      updateData.name = normalizePartyName(updateData.name);
    }
    if (updateData.address !== undefined && updateData.address !== null && String(updateData.address).trim() !== '') {
      updateData.address = normalizeAddressTitle(updateData.address);
    }
    if (updateData.city !== undefined && updateData.city !== null && String(updateData.city).trim() !== '') {
      updateData.city = normalizeCitySync(updateData.city);
    }

    const consignee = await prisma.consignee.update({
      where: { id },
      data: updateData,
    });

    // Log Before → After diffs for key fields (Name, GSTIN, Phone, City)
    const changes = [];
    for (const [k, label] of [['name', 'Name'], ['gstin', 'GSTIN'], ['phone', 'Phone'], ['city', 'City']]) {
      const oldV = String(existing[k] || '').trim();
      const newV = String(consignee[k] || '').trim();
      if (oldV !== newV) changes.push(`${label}: "${oldV || '-'}" → "${newV || '-'}"`);
    }
    if (changes.length > 0) {
      prisma.auditLog.create({
        data: {
          username: req.user?.username || req.user?.role || 'System',
          userRole: req.user?.role || 'System',
          userBranch: req.user?.branch || consignee.branch || 'MAIN',
          action: 'PARTY_EDITED',
          entity: 'CONSIGNEES',
          entityId: consignee.name || String(id),
          details: `Consignee ${consignee.name}: ${changes.join(' | ')}`,
        }
      }).catch(() => {});
    }

    res.json(consignee);
  } catch (error) {
    console.error("Error updating consignee:", error);
    if (error.code === 'P2002') {
      return res.status(400).json({ error: 'A Consignee with this verified Name already exists in this branch. Please merge this duplicate record with the existing one.' });
    }
    res.status(500).json({ error: error.message || 'Failed to update consignee' });
  }
});

router.delete('/:id', async (req, res) => {
  try {
    const { id } = req.params;
    await prisma.consignee.update({
      where: { id: parseInt(id) },
      data: { isActive: false }
    });
    res.json({ message: 'Consignee archived successfully' });
  } catch (error) {
    res.status(500).json({ error: 'Failed to archive consignee' });
  }
});

async function archiveUnusedRetailNoPhone({ dryRun = false } = {}) {
  const candidates = await prisma.consignee.findMany({
    where: {
      isActive: true,
      migrationType: 'RETAIL_NO_PHONE',
    },
    select: {
      id: true,
      name: true,
      gstin: true,
      phone: true,
      _count: { select: { gcs: true, children: true } },
    },
  });

  if (candidates.length === 0) {
    return { scanned: 0, archivedCount: 0, keptCount: 0, dryRun };
  }

  const paidRows = await prisma.partyPayment.findMany({
    where: {
      partyType: 'Consignee',
      partyId: { in: candidates.map(c => c.id) },
    },
    select: { partyId: true },
    distinct: ['partyId'],
  });
  const paidIds = new Set(paidRows.map(r => r.partyId));

  const toArchiveIds = [];
  for (const c of candidates) {
    const hasGc = (c._count?.gcs || 0) > 0;
    const hasChildren = (c._count?.children || 0) > 0;
    const hasPayment = paidIds.has(c.id);
    const hasGstin = (c.gstin || '').trim().length >= 10;
    const hasPhone = (c.phone || '').trim().length >= 6;
    if (!hasGc && !hasChildren && !hasPayment && !hasGstin && !hasPhone) {
      toArchiveIds.push(c.id);
    }
  }

  let archivedCount = 0;
  if (!dryRun && toArchiveIds.length > 0) {
    const res = await prisma.consignee.updateMany({
      where: { id: { in: toArchiveIds } },
      data: { isActive: false },
    });
    archivedCount = res.count;
    await invalidateCache('/api/consignees*');
  }

  return {
    scanned: candidates.length,
    eligibleCount: toArchiveIds.length,
    archivedCount: dryRun ? 0 : archivedCount,
    keptCount: candidates.length - toArchiveIds.length,
    dryRun,
  };
}

router.post('/archive-unused-legacy', async (req, res) => {
  try {
    if (req.user?.role !== 'admin') {
      return res.status(403).json({ error: 'Forbidden: Admin access required' });
    }
    const dryRun = req.query.dryRun === 'true' || req.body?.dryRun === true;
    const result = await archiveUnusedRetailNoPhone({ dryRun });
    res.json({ status: 'ok', ...result });
  } catch (error) {
    console.error('Error archiving unused legacy consignees:', error);
    res.status(500).json({ error: 'Failed to archive unused legacy consignees' });
  }
});

router.put('/:id/restore', async (req, res) => {
  try {
    const { id } = req.params;
    const consignee = await prisma.consignee.update({
      where: { id: parseInt(id) },
      data: { isActive: true }
    });
    res.json(consignee);
  } catch (error) {
    res.status(500).json({ error: 'Failed to restore consignee' });
  }
});

router.archiveUnusedRetailNoPhone = archiveUnusedRetailNoPhone;
module.exports = router;
