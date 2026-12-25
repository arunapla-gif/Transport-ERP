// Fills in missing E-Way Bill details after a GC has been saved.
// Writes only `ewbRawData` (plus a tracking log); a save never waits for it or fails because of it.

// GCs booked before this day are left as they are, unless their E-Way number changes.
const SAFEGUARD_FROM = new Date('2026-12-25T00:00:00+05:30');

const HOUR = 60 * 60 * 1000;
const RETRY_AFTER = [1 * HOUR, 6 * HOUR, 24 * HOUR];
const SWEEP_DAYS = 3;
const SWEEP_LIMIT = 20;

const digits = (value) => String(value ?? '').replace(/\s+/g, '');
const isEwbNumber = (value) => /^\d{12}$/.test(digits(value));

const asObject = (raw) => (raw && typeof raw === 'object' ? raw : null);

/** True when a GC has an E-Way number but the stored details are missing, partial or for another bill. */
function needsEwbData(gc) {
  if (!isEwbNumber(gc?.ewbNumber)) return false;
  const raw = asObject(gc.ewbRawData);
  if (!raw || !raw.validUpto) return true;
  const rawNumber = digits(raw.ewbNo ?? raw.ewayBillNo);
  return rawNumber !== '' && rawNumber !== digits(gc.ewbNumber);
}

function createEwbSafeguard({ prisma, fetchEwb, now = () => Date.now(), log = console }) {
  const attempts = new Map(); // "gcId:number" -> { tries, nextAt }
  const running = new Set();

  async function fill(gc) {
    const key = `${gc.id}:${digits(gc.ewbNumber)}`;
    if (running.has(key)) return false;
    running.add(key);
    try {
      const prefersBell = String(gc.gcNumber || '').toUpperCase().startsWith('B');
      const { ewb } = await fetchEwb(digits(gc.ewbNumber), prefersBell);
      if (!asObject(ewb)) throw new Error('Empty E-Way Bill response');

      // A manual AP/BELL reassignment made by staff must survive the refresh.
      const reassignedTo = asObject(gc.ewbRawData)?.reassignedTo;
      const data = reassignedTo ? { ...ewb, reassignedTo } : ewb;

      // Matching on the number keeps a later change from being overwritten.
      const { count } = await prisma.gC.updateMany({
        where: { id: gc.id, ewbNumber: gc.ewbNumber },
        data: { ewbRawData: data },
      });
      // A bill without a vehicle has no validity yet, so a successful fetch is not retried.
      attempts.set(key, { tries: Infinity, nextAt: 0 });
      if (!count) return false;

      await prisma.gcTrackingLog.create({
        data: {
          gcId: gc.id,
          actionType: 'EWB_FETCHED',
          description: `E-Way Bill ${digits(gc.ewbNumber)} fetched and raw data securely stored.`,
          metaData: data,
        },
      });
      return true;
    } catch (error) {
      const tries = (attempts.get(key)?.tries || 0) + 1;
      const wait = RETRY_AFTER[tries - 1];
      attempts.set(key, { tries: wait ? tries : Infinity, nextAt: now() + (wait || 0) });
      log.warn(`E-Way details not fetched for ${gc.gcNumber}: ${error.message}`);
      return false;
    } finally {
      running.delete(key);
    }
  }

  const select = { id: true, gcNumber: true, date: true, ewbNumber: true, ewbRawData: true };

  /** Call after a GC is saved. Never throws. */
  async function check(gcId, { numberChanged = false } = {}) {
    try {
      const gc = await prisma.gC.findUnique({ where: { id: gcId }, select });
      if (!gc || !needsEwbData(gc)) return false;
      if (!numberChanged && !(gc.date >= SAFEGUARD_FROM)) return false;
      return await fill(gc);
    } catch (error) {
      log.warn(`E-Way safeguard failed for GC ${gcId}: ${error.message}`);
      return false;
    }
  }

  /** Retries recent GCs that still have no details. Never throws. */
  async function sweep() {
    try {
      const recent = new Date(now() - SWEEP_DAYS * 24 * HOUR);
      const gcs = await prisma.gC.findMany({
        where: {
          date: { gte: recent > SAFEGUARD_FROM ? recent : SAFEGUARD_FROM },
          ewbNumber: { not: null },
        },
        select,
        orderBy: { id: 'desc' },
      });
      const due = gcs.filter((gc) => {
        if (!needsEwbData(gc)) return false;
        const state = attempts.get(`${gc.id}:${digits(gc.ewbNumber)}`);
        return !state || (state.tries !== Infinity && now() >= state.nextAt);
      });
      for (const gc of due.slice(0, SWEEP_LIMIT)) await fill(gc);
    } catch (error) {
      log.warn(`E-Way safeguard sweep failed: ${error.message}`);
    }
  }

  return { check, sweep };
}

module.exports = { createEwbSafeguard, needsEwbData, SAFEGUARD_FROM };
