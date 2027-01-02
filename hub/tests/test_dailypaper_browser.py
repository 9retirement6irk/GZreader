#!/usr/bin/env python3
"""Exercise the manager's draft, household preview and save on a real, prefixed Hub with stand-in feeds."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
try:
    from playwright.sync_api import sync_playwright, expect
except ImportError:
    print("daily paper browser test: skipped (Playwright isn't installed)")
    sys.exit(0)

from test_hub import DailyPaperOnHub  # noqa: E402


def exercise(case, browser):
    hub = case.hub
    # The HTTP fixture normally only needs the first few bytes of a picture. Use a decodable one here.
    with open(os.path.join(os.path.dirname(__file__), "..", "gzhub", "static", "river.png"), "rb") as image:
        case.PNG = case.JPEG = image.read()
    case.RSS = case.RSS.replace("</channel>", "<item><title>New library</title><description>Books for all.</description>"
                                "<link>https://news.example.com/library</link><pubDate>{d}</pubDate></item></channel>")
    hub.ai.set_key("sk-test")
    hub.ai.save(dict(hub.ai.settings(), on=True))
    hub.paper.save(dict(hub.paper.settings(), feeds=case.FEEDS[:1], ahead=True, hour=6, per_feed=5, order="ai"))
    original = hub.paper.settings()
    base = "http://127.0.0.1:%s" % case.port
    url = base + hub.config.prefix + "/dailypaper"
    page = browser.new_page(viewport={"width": 1440, "height": 1000})
    page.context.add_cookies([{"name": "gzhub_session", "value": case.web.cookie, "url": base}])
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.on("console", lambda msg: errors.append(msg.text[:100]) if msg.type == "error" else None)
    page.set_default_timeout(4500)
    find = page.locator

    def shot(name):
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), name
        if "--shots" in sys.argv:
            page.evaluate("document.fonts.ready")
            page.screenshot(path=os.path.join(sys.argv[sys.argv.index("--shots") + 1], name + ".png"),
                            full_page=name not in ("Phone", "Preview") and not name.startswith("Mobile-"))

    page.goto(url)
    assert not errors, errors
    expect(find("#tabs")).to_be_visible()
    expect(find("#tabs button")).to_have_count(5)
    assert find("#panel-setup .card").last.locator(".hd").bounding_box()["height"] < 50
    shot("Desktop")
    assert not case.fetched
    find("select[name=hour]").select_option("8")
    find("[name=ahead]").uncheck()
    expect(find(".time")).to_have_attribute("inert", "")
    find(".number button").nth(1).click()
    find("#tab-sources").click()
    find(".group").first.click()
    expect(find("#source-count")).to_have_text("3")
    find(".group").first.click()
    find("[data-add=f]").click()
    find("dialog input").nth(0).fill("Town News")
    find("dialog input").nth(1).fill("Local")
    find("dialog input").nth(2).fill("local.example.com/rss")
    find("dialog button[type=submit]").click()
    expect(find("#source-count")).to_have_text("2")
    shot("Sources")

    find("#tab-stories").click()
    find("[name=ai_pick]").check()
    find("[name=order]").select_option("newest")
    lead = find(".keywords input").first
    lead.fill("Fair, Bridge, fair")
    lead.press("Enter")
    expect(find(".pill")).to_have_count(2)
    find(".pill").last.click()
    shot("Stories")
    find("#tab-editor").click()
    expect(find("#row-ai_good")).to_have_attribute("inert", "")
    find("[name=paper_model]").select_option("*")
    find("[name=paper_model_other]").fill("test-editor")
    find("[name=editor_notes]").fill("Prefer local news.")
    find("[name=summary_style]").select_option("plain")
    shot("AI-editor")
    find("#prompts summary").click()
    expect(find(".prompt").first).to_contain_text("Prefer local news.")
    expect(find(".prompt").first).to_contain_text("at most 6")
    find("#tab-sections").click()
    find("#ideas button").first.click()
    find("dialog button[type=submit]").click()
    shot("AI-sections")
    find("#preview").click()
    expect(find("dialog .reader")).to_contain_text("Fair on Saturday")
    expect(find("dialog .reader")).to_contain_text("Bridge opens")
    expect(find("dialog .reader img")).to_be_visible()
    shot("Preview")
    find("[data-action=next]").click()
    expect(find(".readerFoot")).to_contain_text("Page 2 of 2")
    page.keyboard.press("ArrowLeft")
    expect(find(".readerFoot")).to_contain_text("Page 1 of 2")
    assert hub.paper.settings() == original
    assert not hub.ai.settings()["paper_model"]
    assert not case.service.seen
    page.keyboard.press("Escape")
    find("#tab-stories").click()
    find(".keywords input").last.fill("bridge")
    find("#preview").click()
    expect(find("dialog .reader")).to_contain_text("Fair on Saturday")
    expect(find("dialog .reader")).not_to_contain_text("Bridge opens")
    page.keyboard.press("Escape")
    with page.expect_navigation():
        find("[form=settings]").click()
    expect(find("#panel-stories")).to_be_visible()
    saved = hub.paper.settings()
    assert saved["feeds"][1]["url"] == "https://local.example.com/rss"
    assert saved["hour"] == 8 and not saved["ahead"] and saved["per_feed"] == 6
    assert saved["ai_sections"][0]["name"] == "Horoscope"
    assert saved["lead_words"] == ["Fair"] and saved["leave_out"] == ["bridge"]
    assert saved["ai_good"] and saved["summary_style"] == "plain" and saved["ai_pick"]
    assert hub.ai.settings()["paper_model"] == "test-editor"

    page.set_viewport_size({"width": 390, "height": 844})
    page.goto(url)
    expect(find("#status")).to_have_text("All changes saved")
    shot("Phone")
    find(".crumb").click()
    expect(find(".subtabs")).to_be_visible()
    find(".crumb").click()
    find("[name=on]").uncheck()
    expect(find("#tab-sources")).to_be_disabled()
    expect(find("#local")).to_be_visible()
    find("[data-action=discard]").click()
    expect(find("[name=on]")).to_be_checked()
    find("#tab-sources").click()
    find("[aria-label='Remove Town News']").click()
    find("dialog button[type=submit]").click()
    expect(find("#source-count")).to_have_text("1")
    find("[data-action=discard]").click()
    expect(find("#source-count")).to_have_text("2")
    if "--shots" in sys.argv:
        expect(find("#toast")).to_be_hidden()
    for key in ("setup", "sources", "stories", "editor", "sections"):
        find("#tab-" + key).click()
        shot("Mobile-" + key)
    page.emulate_media(color_scheme="dark")
    for width in (320, 650, 851, 1081, 1280):
        page.set_viewport_size({"width": width, "height": 900})
        for key in ("setup", "sources", "stories", "editor", "sections"):
            find("#tab-" + key).click()
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), (width, key)
    find("#tab-setup").click()
    shot("Dark")
    assert saved == hub.paper.settings()
    assert not errors, errors


if __name__ == "__main__":
    case = DailyPaperOnHub()
    case.env = {"HUB_BASE_URL": "http://example.com/hub"}
    case.setUp()
    try:
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch()
            exercise(case, browser)
            browser.close()
        print("daily paper browser test: passed")
    finally:
        case.tearDown()
        case.doCleanups()
