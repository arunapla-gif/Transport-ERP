const { godownItems, stockState, stockWhere, classifyUnit } = require('../utils/godownStock');
const { gcRegisterFilters } = require('../utils/registerSummary');
const { gdmLorryCost } = require('../utils/tripCost');

jest.mock('../db', () => ({ godown: { findMany: jest.fn() }, gC: { findMany: jest.fn() } }));
const prisma = require('../db');

const party = { id: 1, name: 'PARTY', city: 'HUBLI' };
const item = (articleCount, godown, units = 'Cases of Fireworks') => ({ articleCount, godown, units, weight: 0 });
const gc = (id, godown, goods, extra = {}) => ({
  id, gcNumber: `AP-${id}`, date: new Date(), godown, goods, gdmId: null, gdm: null,
  status: 'Created', consignor: party, consignee: party, ...extra,
});

describe('godown stock rules', () => {
  test('FACTORY rows are left out of a mixed GC', () => {
    const items = godownItems(gc(1, '1, FACTORY', [item(5, '1'), item(50, 'factory ')]));
    expect(items.map((i) => i.articleCount)).toEqual([5]);
  });

  test('a row without its own godown uses the GC godown', () => {
    expect(godownItems(gc(1, 'FACTORY', [item(5, null)]))).toHaveLength(0);
    expect(godownItems(gc(1, '2', [item(5, null)]))).toHaveLength(1);
  });

  test('stock state separates free, draft and gone', () => {
    expect(stockState({ gdmId: null, status: 'Created' })).toBe('free');
    expect(stockState({ gdmId: 9, status: 'Created', gdm: { status: 'Draft' } })).toBe('draft');
    expect(stockState({ gdmId: 9, status: 'In Transit', gdm: { status: 'Created' } })).toBeNull();
    expect(stockState({ gdmId: null, status: 'Cancelled' })).toBeNull();
  });

  test('bundle is checked before carton', () => {
    expect(classifyUnit('Bundles of Cartons')).toBe('bundles');
    expect(classifyUnit('Cartons of Fireworks')).toBe('cartons');
    expect(classifyUnit(null)).toBe('cases');
  });

  test('branch ALL is not used as a branch filter', () => {
    expect(stockWhere({ branch: 'ALL' })).not.toHaveProperty('branch');
    expect(stockWhere({ branch: 'MAIN' }).branch).toBe('MAIN');
  });
});

describe('trip hire is counted once', () => {
  const trip = (gdms) => ({ lorryHire: 29000, loadingCharge: 1000, gdms });
  const gdm = (freight) => ({ gcs: [{ freightTotal: freight }] });

  test('split by freight', () => {
    const gdms = [gdm(30000), gdm(10000)];
    expect(gdms.map((g) => gdmLorryCost({ ...g, trip: trip(gdms) }))).toEqual([22500, 7500]);
  });

  test('split equally when no freight is entered', () => {
    const gdms = [gdm(0), gdm(null)];
    expect(gdms.map((g) => gdmLorryCost({ ...g, trip: trip(gdms) }))).toEqual([15000, 15000]);
  });

  test('without a trip the memo amount is used', () => {
    expect(gdmLorryCost({ gcs: [], memoAmount: 8000 })).toBe(8000);
  });
});

test('no register filters unless the app sends them', () => {
  expect(gcRegisterFilters({ page: '1', branch: 'MAIN' })).toEqual([]);
});

test('warehouse intelligence: summary, bays and customers agree', async () => {
  const free = [
    gc(1, '1', [item(10, '1')]),
    gc(3, '1, FACTORY', [item(5, '1'), item(50, 'FACTORY')]),
    gc(5, '2', [item(7, '2', 'Bundles of Cartons')]),
  ];
  const draft = [gc(2, '1', [item(20, '1')], { gdmId: 9, gdm: { status: 'Draft', date: new Date() } })];
  const factory = [gc(4, 'FACTORY', [item(100, 'FACTORY')])];
  prisma.godown.findMany.mockResolvedValue([]);
  prisma.gC.findMany
    .mockResolvedValueOnce(free)
    .mockResolvedValueOnce(draft)
    .mockResolvedValueOnce([...free, ...draft, ...factory]);

  const router = require('../routes/warehouse');
  const layer = router.stack.find((l) => l.route?.path === '/warehouse-intelligence');
  const body = await new Promise((resolve) => {
    const res = { status: () => res, json: resolve };
    layer.route.stack.at(-1).handle({ query: {}, headers: {}, user: { role: 'admin' } }, res);
  });

  expect(body.summary).toMatchObject({ livePackages: 22, liveGcs: 3, draftPackages: 20, draftGcs: 1 });
  expect(body.customers[0]).toMatchObject({ livePackages: 22, draftPackages: 20 });
  expect(body.bays.map((b) => [b.godown, b.totalArticles, b.bundles])).toEqual([['1', 15, 0], ['2', 7, 7]]);
});

test('warehouse intelligence ignores a mixed GC whose rows are all FACTORY', async () => {
  const old = new Date(Date.now() - 30 * 24 * 60 * 60 * 1000);
  const onlyFactoryRows = gc(6, '1, FACTORY', [item(40, 'FACTORY')], { date: old });
  prisma.godown.findMany.mockResolvedValue([]);
  prisma.gC.findMany
    .mockResolvedValueOnce([onlyFactoryRows])
    .mockResolvedValueOnce([])
    .mockResolvedValueOnce([onlyFactoryRows]);

  const router = require('../routes/warehouse');
  const layer = router.stack.find((l) => l.route?.path === '/warehouse-intelligence');
  const body = await new Promise((resolve) => {
    const res = { status: () => res, json: resolve };
    layer.route.stack.at(-1).handle({ query: {}, headers: {}, user: { role: 'admin' } }, res);
  });

  expect(body.summary).toMatchObject({
    livePackages: 0, liveGcs: 0, overdueCount: 0, oldestDwellDays: 0, avgLiveDwellDays: 0,
  });
  expect(body.agingBuckets.reduce((sum, b) => sum + b.gcCount, 0)).toBe(0);
  expect(body.bays).toEqual([]);
});
