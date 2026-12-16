# Marketing (in the repo)

App Store assets and the scripts that make them. Outreach marketing (posters,
landing page, launch copy for socials, UGC, ads) is a separate project outside
this repo, in `../borkmarkr-marketing`.

- `screenshots/` — App Store panels, 6.9" (1320 × 2868), plain names
  (`01-library.png` …). Slot: iPhone with Dynamic Island (large display).
- `screenshots-6.3/` — the same panels at 1206 × 2622, named `…-6.3in.png`.
  Slot: iPhone with Dynamic Island (medium display), required.
- `screenshots-6.5/` — the same panels at 1284 × 2778, named `…-6.5in.png`.
  Slot: iPhone with Face ID (large display), optional.
- `captures/` — raw simulator captures the panels are made from. Not committed.
- `brand/` — share cards, hero art and their sources for the website and
  socials; see `brand/README.md`. The app's own icons and illustration style
  are in `Branding/` at the repo root (see `Branding/README.md`).
- `app-store-nomination.md` — the App Store featuring nomination ("App Launch").
- Launch-month copy (handles, hooks, video scripts, posts, press, the calendar)
  moved to the outreach folder: `../borkmarkr-marketing/copy/launch/`.
- The outreach folder's `demo/DemoTour.swift` is a UI-test tour that records the
  demo clips; it is kept outside this repo on purpose (see its `demo/README.md`).
- Old notes and hand-offs (the marketing brief and reply, the v2 design
  hand-off, the old brk_dark/brk_light images) are in `archive/` at the repo
  root, kept for history.

All three screenshot sets come from `Scripts/make_screenshots.py`
(`bash Scripts/refresh_screenshots.sh` retakes the captures and rebuilds
everything). Which set goes in which slot is in `APPSTORE.md` → Screenshots.

Hand-outs generated for the owner to use once, such as the App Store Connect
cheat sheet (`python3 Scripts/make_app_store_sheet.py` →
`release/app-store-<version>.html`) and `supabase-steps.html`, go in
`release/` at the repo root, which git ignores.
