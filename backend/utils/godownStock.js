/**
 * One definition of "goods in the godown", shared by the Godown Planner,
 * Warehouse Intelligence and the GC register totals so their numbers agree.
 */

const CLOSED_GC_STATUSES = ['Delivered', 'Cancelled'];

const isFactory = (name) => String(name || '').trim().toUpperCase() === 'FACTORY';
const isDraftGdm = (gdm) => String(gdm?.status || '').trim().toLowerCase() === 'draft';

/** Goods rows physically in a godown. FACTORY rows are left out, even on mixed "1, FACTORY" GCs. */
function godownItems(gc) {
  const rows = gc.goods && gc.goods.length > 0
    ? gc.goods
    : [{ articleCount: 0, units: '', godown: gc.godown, description: '', weight: 0 }];
  return rows.filter((item) => !isFactory(item.godown || gc.godown));
}

/** 'free' = can be loaded, 'draft' = held on a draft GDM but not yet left, null = not in stock. */
function stockState(gc) {
  if (CLOSED_GC_STATUSES.includes(gc.status)) return null;
  if (gc.gdmId == null) return 'free';
  return isDraftGdm(gc.gdm) ? 'draft' : null;
}

/** Prisma filter for GCs that may hold godown stock. */
function stockWhere({ branch, state = 'free' } = {}) {
  return {
    ...(state === 'draft'
      ? { gdm: { status: { equals: 'Draft', mode: 'insensitive' } } }
      : { gdmId: null }),
    status: { notIn: CLOSED_GC_STATUSES },
    NOT: { godown: { equals: 'FACTORY', mode: 'insensitive' } },
    ...(branch && branch !== 'ALL' ? { branch } : {}),
  };
}

function sumItems(items) {
  return items.reduce(
    (t, item) => ({
      articles: t.articles + (item.articleCount || 0),
      weight: t.weight + (item.weight || 0),
    }),
    { articles: 0, weight: 0 }
  );
}

/** "Bundles of Cartons" is a bundle, so bundle is checked before carton (same as GDM entry). */
function classifyUnit(unitStr) {
  const u = String(unitStr || '').toLowerCase();
  if (u.includes('bundle') || u.includes('bdl')) return 'bundles';
  if (u.includes('carton') || u.includes('ctn')) return 'cartons';
  return 'cases';
}

module.exports = { isFactory, godownItems, stockState, stockWhere, sumItems, classifyUnit };
