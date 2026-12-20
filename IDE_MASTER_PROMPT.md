# Antigravity IDE — Autonomous A-to-Z Build, Backend, GitHub & Deploy Prompt

Unzip this kit into your project folder, open it in Antigravity IDE, and paste the prompt below. The IDE will handle almost everything automatically (Build → Supabase → GitHub → Vercel → Live Playwright Audit) and only pause if Google Cloud OAuth or a 2nd Supabase org needs your 1-click sign-in.

```text
Execute this complete A-to-Z autonomous build, database setup, GitHub push, Vercel deployment, and live Playwright audit for **Surplus Food Rescue** using all files in this workspace (`A_TO_Z_MASTER_PLAN.md`, `supabase/schema.sql`, `web/manifest.webmanifest`, `web/sw.js`, `web/vercel.json`, `web/assets/*`, `reference/original-wireframe-prototype.html`, `README.md`, `.gitignore`):

=== PHASE 1: BUILD COMPLETE FLAGSHIP WEB APP (`web/index.html` + `staging/index.preview.html`) ===
1. **All 18 Original Screens Upgraded & Live (Zero Dead Buttons):**
   - **Boot Splash + `#/login` (Default Entry):** Centered frosted glass card (`420px`, `border-radius: 28px`, full-width `calc(100% - 24px)` on mobile `<= 520px`) displaying `assets/icon-192.png` (`68x68px`), `Continue with Google`, expandable `Use Email / Admin ID`, `Create Account` & `Request Admin Access` tabs, compact `How it works` modal, and persistent `localStorage` Supabase auth (`persistSession: true`, `autoRefreshToken: true`, `detectSessionInUrl: true`, `storage: window.localStorage`) until explicit Sign Out. Include Instant Local Demo Mode fallback (seeded with *Veg meals: rice, dal, sabzi*, *Chapati and paneer curry*, *Discounted Bakery Pack*, plus Demo User & Demo Admin switcher) whenever Supabase keys are placeholders.
   - **Browse Free Food (`#/browse`) + Dynamic Item Detail (`#/item/:id`):** Live search, Veg/Non-Veg/Vegan pills, category chips, live Expiry Countdown badges, automatic item photos with clean category-icon fallback, and full detail view with atomic **`Claim this food`**.
   - **Pickup Confirmed & My Pickups (`#/pickups`):** 1-tap copyable Pickup Code (`FD-YYYY-XXXXX`), pickup location, countdown, **`Mark as collected`**, and `Back to Browse`.
   - **Discounted Food (`#/deals`) + Deal Reserved:** Original vs. deal price, % savings badge, countdown, **`Reserve this deal`**, and instant Deal Reserved confirmation with Pickup Code.
   - **10-Second Post Surplus (`#/post`):** Quick Category chips (`Meals`, `Snacks`, `Bakery`, `Groceries`, `Other` custom input), Diet pill, Free vs. Discounted price toggle, Servings stepper, Pickup Window chips (`1 hr`, `2 hrs`, `Tonight`), Location chips + custom `Other`, camera/gallery photo upload with client-side EXIF stripping.
   - **Your Impact (`#/impact`):** Live computed Meals Rescued, Est. Kg Saved, CO₂ Avoided, and rescue timeline.
   - **Admin Desk (`#/admin/overview`, `#/admin/users`, `#/admin/donations`, `#/admin/reports`):** Daily Operations front page with frosted emerald aurora header, 4 clickable KPIs (zero duplicate KPIs), Manage Users (`Block`/`Unblock`, Soft-Delete `Remove` + Trash Restore), Pending Donations (photos ON by default, 1-click `Approve`/`Reject`), and Reports with working **`Download report` (CSV export)**.

2. **All 8 Signature Visual Effects (Light Mode Emerald Edition) + Zero Layout Bugs:**
   - Animated 22s emerald/teal/harvest-gold aurora (`body::before` with `inset: 0; width: 100%; height: 100%` — NEVER negative inset) + 26px fading dot-grid (`body::after`) on `#F6F8F7` Light Mode canvas.
   - Frosted glass cards (`rgba(255,255,255,0.84)`, `blur(24px) saturate(1.6)`) with `color-mix()` semantic tints and colored ambient bottom shadows.
   - Rotating conic Border Glow (`@property --glow-angle` + `borderSpin`) + cursor spotlight on key cards.
   - Gradient Hero H1 + warm harvest-gold underline sweep.
   - `.logo-halo` header emblem framing `assets/icon-192.png` with white contrast disc + rotating emerald/gold conic ring.
   - **3D WebGL Crystal Liquid-Glass Header Orbs** (`<canvas class="crystal-orb-canvas" width="180" height="180">` Daylight Quartz coins with `.gl-ready` + SVG fallback) for Feedback, Notifications (with red unread dot), and Sign Out.
   - **Floating Pill Bottom Dock** (`Browse`, `Deals`, `Post`, `Pickups`, `Impact`) with real animated **inchworm `.glow-line` snake-glide** + **`.tap-ring` ripple**: `position: sticky !important; bottom: 14px !important;` inside the 430px desktop frame (`dockInsideFrame: true`), and `position: fixed !important; bottom: calc(12px + env(safe-area-inset-bottom)) !important;` on mobile `<= 520px`.
   - **Native Vertical Scrolling Always Unlocked:** `html, body, .app-shell, .app-frame` MUST keep `height: auto; overflow-x: clip; overflow-y: visible/auto;` (NEVER `height: 100dvh; overflow: hidden;` scroll traps), edge-to-edge full width on mobile `<= 520px`.
   - Wire all 5 pre-included icons in `web/assets/` across Boot Splash, `#/login`, `<head>` favicons, and `web/manifest.webmanifest`. Register `web/sw.js` with `reg.update()` on load + `visibilitychange` and loop-safe 1-time `controllerchange` reload.

=== PHASE 2: SUPABASE BACKEND AUTOMATION (CLI / MCP) ===
- Check available Supabase CLI / MCP orgs & project quota.
- If a free project slot is available, create project `surplus-food-rescue` (region `ap-south-1`), push `supabase/schema.sql`, create storage bucket `food-photos` (authenticated upload + signed URLs), enable Realtime on `food_listings`, `food_reservations`, and `notifications`, and inject `SUPABASE_URL` + `SUPABASE_ANON_KEY` into `web/index.html` and `staging/index.preview.html`.
- If the current Supabase org is already at the 2-project free-tier limit, keep the app running cleanly in Instant Local Demo Mode, deploy to Vercel anyway, and print the exact 1-step instruction to create a 2nd free Supabase org + paste the new project ref.

=== PHASE 3: GITHUB REPO + VERCEL PRODUCTION DEPLOY ===
1. Run a full secret scan (`0` private keys or service-role tokens) and JS/JSON syntax check.
2. Initialize git, update `README.md` with the final live URL, create GitHub repo `nikhilshanmukhii/surplus-food-rescue` via `gh` CLI (if not already created), commit (`feat: initial production build of Surplus Food Rescue portal`), and push `main`.
3. Deploy `web/` to Vercel production via `vercel --prod` (`web/vercel.json` ensures `Cache-Control: no-cache, no-store, must-revalidate` on `/`, `/index.html`, and `/sw.js`).

=== PHASE 4: LIVE PLAYWRIGHT A-TO-Z VERIFICATION ===
Test the live Vercel URL at **Wide Desktop (`1440×900`)**, **Windowed Desktop (`900×720`)**, and **Mobile (`390×844`)** and return a compact PASS/FAIL scorecard:
- `canScroll: true` (`window.scrollTo(0, 300)` updates `window.scrollY > 0` on mobile `390×844`)
- `dockInsideFrame: true` (`dockRect.bottom <= frameRect.bottom - 8` on `1440×900` & `900×720`)
- `mobileLoginFullWidth: true` (login card width `>= 340px` on `390×844`, `overflowX: 0`)
- `3/3` `.gl-ready` WebGL header orbs, `.logo-halo`, animated `.glow-line`, `0` console errors, `0` broken images (`naturalWidth > 0`), and working Browse → Claim → Pickup Code → Post Surplus → Admin Approve → CSV Report flows.
- At the end, print the live Vercel URL, GitHub URL, and the exact Google Cloud OAuth callback URI if Google Sign-In still needs 1 manual paste.
```
