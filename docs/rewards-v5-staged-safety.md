# KWEIDER Rewards V5 — staged eligibility and release guardrails

**Not deployed.** This branch starts from the current production main branch. The code and tests here are independent of live members and Shopify; nothing on this branch is imported into the live application.

## Existing behavior that must remain intact
- 1 point per £1; cumulative progress. The database treats 200, 400, ... as the last point of the preceding cycle.
- The 50-point in-store £5 and 200-point breakfast-for-two rewards continue unchanged.
- Preserve every historical 100-point in-store `discount_5` reward, whether available, redeemed or expired. Do not relabel, delete, revoke or replace a previously issued reward.
- No historical backfill of the new online voucher. Only a new threshold crossing after activation is eligible; exclude cycles with any legacy reward or existing online reservation.
- No changes to points balances, transactions, member IDs, QR access, staff checkout or the welcome coffee.

## New online benefit
One personalized 5% Shopify code per 200-point cycle, £20 minimum eligible spend, 45 days, one redemption, no points debit, no maximum discount cap, offers and wholesale excluded. Shipping excluded and discount combinations disabled. Shopify must enforce the exclusions and minimum on eligible merchandise. Do not create an all-product code as a fallback.

## Implement next (before any deployment)
1. Confirm a backup is safely retained, independently verify restoration readiness, and compare live SQL and deployed function source with the pinned baseline.
2. Design and test an additive ledger/outbox with RLS and no direct browser grants; database uniqueness on member/cycle. Create the online reservation atomically with the committed points transaction or a transactionally reliable event, at the same time as suppressing only future legacy 100-point issuance. Retain prior rewards and the existing 50/200 behavior. Keep the feature disabled by default; the activation boundary must not retrospectively award codes. Do not deactivate the existing legacy definition as a shortcut because that could hide or undermine prior rewards.
3. Verify Shopify credentials and exact current Admin API contract privately, create approved eligible-product scope, and test excluded items / wholesale / mixed carts / minimum order / single use. Keep tokens out of the repository and browser.
4. Issue a persisted deterministic reservation code with idempotent recovery: after timeout, reconcile against Shopify before retrying. Never mint a second code for the same cycle. Only report active after Shopify confirms successful creation. Expiry = 45 days from issuance.
5. Authenticate member token on the server, do not accept client points/member/cycle, return only that member's vouchers. Render without exposing any code after verified use or expiry; preserve unused prior-cycle vouchers until expiry. Reconcile Shopify redemption via authenticated, idempotent webhook or API verification.
6. Test checkout, QR, staff, legacy rewards, notification preferences, concurrent devices, multi-cycle jumps, retries, reversals and refunds using synthetic data. The pure module does not implement database uniqueness, Shopify, authorization, or transactional safety.
7. Explicit owner approval before production migrations, Edge Function deployment, or merging/publishing main.

## Current staged test
Run `node --test tests/shopify-voucher-eligibility.test.mjs` (22 synthetic tests). The module calculates candidate new threshold crossings only. It does not issue a voucher or modify a member. The previous read-only voucher UI is carried forward, but remains unmounted.

## Database stage — 2026-12-23
- Live schema and existing trigger/function were inspected by read-only queries. The existing legacy 100-point entitlement coverage check found no missing cycles. Existing function execution is not granted to anon/authenticated.
- `docs/rewards-v5/01-voucher-ledger.DRAFT.sql`: staged, not applied. Preserves the current award routine except for a one-way cutover guard, and reserves only actual threshold crossings in the same points-update transaction. The control defaults to inactive; the original 50/100/200 behavior remains until a separate activation.
- `02-cutover.DRAFT.sql`: separate guarded cutover; aborts for missing legacy rewards or unexpected reservations. Do not activate before end-to-end Shopify verification.
- `03-eligibility-readonly-test.sql`: 23/23 synthetic cases passed on PostgreSQL using a SELECT-only CTE, including cutover, duplicate, refund and integer boundary cases. This does not validate DDL, grants, trigger execution or concurrent transactions.
- `04-isolated-regression-fixture.sql`: psql-only test harness requiring a clean local database named `kweider_rewards_v5_fixture`. Uses fictitious records and asserts pre/post-cutover rewards, cycle uniqueness, balances, permissions. Prepared, not executed because this development environment has no local PostgreSQL server or CLI. Run it in isolation before deriving any Supabase migration.
- No database schema change or Edge Function deployment has occurred. Keep the implementation drafts out of `supabase/migrations` until tests and review pass. Shopify issuing, verified redemption, customer scope/exclusions, async worker, user interface and notifications are not implemented.
