const { applyGcEditRules } = require('../utils/gcEdit');

const CLEAR = Symbol('clear');
const previous = { ewbNumber: '111122223333' };
const apply = (data) => applyGcEditRules(data, previous, CLEAR);

describe('editing a GC', () => {
  test('never moves it to another branch', () => {
    expect(apply({ branch: 'MAIN', privateMark: 'x' })).toEqual({ privateMark: 'x' });
  });

  test.each([null, undefined])('keeps the stored E-Way data when %s is sent for the same number', (ewbRawData) => {
    expect(apply({ ewbNumber: ' 111122223333 ', ewbRawData })).not.toHaveProperty('ewbRawData');
  });

  test('keeps the stored E-Way data when the number is not sent at all', () => {
    expect(apply({ ewbRawData: null })).not.toHaveProperty('ewbRawData');
  });

  test.each(['999988887777', '', null])('clears the old data when the number becomes %j', (ewbNumber) => {
    expect(apply({ ewbNumber, ewbRawData: null }).ewbRawData).toBe(CLEAR);
  });

  test('saves newly fetched E-Way data', () => {
    const ewbRawData = { validUpto: '30/12/2026' };
    expect(apply({ ewbNumber: '999988887777', ewbRawData }).ewbRawData).toBe(ewbRawData);
  });

  test('a GC without an E-Way Bill stays without one', () => {
    expect(applyGcEditRules({ ewbNumber: null, ewbRawData: null }, { ewbNumber: null }, CLEAR)).toEqual({ ewbNumber: null });
  });
});
