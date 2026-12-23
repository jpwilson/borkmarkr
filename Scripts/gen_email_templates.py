#!/usr/bin/env python3
"""Generate the Supabase Auth email templates from one shared layout.

    python3 Scripts/gen_email_templates.py            # writes supabase/templates/*.html
    python3 Scripts/gen_email_templates.py --preview  # also writes previews with sample values

Paste each file's contents as the BODY of the matching template in
Supabase → Authentication → Emails → Templates. Subjects are in SUBJECTS.
Images are served from bookmarker.lol, so they render in any mail client.
The welcome email is ours to send, not Supabase's: it is written to
supabase/functions/notify/welcome.ts, which the notify function imports.
No viewport meta on purpose: Supabase's mailer sends the body without
quoted-printable escaping, so "=de" in "width=device-width" arrives mangled.
"""
import json, sys, pathlib, re

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / "supabase" / "templates"
SITE = "https://bookmarker.lol"

FONT = "-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif"
MONO = "'SF Mono',SFMono-Regular,Menlo,Consolas,'Liberation Mono',monospace"

PAPER, INK, INK2, HAIR, CORAL, CORAL_TEXT = "#F6F3EE", "#191510", "#6E655A", "#EAE4DA", "#FF5A2D", "#C93A12"

def code_block(token="{{ .Token }}"):
    return f"""
              <tr><td style="padding:6px 0 22px 0;">
                <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0">
                  <tr><td align="center" style="background:{PAPER};border-radius:16px;padding:22px 12px;font:700 40px/1 {MONO};color:{INK};letter-spacing:10px;">{token}</td></tr>
                </table>
              </td></tr>"""

def button(label, href):
    return f"""
              <tr><td style="padding:6px 0 22px 0;">
                <table role="presentation" cellspacing="0" cellpadding="0" border="0">
                  <tr><td style="background:{INK};border-radius:14px;">
                    <a href="{href}" style="display:inline-block;padding:15px 24px;font:600 16px/1 {FONT};color:#ffffff;text-decoration:none;">{label}</a>
                  </td></tr>
                </table>
              </td></tr>"""

def screens(caption):
    imgs = "".join(
        f'<td style="padding:0 6px;"><img src="{SITE}/img/{n}.png" width="136" height="296" alt="{a}" style="display:block;width:136px;height:296px;border-radius:18px;border:1px solid {HAIR};" /></td>'
        for n, a in (("browse", "Browse by topic"), ("library", "Your library"), ("search", "Search everything you saved"))
    )
    return f"""
        <tr><td style="padding:28px 0 0 0;">
          <table role="presentation" cellspacing="0" cellpadding="0" border="0" align="center"><tr>{imgs}</tr></table>
          <p style="margin:14px 0 0 0;text-align:center;font:400 13px/1.5 {FONT};color:{INK2};">{caption}</p>
        </td></tr>"""

def step(n, title, text):
    return f"""
              <tr><td style="padding:0 0 16px 0;"><table role="presentation" cellspacing="0" cellpadding="0" border="0"><tr>
                <td valign="top" style="width:30px;"><div style="width:30px;height:30px;border-radius:15px;background:{CORAL};color:#ffffff;font:700 15px/30px {FONT};text-align:center;">{n}</div></td>
                <td style="padding-left:14px;font:400 16px/1.5 {FONT};color:{INK2};"><strong style="color:{INK};">{title}</strong><br>{text}</td>
              </tr></table></td></tr>"""

CODE_FOOTER = "You're getting this because this address was entered in the bookmarker app. If that wasn't you, nothing happens &mdash; just ignore it."

def layout(*, preheader, eyebrow, headline, sub, middle, note, screens_caption=None, footer=CODE_FOOTER):
    strip = screens(screens_caption) if screens_caption else ""
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="color-scheme" content="light">
<title>{headline}</title>
</head>
<body style="margin:0;padding:0;background:{PAPER};">
<div style="display:none;max-height:0;overflow:hidden;font-size:1px;line-height:1px;color:{PAPER};">{preheader}&nbsp;&zwnj;&nbsp;&zwnj;&nbsp;&zwnj;&nbsp;&zwnj;&nbsp;&zwnj;&nbsp;&zwnj;&nbsp;&zwnj;&nbsp;&zwnj;</div>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="background:{PAPER};">
  <tr>
    <td align="center" style="padding:36px 16px 44px 16px;">
      <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="max-width:480px;">

        <tr><td style="padding:0 4px 18px 4px;">
          <table role="presentation" cellspacing="0" cellpadding="0" border="0"><tr>
            <td style="width:44px;"><img src="{SITE}/img/mark-192.png" width="44" height="44" alt="" style="display:block;width:44px;height:44px;border-radius:12px;" /></td>
            <td style="padding-left:12px;font:700 19px/1 {FONT};color:{INK};letter-spacing:-0.02em;">bookmarker</td>
          </tr></table>
        </td></tr>

        <tr><td style="background:#ffffff;border:1px solid {HAIR};border-radius:24px;padding:34px 32px 30px 32px;">
          <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0">
            <tr><td style="padding:0 0 10px 0;font:700 12px/1 {FONT};color:{CORAL_TEXT};letter-spacing:0.12em;text-transform:uppercase;">{eyebrow}</td></tr>
            <tr><td style="padding:0 0 10px 0;font:800 30px/1.15 {FONT};color:{INK};letter-spacing:-0.025em;">{headline}</td></tr>
            <tr><td style="padding:0 0 22px 0;font:400 16px/1.55 {FONT};color:{INK2};">{sub}</td></tr>{middle}
            <tr><td style="font:400 13px/1.55 {FONT};color:{INK2};">{note}</td></tr>
          </table>
        </td></tr>
{strip}
        <tr><td style="padding:26px 8px 0 8px;font:400 12px/1.6 {FONT};color:#A39A8D;">
          <a href="{SITE}" style="color:#A39A8D;text-decoration:none;font-weight:600;">bookmarker.lol</a>
          &nbsp;&middot;&nbsp; <a href="{SITE}/privacy" style="color:#A39A8D;">Privacy</a><br>
          {footer}
        </td></tr>

      </table>
    </td>
  </tr>
</table>
</body>
</html>
"""

SUBJECTS = {
    "confirm-signup":   "Your bookmarker code",
    "magic-link":       "Your bookmarker code",
    "change-email":     "Confirm your new bookmarker email",
    "reauthentication": "Your bookmarker confirmation code",
    "reset-password":   "bookmarker has no passwords — here's what to do",
    "invite":           "You're invited to bookmarker",
}

TEMPLATES = {
    "confirm-signup": dict(
        preheader="Your sign-in code is {{ .Token }}",
        eyebrow="Welcome to the library",
        headline="Your code&rsquo;s here.",
        sub="Type it into the app and your borks get a home &mdash; one that survives lost phones, new phones and everything in between.",
        middle=code_block(),
        note="Good for an hour. Didn&rsquo;t ask for it? Ignore this email &mdash; nothing happens without the code.",
        screens_caption="Everything you save on Instagram, X, TikTok and YouTube. One library. Actually searchable.",
    ),
    "magic-link": dict(
        preheader="Your sign-in code is {{ .Token }}",
        eyebrow="Welcome back",
        headline="Your code&rsquo;s here.",
        sub="Your library is exactly where you left it. Type this in and you&rsquo;re back.",
        middle=code_block(),
        note="Good for an hour. Didn&rsquo;t ask for it? Ignore this email &mdash; nothing happens without the code.",
        screens_caption="Browse by topic, or by the app it came from. Find it again in seconds.",
    ),
    "change-email": dict(
        preheader="Your confirmation code is {{ .Token }}",
        eyebrow="Change of address",
        headline="Confirm your new email.",
        sub="You asked to move your bookmarker account to <strong style=\"color:#191510;\">{{ .NewEmail }}</strong>. Enter this code in the app to make it official.",
        middle=code_block(),
        note="If this wasn&rsquo;t you, don&rsquo;t enter the code &mdash; your account stays exactly as it is.",
    ),
    "reauthentication": dict(
        preheader="Your confirmation code is {{ .Token }}",
        eyebrow="Quick check",
        headline="Just making sure it&rsquo;s you.",
        sub="Enter this code in the app to confirm the change you&rsquo;re making.",
        middle=code_block(),
        note="Good for a few minutes. If you weren&rsquo;t changing anything, ignore this and nothing happens.",
    ),
    "reset-password": dict(
        preheader="bookmarker doesn't use passwords — here's how to get back in",
        eyebrow="About that password",
        headline="There isn&rsquo;t one.",
        sub="bookmarker never had passwords, so there&rsquo;s nothing to reset. Open the app, type your email, and we&rsquo;ll send you a fresh six-digit code. That&rsquo;s the whole login.",
        middle=button("Open bookmarker", f"{SITE}/app"),
        note="If you didn&rsquo;t request this, you can ignore it.",
    ),
    "invite": dict(
        preheader="Someone saved you a seat in bookmarker",
        eyebrow="You&rsquo;re invited",
        headline="Someone saved you a seat.",
        sub="You&rsquo;ve been invited to bookmarker &mdash; one library for everything you save on Instagram, X, TikTok and YouTube, filed automatically and actually searchable.",
        middle=button("Accept the invite", "{{ .ConfirmationURL }}"),
        note="The link is for you only and expires after a while. If you weren&rsquo;t expecting an invite, ignore this.",
        screens_caption="Save from any app. It files itself. Find it again.",
    ),
}

WELCOME_SUBJECT = "You're in. Save one thing today"
WELCOME_URL = SITE + "/?utm_source=email&utm_campaign=welcome"

def welcome_html():
    html = layout(
        preheader="Save one thing today. Find it tomorrow.",
        eyebrow="Welcome",
        headline="You&rsquo;re in. Save one thing.",
        sub="Hi, I&rsquo;m JP. I built bookmarker because I kept saving great posts and never finding them again. Here&rsquo;s the quickest way to see if it helps you:",
        middle=step(1, "Pick one post you&rsquo;d hate to lose", "A recipe, a workout, a thread. Anything.")
             + step(2, "Save it to bookmarker", "On iPhone, tap Share, then bookmarker. On the web, paste the link.")
             + step(3, "Search for it tomorrow", "It&rsquo;s filed by topic, so you can find it without scrolling.")
             + button("Open bookmarker", WELCOME_URL.replace("&", "&amp;")),
        note=f'<span style="font-size:15px;color:{INK};">What were you hoping bookmarker would do for you? Just reply. I read every answer.<br><br>JP</span>',
        screens_caption="Browse by topic. See it all. Search everything.",
        footer="You&rsquo;re getting this because you made a bookmarker account. It&rsquo;s the only welcome email we send. Don&rsquo;t want to hear from us again? Reply &ldquo;stop&rdquo;.",
    )
    # The screenshot strip is 444 px wide, wider than a phone: let it shrink.
    for a, b in (('width="136" height="296"', 'width="136"'),
                 ("width:136px;height:296px;", "width:100%;max-width:136px;height:auto;"),
                 ('<td style="padding:0 6px;">', '<td width="33%" align="center" style="padding:0 5px;">')):
        assert html.count(a) == 3, a
        html = html.replace(a, b)
    return html

WELCOME_TEXT = f"""Hi, I'm JP. I built bookmarker because I kept saving great posts and never finding them again. Here's the quickest way to see if it helps you:

1. Pick one post you'd hate to lose. A recipe, a workout, a thread. Anything.
2. Save it to bookmarker. On iPhone, tap Share, then bookmarker. On the web, paste the link.
3. Search for it tomorrow. It's filed by topic, so you can find it without scrolling.

Open bookmarker: {WELCOME_URL}

What were you hoping bookmarker would do for you? Just reply. I read every answer.

JP

You're getting this because you made a bookmarker account. It's the only welcome email we send. Don't want to hear from us again? Reply "stop".
"""

def write_welcome():
    out = ROOT / "supabase" / "functions" / "notify" / "welcome.ts"
    body = "// Generated by Scripts/gen_email_templates.py. Edit the copy there, not here.\n"
    for name, value in (("WELCOME_SUBJECT", WELCOME_SUBJECT), ("WELCOME_TEXT", WELCOME_TEXT), ("WELCOME_HTML", welcome_html())):
        body += f"export const {name} = {json.dumps(value, ensure_ascii=False)};\n"
    out.write_text(body)

SAMPLE = {"{{ .Token }}": "482913", "{{ .NewEmail }}": "you@example.com", "{{ .ConfirmationURL }}": SITE, "{{ .Email }}": "old@example.com", "{{ .SiteURL }}": SITE}

def main():
    OUT.mkdir(parents=True, exist_ok=True)
    preview = "--preview" in sys.argv
    pdir = pathlib.Path(sys.argv[sys.argv.index("--preview") + 1]) if preview and len(sys.argv) > sys.argv.index("--preview") + 1 else OUT / "_preview"
    if preview: pdir.mkdir(parents=True, exist_ok=True)
    for name, spec in TEMPLATES.items():
        html = layout(**spec)
        (OUT / f"{name}.html").write_text(html)
        if preview:
            p = html
            for k, v in SAMPLE.items(): p = p.replace(k, v)
            (pdir / f"{name}.html").write_text(p)
        print(f"{name:18s} {len(html):6d} bytes  subject: {SUBJECTS[name]}")
    write_welcome()
    if preview: (pdir / "welcome.html").write_text(welcome_html())
    print(f"{'welcome':18s} written to supabase/functions/notify/welcome.ts")

if __name__ == "__main__":
    main()
