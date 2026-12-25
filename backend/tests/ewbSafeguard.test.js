const { createEwbSafeguard, needsEwbData } = require('../utils/ewbSafeguard');

const HOUR = 60 * 60 * 1000;
const NUMBER = '111122223333';
const bill = { ewbNo: Number(NUMBER), validUpto: '30/12/2026 11:59:00 PM' };
const newGc = (extra = {}) => ({ id: 1, gcNumber: 'BELL-1', date: new Date('2026-12-26'), ewbNumber: NUMBER, ewbRawData: null, ...extra });

function setup(gc, fetchImpl = async () => ({ ewb: { ...bill } })) {
  let time = new Date('2026-12-26T10:00:00Z').getTime();
  const logs = [];
  const prisma = {
    gC: {
      findUnique: jest.fn(async () => ({ ...gc })),
      findMany: jest.fn(async () => [{ ...gc }]),
      updateMany: jest.fn(async ({ where, data }) => {
        if (where.ewbNumber !== gc.ewbNumber) return { count: 0 };
        Object.assign(gc, data);
        return { count: 1 };
      }),
    },
    gcTrackingLog: { create: jest.fn(async ({ data }) => logs.push(data)) },
  };
  const fetchEwb = jest.fn(fetchImpl);
  const safeguard = createEwbSafeguard({ prisma, fetchEwb, now: () => time, log: { warn: () => {} } });
  return { safeguard, fetchEwb, prisma, logs, advance: (ms) => { time += ms; } };
}

describe('which GCs need E-Way details', () => {
  test.each([
    ['nothing stored', {}],
    ['a restored draft stub', { ewbRawData: { detectedCompany: 'B', ewayBillNo: NUMBER } }],
    ['another bill', { ewbRawData: { ...bill, ewbNo: 999988887777 } }],
  ])('%s', (_, extra) => expect(needsEwbData(newGc(extra))).toBe(true));

  test.each([
    ['complete details', { ewbRawData: bill }],
    ['no E-Way number', { ewbNumber: null }],
    ['a placeholder number', { ewbNumber: 'NO_EWB' }],
  ])('not %s', (_, extra) => expect(needsEwbData(newGc(extra))).toBe(false));
});

describe('after a GC is saved', () => {
  test('stores only the E-Way data and logs a copy', async () => {
    const gc = newGc();
    const t = setup(gc);
    expect(await t.safeguard.check(1)).toBe(true);
    expect(t.fetchEwb).toHaveBeenCalledWith(NUMBER, true);
    expect(Object.keys(t.prisma.gC.updateMany.mock.calls[0][0].data)).toEqual(['ewbRawData']);
    expect(t.logs[0]).toMatchObject({ actionType: 'EWB_FETCHED', metaData: bill });
  });

  test('keeps a manual AP/BELL reassignment', async () => {
    const gc = newGc({ ewbRawData: { reassignedTo: 'AP' } });
    await setup(gc).safeguard.check(1);
    expect(gc.ewbRawData).toEqual({ ...bill, reassignedTo: 'AP' });
  });

  test('leaves old GCs alone unless the number changed', async () => {
    const t = setup(newGc({ date: new Date('2026-12-10') }));
    expect(await t.safeguard.check(1)).toBe(false);
    expect(t.fetchEwb).not.toHaveBeenCalled();
    expect(await t.safeguard.check(1, { numberChanged: true })).toBe(true);
  });

  test('does not overwrite a number that changed while fetching', async () => {
    const gc = newGc();
    const t = setup(gc, async () => { gc.ewbNumber = '999988887777'; return { ewb: bill }; });
    t.prisma.gC.findUnique.mockImplementation(async () => newGc());
    expect(await t.safeguard.check(1)).toBe(false);
    expect(gc.ewbRawData).toBeNull();
    expect(t.logs).toHaveLength(0);
  });

  test('never throws when NIC refuses', async () => {
    const t = setup(newGc(), async () => { throw new Error('not assigned yet'); });
    await expect(t.safeguard.check(1)).resolves.toBe(false);
  });
});

describe('retries', () => {
  test('after 1, 6 and 24 hours, then stops', async () => {
    const t = setup(newGc(), async () => { throw new Error('down'); });
    await t.safeguard.check(1);
    for (const [wait, calls] of [[0, 1], [HOUR, 2], [5 * HOUR, 2], [HOUR, 3], [24 * HOUR, 4], [48 * HOUR, 4]]) {
      t.advance(wait);
      await t.safeguard.sweep();
      expect(t.fetchEwb).toHaveBeenCalledTimes(calls);
    }
  });

  test('a bill without a vehicle is not fetched again and again', async () => {
    const t = setup(newGc(), async () => ({ ewb: { ewbNo: Number(NUMBER), validUpto: '' } }));
    await t.safeguard.check(1);
    await t.safeguard.sweep();
    expect(t.fetchEwb).toHaveBeenCalledTimes(1);
  });

  test('takes at most 20 GCs in one run', async () => {
    const t = setup(newGc());
    t.prisma.gC.findMany.mockResolvedValue(Array.from({ length: 30 }, (_, i) => newGc({ id: i + 1 })));
    await t.safeguard.sweep();
    expect(t.fetchEwb).toHaveBeenCalledTimes(20);
  });
});
