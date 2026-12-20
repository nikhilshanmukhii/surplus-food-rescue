# Surplus Food Rescue — A-to-Z Master Plan (All 18 Screens + All Flagship Effects)

## 1. Screen-by-Screen Coverage (Upgrading All 18 Wireframe Screens)
Every single screen from `reference/original-wireframe-prototype.html` is preserved and upgraded into a live, database-backed view:

| Original Wireframe Screen(s) | Upgraded Production Route & Behavior |
| :--- | :--- |
| `#Login`, `#Login-admin`, `#Signup`, `#Signup-admin`, `#Home` (How it works) | **`#/login` (Default Entry):** Centered frosted glass card (`420px`) with `assets/icon-192.png`, `Continue with Google`, expandable `Use Email / Admin ID`, `Create Account` / `Request Admin Access` toggle, compact `How it works` modal, and persistent `localStorage` session until explicit Sign Out. |
| `#Browse` | **`#/browse` (Home / Browse Free Food):** Live search, Veg/Non-Veg/Vegan pills, category chips, live Expiry Countdown badges, auto-shown food photos (clean category-icon tile fallback), and hero quick actions. |
| `#Food-hostel`, `#Food-restaurant` | **`#/item/:id` (Dynamic Food Detail):** Tapping any food card (including seeded *Veg meals: rice, dal, sabzi* and *Chapati and paneer curry*) opens full details: donor info, servings left, expiry timer, pickup spot, photo, and atomic **`Claim this food`** button. |
| `#Pickup` | **`#/pickups` (Pickup Confirmed & Active Pickups):** Shows 1-tap copyable Pickup Code (`FD-YYYY-XXXXX`), pickup location, countdown, **`Mark as collected`**, and `Back to Browse`. |
| `#Deals` | **`#/deals` (Discounted Food):** Dedicated discounted surplus feed showing original vs. deal price, % savings badge, expiry countdown, and **`Reserve this deal`**. |
| `#Deal-reserved` | **Deal Reserved Confirmation View:** Instant Pickup Code card with 1-tap Copy, `Back to deals`, and `Go to Browse`. |
| `#Donate` | **`#/post` (10-Second Post Surplus Food):** Quick Category chips (`Meals`, `Snacks`, `Bakery`, `Groceries`, `Other` custom text), Diet pill, Free vs. Discounted price toggle, Servings stepper, Pickup Window chips (`1 hr`, `2 hrs`, `Tonight`), Location chips + custom `Other`, camera/gallery upload with client-side EXIF stripping. |
| `#Impact` | **`#/impact` (Your Impact):** Live DB-computed Meals Rescued, Est. Kg Saved, CO₂ Avoided, and personal rescue timeline. |
| `#Admin-home` | **`#/admin/overview` (Daily Operations Front Page):** Frosted emerald aurora header, 4 clickable KPI cards (Pending Donations, Active Listings, Live Pickups, Completed Rescues), live Action Needed queue — zero duplicate KPIs. |
| `#Admin-users` | **`#/admin/users` (Manage Users):** Live user & donor directory with working **`Block` / `Unblock`** and **`Remove`** (Soft-Delete + Trash Restore). |
| `#Admin-donations`, `#Admin-updated` | **`#/admin/donations` (Pending Donations):** Photos ON by default, 1-click **`Approve`** / **`Reject`** updating live state immediately + Trash Restore toggle. |
| `#Admin-reports` | **`#/admin/reports` (Reports):** Live rescue analytics + working **`Download report` (CSV export)**. |

## 2. All 8 Signature Visual Effects (Ported from BIET Lost & Found — Emerald Edition)
1. **Animated Ambient Aurora (`body::before`, 22s drift) + 26px Fading Dot-Grid (`body::after`):** Emerald (`#15803D`), Teal (`#218B8B`), and Warm Harvest Gold (`#F59E0B`) soft mist on crisp `#F6F8F7` Light Mode canvas.
2. **Frosted Glass & `color-mix()` Tinted Cards:** `rgba(255,255,255,0.84)` + `backdrop-filter: blur(24px) saturate(1.6)` with soft colored ambient bottom shadows.
3. **Rotating Conic Border Glow (`@property --glow-angle` + `borderSpin`) + Cursor Spotlight:** Subtle luminous hover/focus border sweep on hero cards, food cards, and KPI cards.
4. **Gradient Hero H1 + Gold Underline Sweep:** Editorial emerald-to-teal gradient headline with crisp warm gold underline sweep.
5. **`.logo-halo` Header Emblem:** Crisp white contrast disc + outer emerald/gold ambient glow + rotating conic glow-line border framing `assets/icon-192.png`.
6. **3D WebGL Crystal Liquid-Glass Header Orbs:** Real WebGL Daylight Quartz refracting coins (`<canvas class="crystal-orb-canvas" width="180" height="180">`) for Feedback, Notifications (with red unread dot), and Sign Out — with crisp SVG fallback.
7. **Floating Pill Bottom Dock + Inchworm `.glow-line` Snake-Glide + `.tap-ring` Ripple:** `position: fixed` frosted pill dock (`Browse`, `Deals`, `Post`, `Pickups`, `Impact`) with staggered `left`/`right` inchworm snake-glide bar (`height: 3px`, emerald-to-gold glow) and expanding circular tap ripple.
8. **Edge-to-Edge Mobile Layout (`@media (max-width: 520px)`):** Centered `430px` phone frame on desktop, 100% edge-to-edge full width on real mobile screens (`overflowX: 0`).
