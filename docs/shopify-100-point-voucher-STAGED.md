# KWEIDER Rewards — Shopify 5% Voucher (STAGED, NOT LIVE)
Date: 2026-12-05

## Production guardrail
The real Rewards Supabase project is `fwjiceleybxhgetsvsvp`. This project was NOT accessible to the current connected Supabase account (permission denied). **Do not deploy, migrate, backfill, or change current `discount_5` rewards while that remains true.**

The existing server awards 50/100/200 point rewards by `kweider_issue_rewards_and_messages`. The existing 100-point definition is `discount_5` (£5 in-store) as of the available GitHub migrations. Existing issued rewards may already reference it. Do not relabel them in-place or switch them silently to online codes.

## Approved new scheme
- At 50 points: existing £5 off next café bill unchanged.
- At 100 points in a 200-point cycle: issue **one** personalised **5%** Shopify code; **never debit points**.
- Code: minimum eligible order £20; 45 days from issuance; one successful redemption; no maximum order/discount cap; no shipping discount; exclude wholesale and special-offer items; do not combine with other discounts.
- The voucher remains visible with actual expiry until used or expired; after Shopify confirms use, replace with encouraging message and link to `https://kweidersweets.co.uk/`.
- At 200 points: existing breakfast-for-two reward and next 200-point cycle untouched; an unused voucher from previous cycle remains valid until its own expiry.
- Existing customer points, identifiers, loyalty transactions, welcome coffee, PIN/QR/staff checkouts and purchases must not change.

## Safe implementation once access is restored
1. Read active database schema, triggers/RPC and Edge Function **live version**; export non-sensitive schema/backup before modification. Compare to GitHub source; deployed function may differ.
2. Add a separate `kweider_shopify_vouchers` table, with unique `(member_id,cycle_number)`, Shopify discount ID, code, issue/expiry, verified used timestamp/order reference, processing state and retries. Use RLS; privileged writes only, no anonymous access.
3. At member-verified authenticated endpoint, re-check cumulative points and cycle server-side, using same 200-point boundary logic as the current database. Never trust points/member ID/cycle supplied by browser. Use a race-safe per-cycle reservation, retry the **same** reservation after failure, and return the existing code instead of issuing another.
4. From the Edge Function only, use Shopify Admin GraphQL code discount create. Never expose Shopify access tokens to the browser or repository. Verify exact current Shopify API schema/scopes and collection eligibility. Store no token in code.
5. Scope discount to eligible goods (not wholesale/promotions). For a mixed cart, only eligible lines can receive discount, with the £20 threshold validated against **eligible** goods. Test checkout with wholesale, sale products, shipping, plus promo codes. Do not issue all-product blanket discount until these exclusions are actually enforceable.
6. Use a verified Shopify redemption event and periodic reconciliation/secure query to mark vouchers used. Verify webhook HMAC and idempotency, and never hide code solely on a browser navigation or user click.
7. Expose the voucher as an **additional** top-level API field (`onlineVouchers`), not by replacing legacy `kweider_member_rewards`. Preserve existing 100-point café rewards already issued according to a separately approved migration policy.
8. Mount the staged `assets/js/shopify-voucher-card.js` only after API contract, error handling, and checkout tests succeed. No browser-side issuance, balance updates or arbitrary code generation.
9. Test with synthetic member across 49/50/99/100/199/200/201/300/400 points; duplicate requests; two devices; issuing during transient Shopify outage; expiry; voucher used in Shopify; unused previous-cycle code; mixed eligible/excluded cart; no double discount; all existing staff checkout, £5, breakfast rewards.
10. Deploy off-peak only after dry run, database backup and owner verification. No new paid subscription.

## Status, 2026-12-05
- Staged **read-only** voucher UI module on a separate GitHub feature branch.
- Not imported by production rewards.html; not active.
- No Supabase migration, Edge Function deployment, Shopify code issuance, or customer-data changes.
- Main branch and production application unaffected by this branch.
