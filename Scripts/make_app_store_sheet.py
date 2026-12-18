#!/usr/bin/env python3
"""Build the App Store Connect cheat sheet for the current version from
APPSTORE.md: the exact text for each field, with copy buttons, and the steps.

    python3 Scripts/make_app_store_sheet.py            # release/app-store-<version>.html
    python3 Scripts/make_app_store_sheet.py --build 24 --out /some/where.html
    python3 Scripts/make_app_store_sheet.py --repo /path/to/main/checkout

Version and build come from project.yml (MARKETING_VERSION,
CURRENT_PROJECT_VERSION). The page is a one-off hand-out for the owner, so it
goes in release/, which git ignores.
"""
import argparse, html, pathlib, re

ROOT = pathlib.Path(__file__).resolve().parent.parent


def project_setting(name):
    m = re.search(rf"^\s*{name}:\s*\"?([^\"\s]+)\"?\s*$", (ROOT / "project.yml").read_text(), re.M)
    assert m, f"{name} not found in project.yml"
    return m.group(1)


version = project_setting("MARKETING_VERSION")
ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
ap.add_argument("--build", default=project_setting("CURRENT_PROJECT_VERSION"),
                help="build number (default: CURRENT_PROJECT_VERSION in project.yml)")
ap.add_argument("--out", type=pathlib.Path, default=ROOT / "release" / f"app-store-{version}.html",
                help="output .html (default: release/app-store-<version>.html)")
ap.add_argument("--repo", default=str(ROOT),
                help="checkout the page's paths point at (default: this one; pass the main "
                     "checkout when building from a worktree)")
ap.add_argument("--archived", default=None, metavar="WHEN",
                help='the build is already archived in Xcode\'s Organizer (say when, e.g. "17 December 2026"): '
                     "the page then skips the archive steps and starts at the Organizer")
ap.add_argument("--shots", default=None, metavar="FOLDER",
                help="folder that holds screenshots/, screenshots-6.3/ and screenshots-6.5/ "
                     "(default: <repo>/Marketing)")
args = ap.parse_args()
build, out, repo = args.build, args.out, args.repo
shots_root = args.shots or f"{repo}/Marketing"
md = (ROOT / "APPSTORE.md").read_text()

def section(title_prefix):
    m = re.search(r"^## " + re.escape(title_prefix) + r".*?$", md, re.M)
    assert m, title_prefix
    rest = md[m.end():]
    nxt = re.search(r"^## ", rest, re.M)
    return rest[: nxt.start()] if nxt else rest

def first_block(text, after=None):
    if after:
        i = text.index(after)
        text = text[i:]
    m = re.search(r"```\n(.*?)\n```", text, re.S)
    assert m, after
    return m.group(1)

whats_new = first_block(section(f"What's New in {version} "))
proposal = section("PROPOSAL")
subtitle = first_block(proposal, "**Subtitle**")
keywords = first_block(proposal, "**Keywords**")
promo = first_block(proposal, "**Promotional Text**")
notes = first_block(section("App Review Information"), "**Notes**")
description = first_block(section("Description"))
assert len(description) <= 4000 and len(subtitle) <= 30 and len(keywords) <= 100 and len(promo) <= 170 and len(notes) <= 4000 and len(whats_new) <= 4000

fields = [
    ("0. Build to pick", f"On the {version} version page → Build → Add Build.", f"{version} ({build})"),
    ("1. Version number", "App Store Connect → the app → + Version or Platform → iOS.", version),
    ("2. What's New in This Version", f"{len(whats_new)} of 4,000 characters.", whats_new),
    ("2b. Description", f"{len(description)} of 4,000 characters. Replace the whole description: 1.5 changes one word in it (bookmarks, not borks).", description),
    ("3. Subtitle", f"{len(subtitle)} of 30 characters. On the App Information / version page.", subtitle),
    ("4. Keywords", f"{len(keywords)} of 100 characters.", keywords),
    ("5. App Review Information → Notes", f"{len(notes)} of 4,000 characters. The sign-in name is review@bookmarker.lol; the password is the one you set in Supabase.", notes),
    ("6. On approval day: Promotional Text", f"{len(promo)} of 170 characters. Paste this only once {version} is approved.", promo),
]
parts = []
steps_archive = [
    f"Open <code>borkmarkr.xcodeproj</code> in <b>Xcode</b> from an up-to-date <code>main</code> (Terminal: <code>cd {repo} &amp;&amp; git checkout main &amp;&amp; git pull &amp;&amp; xcodegen generate</code>). Check the target's General tab says Version <b>{version}</b>, Build <b>{build}</b>.",
    "At the top of the window, set the run destination to <b>Any iOS Device (arm64)</b>, then choose <b>Product → Archive</b>. When it finishes, the Organizer opens by itself. (If it doesn't: <b>Window → Organizer</b>.)",
]
steps_ready = [
    f"The build is already made: <b>{version} ({build})</b> was archived on this Mac on {args.archived}. Open <b>Xcode</b> (any project, or none) and choose <b>Window → Organizer</b>.",
]
steps_xcode = (steps_ready if args.archived else steps_archive) + [
    f"At the top of the Organizer window click <b>Archives</b>, and in the left column click <b>bookmarker</b>. Click the row that says <b>{version} ({build})</b>. Check the number in brackets: older builds are in the same list.",
    "Click the blue <b>Distribute App</b> button on the right.",
    "Choose <b>App Store Connect</b> (some Xcode versions call it <b>TestFlight &amp; App Store</b>), then click <b>Distribute</b>. Leave every option as it is.",
    "Wait a few minutes. Xcode signs the app and uploads it, and ends with a green tick and <b>Upload successful</b>. Click <b>Done</b>.",
    "Apple then processes the build. In 10 to 30 minutes you get an email saying the build has completed processing. Until then it will not appear in step 0 below.",
]
steps_asc = [
    "Go to <b>appstoreconnect.apple.com</b> → <b>Apps</b> → <b>bookmarker</b>.",
    f"In the left column, next to <b>iOS App</b>, click the blue <b>+</b>. Type <b>{version}</b> and click <b>Create</b>.",
    f"On the new {version} page, fill the fields from the boxes below (0 to 5 and 7). Most text is carried over from the live version; <b>What&#39;s New</b>, the <b>Description</b>, the review <b>Notes</b>, the build and the screenshots are what change. <b>Subtitle</b> and <b>Keywords</b> should already match boxes 3 and 4 (they went in with 1.4); paste them only if they differ. <b>Subtitle</b> is on a different page: left column → <b>App Information</b>.",
    "Under <b>App Review Information</b> check that <b>Sign-in required</b> is ticked with the review account's user name and password (carried over from 1.4), and replace the <b>Notes</b> with box 5.",
    "Under <b>Version Release</b> choose <b>Manually release this version</b>.",
    "Click <b>Save</b> (top right), then <b>Add for Review</b>, then <b>Submit for Review</b>.",
]
def ol(items): return "<ol>" + "".join(f"<li>{i}</li>" for i in items) + "</ol>"
parts.append(f'<section><h2>A. Upload the build from Xcode</h2>{ol(steps_xcode)}</section>')
parts.append(f'<section><h2>B. Create version {version} in App Store Connect</h2>{ol(steps_asc)}</section>')
for i, (title, hint, text) in enumerate(fields):
    parts.append(f'<section><h2>{html.escape(title)}</h2><small>{html.escape(hint)}</small>'
                 f'<pre id="f{i}">{html.escape(text)}</pre><button data-f="f{i}">Copy</button></section>')
shots = [  # (App Store Connect slot, display, pixels, folder, file suffix, need)
    ('iPhone with Dynamic Island (large display)', '6.9"', '1320 × 2868', 'screenshots', '', 'required'),
    ('iPhone with Dynamic Island (medium display)', '6.3"', '1206 × 2622', 'screenshots-6.3', '-6.3in', 'required'),
    ('iPhone with Face ID (large display)', '6.5"', '1284 × 2778', 'screenshots-6.5', '-6.5in', 'optional'),
]
names = ["01-library", "02-dial", "03-scoped", "04-import", "05-topic"]
slots = [
    f'<b>{slot}</b> ({need}): the {inch} set, {size}, from <code>{shots_root}/{folder}/</code>: '
    + ", ".join(f"{n}{suffix}.png" for n in names)
    for slot, inch, size, folder, suffix, need in shots
]
parts.append(f'<section><h2>7. Screenshots (three iPhone slots)</h2><small>On the {version} page, under Previews and Screenshots, '
             'click <b>View All Sizes in Media Manager</b>. Each slot below takes its own folder: delete the old ones, then drag in the five, in this order. '
             'The file names say the size (6.3in, 6.5in; the 6.9" files have none), so check the name matches the slot before you drop. '
             'All three are the neutral set (clay covers, no creators&#39; thumbnails). In Finder: Go → Go to Folder…, paste the folder path.</small>'
             f'{ol(slots)}</section>')
parts.append('<section><h2>8. Release</h2><small>Choose "Manually release this version", then Add for Review → Submit.</small></section>')
page = f"""<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>bookmarker {version} ({build}) for App Store Connect</title>
<style>body{{margin:0;background:#F6F3EE;color:#191510;font:16px/1.5 -apple-system,system-ui,sans-serif}}main{{max-width:760px;margin:0 auto;padding:32px 20px 80px}}h1{{font-size:28px;margin:0 0 4px}}p.sub{{color:#6E655A;margin:0 0 28px}}
section{{background:#fff;border:1px solid #EAE4DA;border-radius:18px;padding:18px 20px;margin:0 0 16px}}h2{{font-size:17px;margin:0 0 2px}}small{{display:block;color:#6E655A;font-size:13px;margin:0 0 10px}}
pre{{white-space:pre-wrap;word-break:break-word;background:#F6F3EE;border-radius:10px;padding:12px 14px;margin:0 0 10px;font:14px/1.5 ui-monospace,Menlo,monospace;max-height:260px;overflow:auto}}
button{{background:#FF5A2D;color:#fff;border:0;border-radius:999px;padding:9px 20px;font:600 15px -apple-system,system-ui,sans-serif;cursor:pointer}}button.ok{{background:#3F5237}}code{{font:13px ui-monospace,Menlo,monospace}}ol{{margin:8px 0 0;padding-left:22px}}li{{margin:0 0 8px}}</style></head>
<body><main><h1>bookmarker {version} (build {build})</h1><p class="sub">Press Copy, then paste into the matching field in App Store Connect.</p>
{chr(10).join(parts)}
</main><script>document.querySelectorAll('button[data-f]').forEach(b=>b.addEventListener('click',async()=>{{const t=document.getElementById(b.dataset.f).textContent;try{{await navigator.clipboard.writeText(t)}}catch(e){{const a=document.createElement('textarea');a.value=t;document.body.appendChild(a);a.select();document.execCommand('copy');a.remove()}}b.textContent='Copied';b.classList.add('ok');setTimeout(()=>{{b.textContent='Copy';b.classList.remove('ok')}},1400)}}));</script></body></html>
"""
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(page)
print("wrote", out, len(page), "bytes;", "subtitle", len(subtitle), "keywords", len(keywords), "promo", len(promo), "notes", len(notes), "whats new", len(whats_new))
