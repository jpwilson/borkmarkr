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
- `brand/` — share cards, hero art and their sources; see `brand/README.md`.
- `launch/` — launch-month copy: handles, hooks, video scripts, posts, press,
  the App Store featuring nomination, the calendar.

All three screenshot sets come from `Scripts/make_screenshots.py`
(`bash Scripts/refresh_screenshots.sh` retakes the captures and rebuilds
everything). Which set goes in which slot is in `APPSTORE.md` → Screenshots.

Hand-outs generated for the owner to use once, such as the App Store Connect
cheat sheet (`python3 Scripts/make_app_store_sheet.py` →
`release/app-store-<version>.html`) and `supabase-steps.html`, go in
`release/` at the repo root, which git ignores.
