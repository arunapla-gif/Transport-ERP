const express = require('express');
const router = express.Router();
const prisma = require('../../db');
const { cacheMiddleware, invalidateCache } = require('../../middleware/cache');

router.use((req, res, next) => {
  if (req.method !== 'GET') {
    res.on('finish', () => {
      if (res.statusCode >= 200 && res.statusCode < 300) {
        invalidateCache('/api/lorry-suppliers*');
      }
    });
  }
  next();
});

router.get('/', cacheMiddleware(3600), async (req, res) => {
  try {
    const q = (req.query.q || '').trim();
    const limit = req.query.limit ? parseInt(req.query.limit, 10) : 500;
    const whereClause = q
      ? {
          isActive: true,
          OR: [
            { name: { contains: q, mode: 'insensitive' } },
            { city: { contains: q, mode: 'insensitive' } },
            { phone: { contains: q, mode: 'insensitive' } },
            { phone2: { contains: q, mode: 'insensitive' } },
          ],
        }
      : { isActive: true };

    const suppliers = await prisma.lorrySupplier.findMany({
      where: whereClause,
      orderBy: { name: 'asc' },
      take: limit,
    });
    res.json(suppliers);
  } catch (error) {
    console.error('Error fetching lorry suppliers:', error);
    res.status(500).json({ error: 'Failed to fetch lorry suppliers' });
  }
});

router.post('/', async (req, res) => {
  try {
    const name = (req.body.name || '').toString().trim();
    if (!name) {
      return res.status(400).json({ error: 'Lorry Supplier name is required' });
    }
    const supplier = await prisma.lorrySupplier.create({
      data: {
        name,
        city: (req.body.city || '').toString().trim() || null,
        phone: (req.body.phone || '').toString().trim() || null,
        phone2: (req.body.phone2 || '').toString().trim() || null,
        notes: (req.body.notes || '').toString().trim() || null,
      },
    });
    res.status(201).json(supplier);
  } catch (error) {
    if (error.code === 'P2002') {
      return res.status(400).json({ error: 'Lorry Supplier with this name already exists' });
    }
    res.status(500).json({ error: error.message || 'Failed to create lorry supplier' });
  }
});

router.put('/:id', async (req, res) => {
  try {
    const name = (req.body.name || '').toString().trim();
    if (!name) {
      return res.status(400).json({ error: 'Lorry Supplier name is required' });
    }
    const supplier = await prisma.lorrySupplier.update({
      where: { id: parseInt(req.params.id, 10) },
      data: {
        name,
        city: (req.body.city || '').toString().trim() || null,
        phone: (req.body.phone || '').toString().trim() || null,
        phone2: (req.body.phone2 || '').toString().trim() || null,
        notes: (req.body.notes || '').toString().trim() || null,
      },
    });
    res.json(supplier);
  } catch (error) {
    if (error.code === 'P2002') {
      return res.status(400).json({ error: 'Lorry Supplier with this name already exists' });
    }
    res.status(500).json({ error: error.message || 'Failed to update lorry supplier' });
  }
});

router.delete('/:id', async (req, res) => {
  try {
    await prisma.lorrySupplier.delete({ where: { id: parseInt(req.params.id, 10) } });
    res.json({ success: true });
  } catch (error) {
    res.status(500).json({ error: error.message || 'Failed to delete lorry supplier' });
  }
});

module.exports = router;

