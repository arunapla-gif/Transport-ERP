const express = require('express');
const {
  normalizeCitySync,
  refreshCityCache,
  seedDefaultCities,
} = require('../../utils/cityNormalizer');

let _seededOnce = false;

module.exports = (prisma) => {
  const router = express.Router();

  async function ensureSeeded() {
    if (_seededOnce) return;
    _seededOnce = true;
    await seedDefaultCities(prisma);
  }

  // GET /api/cities — List all active cities (Hubs first or alphabetical)
  router.get('/', async (req, res) => {
    try {
      await ensureSeeded();
      const q = (req.query.q || '').toString().trim().toUpperCase();
      const cities = await prisma.city.findMany({
        where: { isActive: true },
        orderBy: [{ isHub: 'desc' }, { name: 'asc' }],
      });
      if (!q) return res.json(cities);
      const filtered = cities.filter((c) => {
        if (c.name.toUpperCase().includes(q)) return true;
        if (c.aliases && c.aliases.toUpperCase().includes(q)) return true;
        if (c.state && c.state.toUpperCase().includes(q)) return true;
        return false;
      });
      res.json(filtered);
    } catch (err) {
      res.status(500).json({ error: err.message });
    }
  });

  // POST /api/cities — Create (or return existing) normalized city
  router.post('/', async (req, res) => {
    try {
      await ensureSeeded();
      const rawName = (req.body.name || '').toString().trim();
      const name = normalizeCitySync(rawName);
      if (!name) {
        return res.status(400).json({ error: 'City name is required' });
      }
      const existing = await prisma.city.findUnique({ where: { name } });
      if (existing) {
        if (!existing.isActive) {
          const revived = await prisma.city.update({
            where: { id: existing.id },
            data: { isActive: true },
          });
          await refreshCityCache(prisma);
          return res.json(revived);
        }
        return res.json(existing);
      }

      const created = await prisma.city.create({
        data: {
          name,
          state: req.body.state ? String(req.body.state).trim() : null,
          aliases: req.body.aliases ? String(req.body.aliases).trim().toUpperCase() : null,
          isHub: Boolean(req.body.isHub),
          isActive: true,
        },
      });
      await refreshCityCache(prisma);
      res.status(201).json(created);
    } catch (err) {
      res.status(500).json({ error: err.message });
    }
  });

  // PUT /api/cities/:id — Update city metadata / aliases / hub flag
  router.put('/:id', async (req, res) => {
    try {
      const id = Number(req.params.id);
      if (!Number.isFinite(id)) return res.status(400).json({ error: 'Invalid city ID' });
      const data = {};
      if (req.body.name !== undefined) data.name = normalizeCitySync(req.body.name);
      if (req.body.state !== undefined) data.state = req.body.state ? String(req.body.state).trim() : null;
      if (req.body.aliases !== undefined) data.aliases = req.body.aliases ? String(req.body.aliases).trim().toUpperCase() : null;
      if (req.body.isHub !== undefined) data.isHub = Boolean(req.body.isHub);
      if (req.body.isActive !== undefined) data.isActive = Boolean(req.body.isActive);

      const updated = await prisma.city.update({ where: { id }, data });
      await refreshCityCache(prisma);
      res.json(updated);
    } catch (err) {
      res.status(500).json({ error: err.message });
    }
  });

  // DELETE /api/cities/:id — Soft-archive city
  router.delete('/:id', async (req, res) => {
    try {
      const id = Number(req.params.id);
      if (!Number.isFinite(id)) return res.status(400).json({ error: 'Invalid city ID' });
      await prisma.city.update({ where: { id }, data: { isActive: false } });
      await refreshCityCache(prisma);
      res.json({ ok: true });
    } catch (err) {
      res.status(500).json({ error: err.message });
    }
  });

  return router;
};

