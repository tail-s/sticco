import AppKit
import XCTest
@testable import Sticco

final class CollapseFrameTests: XCTestCase {
    private let expanded = CGRect(x: 100, y: 200, width: 300, height: 300)

    func testCollapsingKeepsTheTopEdgeAndWidth() {
        let collapsed = StickyFrames.collapsed(expanded, height: 90)
        XCTAssertEqual(collapsed, CGRect(x: 100, y: 410, width: 300, height: 90))
        XCTAssertEqual(collapsed.maxY, expanded.maxY)
    }

    func testExpandingRestoresTheHeightBelowTheSameTopEdge() {
        let collapsed = StickyFrames.collapsed(expanded, height: 90)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        XCTAssertEqual(StickyFrames.expanded(collapsed, height: 300, visible: visible), expanded)
    }

    func testExpandingNearTheBottomOfTheScreenMovesUpOnlyAsFarAsNeeded() {
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 850)
        // Collapsed with its top 130pt up the screen: expanded downwards it would end below the Dock.
        let collapsed = CGRect(x: 100, y: 60, width: 300, height: 90)
        XCTAssertEqual(StickyFrames.expanded(collapsed, height: 300, visible: visible), CGRect(x: 100, y: 25, width: 300, height: 300))
        // Taller than the screen, its top stays on screen.
        let short = CGRect(x: 0, y: 25, width: 1440, height: 200)
        XCTAssertEqual(StickyFrames.expanded(collapsed, height: 300, visible: short).maxY, short.maxY)
    }

    func testWhatACollapsedStickySavesIsTheExpandedFrameUnderItsTopEdge() {
        // Moved and made wider while collapsed: the saved frame follows, with the expanded height.
        let window = CGRect(x: 50, y: 600, width: 350, height: 90)
        let saved = StickyFrames.expanded(window, height: 300)
        XCTAssertEqual(saved, CGRect(x: 50, y: 390, width: 350, height: 300))
        // After a relaunch it opens collapsed at the same place.
        XCTAssertEqual(StickyFrames.collapsed(saved, height: 90), window)
    }

    func testTheEstimateGrowsWithTheTextAndTheShadowInset() {
        let base = StickyFrames.estimatedCollapsedHeight(titleSize: 17, bottomInset: 0)
        XCTAssertGreaterThan(base, 26)
        XCTAssertGreaterThan(StickyFrames.estimatedCollapsedHeight(titleSize: 17 * 1.5, bottomInset: 0), base)
        XCTAssertEqual(StickyFrames.estimatedCollapsedHeight(titleSize: 17, bottomInset: 5), base + 5)
    }
}

final class OpacityTests: XCTestCase {
    func testStepsReadAsPercentagesInEveryLanguage() {
        for language in AppLanguage.allCases {
            XCTAssertEqual(Note.opacities.map { NoteOpacity.label($0, locale: language.locale) }, ["100%", "90%", "75%", "60%"], language.rawValue)
        }
    }
}

final class LinkTextTests: XCTestCase {
    private func links(_ text: String) -> [String] { LinkText.links(in: text).map { String(text[$0.range]) } }
    private func urls(_ text: String) -> [String] { LinkText.links(in: text).map(\.url.absoluteString) }

    func testFindsWebAndEmailAddresses() {
        let text = "See https://example.com/docs, www.apple.com and http://a.b/c?q=1 or mail me@example.com."
        XCTAssertEqual(links(text), ["https://example.com/docs", "www.apple.com", "http://a.b/c?q=1", "me@example.com"])
        let found = urls(text)
        XCTAssertEqual(found.count, 4)
        guard found.count == 4 else { return }
        XCTAssertEqual(found[0], "https://example.com/docs")
        // The system picks the scheme for a "www." address (https on recent macOS).
        XCTAssertTrue(["http://www.apple.com", "https://www.apple.com"].contains(found[1]), found[1])
        XCTAssertEqual(Array(found[2...]), ["http://a.b/c?q=1", "mailto:me@example.com"])
        XCTAssertEqual(links("HTTPS://EXAMPLE.COM"), ["HTTPS://EXAMPLE.COM"])
    }

    func testAddressesWrittenWithTheirSchemeNeedNoDot() {
        XCTAssertEqual(links("http://localhost:3000"), ["http://localhost:3000"])
        XCTAssertEqual(urls("http://localhost:3000"), ["http://localhost:3000"])
        XCTAssertEqual(links("see https://intranet/wiki"), ["https://intranet/wiki"])
    }

    func testKoreanJapaneseOrChineseRightAfterAnAddressIsNotPartOfIt() {
        XCTAssertEqual(links("https://naver.com에서 다운로드"), ["https://naver.com"])
        XCTAssertEqual(urls("https://naver.com에서 다운로드"), ["https://naver.com"])
        XCTAssertEqual(links("https://naver.com,에서"), ["https://naver.com"])
        XCTAssertEqual(links("https://www.example.com에"), ["https://www.example.com"])
        XCTAssertEqual(urls("http://example.com을 열어"), ["http://example.com"])
        XCTAssertEqual(links("https://example.com/회의 확인"), ["https://example.com/회의"], "Hangul in the path stays")
        XCTAssertEqual(links("https://example.comで確認"), ["https://example.com"])
        XCTAssertEqual(urls("https://example.comで確認"), ["https://example.com"])
        XCTAssertEqual(links("https://example.com中文"), ["https://example.com"])
        XCTAssertEqual(links("https://example.com。次"), ["https://example.com"])
    }

    func testLeavesPlainWordsAlone() {
        XCTAssertEqual(links("notes.md is not a link"), [])
        XCTAssertEqual(links("version 1.2.3, e.g. this"), [])
        XCTAssertEqual(links("Buy milk"), [])
        XCTAssertEqual(links("ftp://example.com/file"), [], "only web and email addresses")
        XCTAssertEqual(links(""), [])
    }

    func testKeepsTheCharactersAndMarksOnlyTheLinks() {
        for text in ["Plain", "회의록 https://example.com/회의 확인", "[x] done www.apple.com", "a@b.co and https://x.io"] {
            XCTAssertEqual(String(LinkText.attributed(text).characters), text)
        }
        let attributed = LinkText.attributed("Go to https://example.com now")
        let linked = attributed.runs.filter { $0.link != nil }
        XCTAssertEqual(linked.count, 1)
        guard let run = linked.first else { return }
        XCTAssertEqual(String(attributed[run.range].characters), "https://example.com")
        XCTAssertEqual(run.link, URL(string: "https://example.com"))
        XCTAssertEqual(run.underlineStyle, .single)
        XCTAssertTrue(attributed.runs.filter { $0.link == nil }.allSatisfy { $0.underlineStyle == nil })
    }

    func testAClickThatOpenedALinkDoesNotStartEditing() {
        XCTAssertTrue(LinkClick.openedLink(at: 100.02, click: 100))
        XCTAssertTrue(LinkClick.openedLink(at: 99.9, click: 100), "the tap ran a moment after its event")
        XCTAssertFalse(LinkClick.openedLink(at: 99, click: 100), "a link opened by an earlier click")
        XCTAssertFalse(LinkClick.openedLink(at: -.infinity, click: 100))
    }
}

final class FirstClickTests: XCTestCase {
    func testOnlyTheClickThatBringsSticcoForwardIsHeldBack() {
        // Another app is active.
        XCTAssertTrue(FirstClick.bringsAppForward(appActive: false, activatedAt: -.infinity, click: 100))
        // Sticco became active because of this click, before the window saw it.
        XCTAssertTrue(FirstClick.bringsAppForward(appActive: true, activatedAt: 100.01, click: 100))
        // Sticco was already active: an ordinary click.
        XCTAssertFalse(FirstClick.bringsAppForward(appActive: true, activatedAt: 40, click: 100))
    }
}
