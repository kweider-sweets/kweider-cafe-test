/* KWEIDER Shopify voucher display (staged only; not loaded by production pages).
 * The server, not the browser, must verify eligibility and Shopify redemption.
 * Never changes loyalty points or existing rewards.
 */
(function (root) {
  "use strict";
  const SHOP_URL = "https://kweidersweets.co.uk/";
  function normalizeVoucher(value, now = Date.now()) {
    if (!value || typeof value !== "object") return { kind: "none" };
    const status = String(value.status || "").toLowerCase();
    const code = String(value.code || "").trim();
    const expiresAt = String(value.expiresAt || "");
    const expiresMs = Date.parse(expiresAt);
    if (status === "used" || status === "redeemed") return { kind: "used" };
    if (status === "expired" || (Number.isFinite(expiresMs) && expiresMs <= now)) {
      return { kind: "expired" };
    }
    if (status !== "active" || !/^[A-Za-z0-9_-]{6,64}$/.test(code) || !Number.isFinite(expiresMs)) {
      return { kind: "none" };
    }
    return { kind: "active", code, expiresAt };
  }
  function render(container, voucher, options = {}) {
    if (!container || typeof container.replaceChildren !== "function") return;
    const doc = container.ownerDocument;
    const state = normalizeVoucher(voucher);
    container.replaceChildren();
    if (state.kind === "none" || state.kind === "expired") {
      container.hidden = true;
      return;
    }
    container.hidden = false;
    const heading = doc.createElement("h3");
    heading.textContent = state.kind === "used"
      ? "Thank you for shopping with KWEIDER! · شكراً لتسوقك من قويدر"
      : "Your 5% Online Reward · مكافأة خصم 5%";
    container.append(heading);
    const details = doc.createElement("p");
    if (state.kind === "used") {
      details.textContent = "Discover more at KWEIDER · اكتشف المزيد من منتجات قويدر";
    } else {
      const date = new Date(state.expiresAt).toLocaleDateString("en-GB", {
        day: "2-digit", month: "short", year: "numeric"
      });
      details.textContent = "Minimum £20. One use. Excludes offers and wholesale. Valid until " +
        date + " · حد أدنى £20، مرة واحدة، باستثناء العروض والجملة";
    }
    container.append(details);
    if (state.kind === "active") {
      const code = doc.createElement("code");
      code.textContent = state.code;
      container.append(code);
      const copy = doc.createElement("button");
      copy.type = "button";
      copy.textContent = "Copy code · نسخ الكود";
      copy.addEventListener("click", async () => {
        if (options.copyCode) await options.copyCode(state.code);
        else if (root.navigator && root.navigator.clipboard) await root.navigator.clipboard.writeText(state.code);
      });
      container.append(copy);
    }
    const link = doc.createElement("a");
    link.href = SHOP_URL;
    link.textContent = "Shop KWEIDER · تسوّق الآن";
    link.rel = "noopener";
    container.append(link);
  }
  const api = Object.freeze({ normalizeVoucher, render });
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  if (root) root.KweiderShopifyVoucher = api;
})(typeof window !== "undefined" ? window : globalThis);
