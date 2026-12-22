// Staged server-side eligibility logic only. Do not call from a browser or
// deploy until the transactional DB reservation and Shopify integration pass.
// Points are cumulative: the database treats 200, 400, etc. as the end of
// the preceding cycle; the following point begins the next cycle.
export const CYCLE_SIZE = 200;
export const ONLINE_THRESHOLD = 100;
export const VOUCHER_RULE = Object.freeze({
  percentage: 5, minimumEligibleSpendGBP: 20, validityDays: 45,
  usesPerCycle: 1, debitPoints: false,
});
const MAX_POINTS = 2147483647; // existing PostgreSQL integer points_balance
function points(value, label) {
  if (!Number.isSafeInteger(value) || value < 0 || value > MAX_POINTS) {
    throw new RangeError(label + " must be a non-negative PostgreSQL integer");
  }
  return value;
}
function cycleSet(values, label) {
  if (!Array.isArray(values)) throw new TypeError(label + " must be an array");
  for (const value of values) {
    if (!Number.isSafeInteger(value) || value < 1 || value > Math.ceil(MAX_POINTS / CYCLE_SIZE)) {
      throw new RangeError(label + " contains an invalid cycle");
    }
  }
  return new Set(values);
}
export function cycleState(balance) {
  const p = points(balance, "balance");
  return p === 0
    ? { cycleNumber: 1, cyclePoints: 0 }
    : { cycleNumber: Math.floor((p - 1) / CYCLE_SIZE) + 1,
        cyclePoints: ((p - 1) % CYCLE_SIZE) + 1 };
}
// These are candidates for NEW reservations, not permission to issue a code.
// Both balances must come from an authoritative, committed points transaction,
// or from within the same locked DB transaction. Never accept them from a client.
// The activation time/starting balance must be established in the DB transaction.
// No historical backfill, including members already past 100 at launch.
// Preserve all previously issued legacy discount_5 rewards (even expired/used).
// Persistent uniqueness (member_id, cycle_number) must enforce this across retries,
// concurrent devices, refunds and process restarts; this pure function cannot.
export function newVoucherCycles({ previousPoints, currentPoints, legacyRewardCycles,
                                    reservedVoucherCycles }) {
  const before = points(previousPoints, "previousPoints");
  const after = points(currentPoints, "currentPoints");
  const legacy = cycleSet(legacyRewardCycles, "legacyRewardCycles");
  const reserved = cycleSet(reservedVoucherCycles, "reservedVoucherCycles");
  if (after <= before) return [];
  const first = Math.max(1, Math.floor((before - ONLINE_THRESHOLD) / CYCLE_SIZE) + 2);
  const last = Math.floor((after - ONLINE_THRESHOLD) / CYCLE_SIZE) + 1;
  // Fail closed on implausibly large jumps instead of allocating unbounded work.
  // Normal legitimate large jumps must be reviewed/reconciled by a manager.
  if (last - first + 1 > 1000) throw new RangeError("voucher cycle jump requires review");
  const candidates = [];
  for (let cycle = first; cycle <= last; cycle++) {
    if (!legacy.has(cycle) && !reserved.has(cycle)) candidates.push(cycle);
  }
  return candidates;
}
