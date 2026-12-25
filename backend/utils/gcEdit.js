// Rules for editing an existing GC (PUT /api/gcs/:id).

const ewbNo = (value) => String(value ?? '').trim();

/**
 * The GC screen does not load the stored E-Way Bill data when editing, and it
 * sends the branch the user is currently viewing. Neither may change the record.
 *
 * - branch: a GC always stays in the branch it was booked in.
 * - ewbRawData: keep the stored copy when none is sent for the same E-Way Bill.
 *   Return `clearValue` when the number was changed or removed.
 */
function applyGcEditRules(gcData, previous, clearValue) {
  const data = { ...gcData };
  delete data.branch;

  if (data.ewbRawData === null || data.ewbRawData === undefined) {
    delete data.ewbRawData;
    const numberChanged = data.ewbNumber !== undefined && ewbNo(data.ewbNumber) !== ewbNo(previous?.ewbNumber);
    if (numberChanged) data.ewbRawData = clearValue;
  }

  return data;
}

module.exports = { applyGcEditRules };
