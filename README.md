# Surplus Food Rescue

**Live URL:** https://surplus-food-rescue-five.vercel.app

A real-time surplus food sharing web app connecting **Donors** and **Receivers** directly via **Supabase** (`wvcbtaeeplsddnuhtbyb`, isolated `sfr_`-prefixed schema with RLS).

## Architecture
- **Frontend:** [web/index.html](web/index.html) — editorial light/dark UI, zero emojis, GPU-accelerated Glow Line Flow dividers, masked card border beams, and animated `Available → Claimed → Picked Up` status tracker.
- **Database (`supabase/04_sfr_prefixed_shared_schema.sql`):**
  - `public.sfr_profiles` (`role`: `donor` / `receiver`, `full_name`, `phone`, `org_name`)
  - `public.sfr_listings` (`status`: `available` / `claimed` / `picked_up` / `cancelled`, `diet_type`, `servings`, `pickup_location`, `expires_at`, `claimed_by`)
  - Atomic Postgres RPCs: `public.sfr_claim_listing(uuid)` and `public.sfr_unclaim_listing(uuid)`
  - Strict RLS enabled on all `sfr_*` tables (`study_notes` and `study_progress` remain untouched)
  - Realtime enabled on `public.sfr_listings`
- **Auth:** Real Google OAuth (`signInWithOAuth({ provider: 'google', options: { redirectTo: window.location.origin } })`) + Email/Password sign-in via Supabase Auth. No Demo Mode fallback.
