"""Exercise Bookmark Bay against a locally served docs directory using Playwright.

    python3 -m http.server 8794 --bind 127.0.0.1 -d docs
    python3 Scripts/test_bay_browser.py

Pass a preview directory as the first argument to save the tested views.
"""
import sys
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

URL = "http://127.0.0.1:8794/palace/"
VIEW = {"width": 1504, "height": 892}


def snapshot(page, name):
    if len(sys.argv) > 1:
        page.screenshot(path=Path(sys.argv[1]) / (name + ".png"))


def check(p, webgl=True):
    browser = p.chromium.launch(args=["--enable-unsafe-swiftshader"] if webgl else ["--disable-webgl"])
    page = browser.new_page(viewport=VIEW, reduced_motion="reduce")
    page.set_default_timeout(60_000)
    page.route("https://**/*", lambda r: r.abort())
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.on("console", lambda m: errors.append(m.text) if any(
        token in m.text for token in ("GL_INVALID", "NaN", "Shader Error", "context lost")) else None)
    page.goto(URL)
    one = page.locator
    expect(one("#viewport")).not_to_have_class("preparing", timeout=120_000)
    if webgl:
        one("#world").wait_for()
        one("#world-status").wait_for(state="hidden")
        expect(one("#orbit-labels .zone-label:visible")).to_have_count(8)
        snapshot(page, "home")
        one("#toggle-pins").click()
        snapshot(page, "quiet")
        # Hit the actual temple mesh through the unlabelled canvas.
        page.mouse.click(743, 501)
    else:
        expect(one("#world")).to_be_hidden()
        expect(one("#orbit")).to_be_hidden()
        one("#destinations .island").nth(2).click()

    expect(one("#expedition")).to_have_attribute("data-site", "temple")
    expect(one("dialog:visible")).to_have_count(0)
    if webgl:
        one("#landscape canvas").wait_for()
        snapshot(page, "dest")
        one("#place-camera .closer").click()
        expect(one("#place-camera .further")).to_be_enabled()
        one("#place-camera .recentre").click()

    readout = one("#readout h3")
    title = readout.text_content()
    one(".waypoint").nth(2).click()
    expect(readout).not_to_have_text(title)
    one(".shelf select").select_option(label="Up next")
    expect(one(".shelf select")).to_have_value("Up next")
    one("#relic").click()
    expect(one("#relic")).to_be_hidden()
    one(".scene-ranks").click()
    expect(one("#panel")).to_be_visible()
    expect(one("#panel")).to_contain_text("Fitness")
    if webgl:
        snapshot(page, "ranks")
    page.keyboard.press("Escape")
    expect(one("#panel")).to_be_hidden()
    page.set_viewport_size({"width": 390, "height": 844})
    expect(one(".waypoint:visible")).to_have_count(3)
    if webgl:
        snapshot(page, "dest-tall")
    page.keyboard.press("Escape")
    one("#expedition").wait_for(state="hidden")
    if webgl:
        one("#toggle-pins").click()
        expect(one("#orbit-labels .zone-label:visible")).to_have_count(8, timeout=40_000)
        snapshot(page, "390")
        page.set_viewport_size(VIEW)
        one("#center").click()
        one("#plus").click()
        expect(one("#minus")).to_be_enabled()
        one("#center").click()
        expect(one("#minus")).to_be_disabled()
        initial = one(".zone-label[data-zone=fitness]").bounding_box()
        page.mouse.move(360, 280)
        page.mouse.down()
        page.mouse.move(733, 350)
        page.mouse.up()
        page.evaluate("() => new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(()=>done())))")
        snapshot(page, "3d")
        assert initial != one(".zone-label[data-zone=fitness]").bounding_box()
        expect(one("#world")).to_be_visible()
        expect(one("#expedition")).to_be_hidden()
    else:
        one("#library").click()
        expect(one("#expedition")).to_have_attribute("data-site", "cave")
        one("#scene-tools input").fill("No-match-988431")
        expect(one(".no-saves")).to_be_visible()
    assert not errors, errors
    browser.close()
    print("Passed", "3D island" if webgl else "WebGL fallback")


if __name__ == "__main__":
    with sync_playwright() as playwright:
        check(playwright, False)
        check(playwright)
