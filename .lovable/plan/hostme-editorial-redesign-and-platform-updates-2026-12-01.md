# Hostme editorial redesign and platform updates

## What will change

- Replace the current slate/purple theme with the attached warm editorial direction: cream bright mode, coordinated ink-dark mode, condensed display type, black pill actions, high-contrast badges, and rounded 16:9 image cards.
- Add the requested “Coming Soon” labels to rent, paid sponsor options, and slot expansion without silently changing existing purchase entitlements.
- Refine Write Anything so its full 16:9 image sits beside the host name and first two text lines, with remaining text flowing below. Clarify visitor-email privacy in message popups and update the share popup copy.
- Use name-based Host URLs (`/{name}`) and gift-page URLs (`/page/{name}`), enforce uniqueness, retain redirects for old links, and add owner-confirmed transfers and safe name release on deletion.
- Make gift pages share the banner preview above and below the community board, prefill a banner announcement, add the share and “Visit my page” actions, preserve the Host-page canonical URL, and label the board with the Host name.
- Add an owner-only grouped static-page hub. Replace the single-post board presentation with recent and top-starred lists, account-based message stars, and a lifetime star total that survives replacing a post.
- Add the owner-only platform fee settings card with the requested formula and live preview. Based on your answer, apply the formula to buyer checkout totals while preserving the existing base prices and catalog records.
- Send transactional notices to the buyer and Host only after Stripe confirms payment. Keep the existing return-and-sync flow; email delivery requires a verified sender domain.
- Check the account menu’s plus/dropdown ordering and pending-invitation highlight, retain Spain as the business country, and use `https://hostmeonline.com` for canonical/share links.

## Technical details

- Keep the existing TanStack Start, Lovable Cloud, and Stripe Checkout architecture. Payment methods remain dynamically selected; Stripe can show Card, Google Pay, or UPI only when the account, currency, buyer location, and Stripe configuration support them.
- Add database changes through Lovable Cloud migrations with explicit grants and row-level access rules. Check existing names before adding uniqueness rules; keep purchase, payout, and audit records when a Host page is removed or transferred.
- Use authenticated, single-use transfer acceptance so a recipient must verify the requested email before ownership changes. Preserve existing restrictions on deleting pages with outstanding balances or active value.
- Make external banner display and click handling resolve the same selected slide, including paid rented slots; redirect clicks to the owner Host page with the selected Host pinned for that browser session and record the shared click/entry counters.
- Keep email sending on the existing verified-checkout path rather than adding a webhook. If a buyer closes checkout and never returns, the existing sync flow cannot send the confirmation until they return.
- Update app-generated links for the public domain. Connecting DNS, GitHub, or Vercel deployment settings is outside app code and will not be changed by this implementation.

## Verification

- Add focused tests for uniqueness/name resolution, transfer authorization, message-star lifetime behavior, and the specified gross-up calculation.
- Verify owner and visitor views, URL redirects, shared-banner image/click counter flow, fee preview and checkout session creation without making a live charge.
- Check the revised theme at mobile and desktop sizes and confirm the current preview has no build or runtime errors.