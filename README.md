# Save Meal

**Live URL:** https://surplus-food-rescue-five.vercel.app

A real-time **2-Interface** surplus food sharing platform (**User Portal** + **Admin Desk**) powered by **Supabase** (`wvcbtaeeplsddnuhtbyb`, isolated `sfr_`-prefixed schema with RLS & Realtime).

## Features
- **Interface 1 — User Portal (`#/browse`, `#/donor`, `#/pickups`, `#/profile`):**
  - Quick-tap Category & Pickup Location chips (with custom `Other`), `SM-XXXXXX` Reference ID (1-tap Copy), `+91` `5-5` phone formatting, Veg/Non-Veg/Vegan filters, live countdowns, atomic **Claim / Release Pickup**, Donor **Confirm Handover / Cancel / Soft-Delete + `8s` Undo toast**, and live Activity Notification bell.
- **Interface 2 — Admin Desk (`#/admin/overview`, `#/admin/listings`, `#/admin/activity`, `#/admin/users`, `#/admin/trash`, `#/admin/governance`):**
  - Strictly gated by `public.is_sfr_admin()`. Daily Operations KPIs (excluding soft-deleted items), live Pending Pickups Queue, All Listings table + Full Detail Drawer, searchable `sfr_activity_log` timeline, Users Directory, Trash / Restore / Permanent Delete queue, and Capacity & Governance card.
- **Database (`supabase/07_save_meal_v2.sql`):**
  - `sfr_profiles`, `sfr_listings` (`ref_code`, `category`, `drop_off_note`, `deleted_at`, `deleted_by`, `picked_up_at`), `sfr_activity_log`, `sfr_admins`.
  - Anti-spam triggers: max `3` new listings/hour and max `5` open listings per non-admin donor.
  - Zero impact on `study_notes` or `study_progress`.
