import test from "node:test";
import assert from "node:assert/strict";
import { cycleState, newVoucherCycles, VOUCHER_RULE } from "../edge-functions/kweider-rewards-api/shopify-voucher-eligibility.mjs";
const cases = [
  [0, 0, []], [0, 49, []], [49, 50, []], [50, 99, []],
  [99, 100, [1]], [100, 101, []], [100, 199, []],
  [199, 200, []], [200, 201, []], [299, 300, [2]],
  [300, 400, []], [499, 500, [3]], [99, 500, [1, 2, 3]],
  [100, 99, []], [100, 100, []], [201, 200, []],
];
for (const [previousPoints, currentPoints, expected] of cases) {
  test(`crossing ${previousPoints} -> ${currentPoints}`, () => {
    assert.deepEqual(newVoucherCycles({ previousPoints, currentPoints,
      legacyRewardCycles: [], reservedVoucherCycles: [] }), expected);
  });
}
test("200-point boundaries exactly match original cycle rule", () => {
  for (const [balance, cycleNumber, cyclePoints] of [
    [0, 1, 0], [100, 1, 100], [200, 1, 200], [201, 2, 1],
    [300, 2, 100], [400, 2, 200], [401, 3, 1],
  ]) assert.deepEqual(cycleState(balance), { cycleNumber, cyclePoints });
});
test("all existing legacy rewards prevent a second entitlement", () => {
  assert.deepEqual(newVoucherCycles({ previousPoints: 99, currentPoints: 500,
    legacyRewardCycles: [1, 3], reservedVoucherCycles: [] }), [2]);
});
test("existing reservations prevent duplicate issuance after retries/refunds", () => {
  assert.deepEqual(newVoucherCycles({ previousPoints: 99, currentPoints: 300,
    legacyRewardCycles: [], reservedVoucherCycles: [1, 2] }), []);
});
test("no historical backfill at cutover", () => {
  assert.deepEqual(newVoucherCycles({ previousPoints: 450, currentPoints: 450,
    legacyRewardCycles: [], reservedVoucherCycles: [] }), []);
  assert.deepEqual(newVoucherCycles({ previousPoints: 450, currentPoints: 501,
    legacyRewardCycles: [], reservedVoucherCycles: [] }), [3]);
});
test("invalid inputs fail closed", () => {
  for (const amount of [-1, 1.5, NaN, Infinity, "100", 2147483648]) {
    assert.throws(() => newVoucherCycles({ previousPoints: amount, currentPoints: 100,
      legacyRewardCycles: [], reservedVoucherCycles: [] }));
  }
  assert.throws(() => newVoucherCycles({ previousPoints: 99, currentPoints: 100,
    legacyRewardCycles: [0], reservedVoucherCycles: [] }));
  assert.throws(() => newVoucherCycles({ previousPoints: 0, currentPoints: 2147483647,
    legacyRewardCycles: [], reservedVoucherCycles: [] }));
});
test("agreed commercial rules and no point debit", () => {
  assert.deepEqual(VOUCHER_RULE, { percentage: 5, minimumEligibleSpendGBP: 20,
    validityDays: 45, usesPerCycle: 1, debitPoints: false });
});
