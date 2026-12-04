import XCTest
@testable import PixelDuet

#if os(macOS)
final class ReleaseDiscoveryTests: XCTestCase {
    func testSemanticVersionPrecedence() {
        let ordered = [
            "0.1.9", "0.1.10", "0.2.0-alpha", "0.2.0-alpha.1", "0.2.0-alpha.beta",
            "0.2.0-beta", "0.2.0-beta.2", "0.2.0-beta.11", "0.2.0-rc.1", "0.2.0", "0.10.0",
            "0.9999999999999999999999999999999999999.0"
        ]
        let versions = ordered.compactMap(PixelDuetVersion.init)
        XCTAssertEqual(versions.count, ordered.count)
        XCTAssertEqual(versions.reversed().sorted(), versions)
        XCTAssertEqual(PixelDuetVersion("0.2.0+one"), PixelDuetVersion("0.2.0+two"))
        XCTAssertEqual(PixelDuetVersion("0.2.0"), PixelDuetVersion("0.2.0+000"))
    }

    func testRejectMalformedVersionAndUnsafePath() {
        for invalid in [
            "", "1", "v0.1.3", "01.1.1", "1.01.1", "1.1.01", "1.0.0-alpha.01", "1.0.0-",
            "1.2.3\n", "1.2.3/extra", "1.2.3%2Fexploit", "1.2.3?x", "1.2.3#x",
            "1.2.3-🟣", "1.2.3+with space", String(repeating: "9", count: 129) + ".0.0"
        ] {
            XCTAssertNil(PixelDuetVersion(invalid))
        }
    }

    func testReleaseSelectionIsNotBasedOnLatestFlagOrServerOrder() {
        let body = """
        [
          {"tag_name":"v0.1.8","draft":true,"assets":[{"name":"Pixel-Duet-macOS.zip","state":"uploaded"}]},
          {"tag_name":"v0.1.3","draft":false,"prerelease":true,"assets":[{"name":"Pixel-Duet-macOS.zip","state":"uploaded"}]},
          {"tag_name":"v0.1.0","draft":false,"assets":[{"name":"Pixel-Duet-macOS.zip","state":"uploaded"}]},
          {"tag_name":"v0.1.99-tag%2f..","draft":false,"assets":[{"name":"Pixel-Duet-macOS.zip","state":"uploaded"}]},
          {"tag_name":"v0.1.100","draft":false,"assets":[{"name":"Pixel-Duet-macOS.zip","state":"new"}]},
          {"tag_name":"v0.1.200","draft":false,"assets":[{"name":"Pixel-Duet-macOS.zip.sha256","state":"uploaded"}]},
          {"tag_name":"v0.1.10-rc.2","draft":false,"prerelease":true,"html_url":"https://example.invalid",
           "assets":[{"name":"Pixel-Duet-macOS.zip","state":"uploaded","browser_download_url":"https://example.invalid"}]}
        ]
        """
        let installed = PixelDuetVersion("0.1.2")!
        let release = try! PixelDuetRelease.newest(in: Data(body.utf8), after: installed)
        XCTAssertEqual(release?.version.display, "0.1.10-rc.2")
        XCTAssertEqual(release?.page.absoluteString, "https://github.com/sundaysebasidian-byte/PixelDuet/releases/tag/v0.1.10-rc.2")
        XCTAssertNil(try! PixelDuetRelease.newest(in: Data(body.utf8), after: PixelDuetVersion("0.1.10")!))
        XCTAssertNil(try! PixelDuetRelease.newest(in: Data(body.utf8), after: PixelDuetVersion("0.1.10-rc.2+local")!))
    }

    func testMalformedRowsAndAssetsDoNotHideValidPublishedRelease() {
        let body = """
        [
          null,
          {"tag_name":"v0.1.8","assets":[{"name":"Pixel-Duet-macOS.zip","state":"uploaded"}]},
          {"tag_name":false,"draft":false,"assets":24},
          {"tag_name":"v0.1.7","draft":false,"assets":[{"name":"Pixel-Duet-macOS.zip"}]},
          {"tag_name":"v0.1.4","draft":false,"assets":[null,"ignored",{"name":"Pixel-Duet-macOS.zip","state":"uploaded"}]}
        ]
        """
        let release = try! PixelDuetRelease.newest(in: Data(body.utf8), after: PixelDuetVersion("0.1.0")!)
        XCTAssertEqual(release?.version.display, "0.1.4")
    }

    func testRequestTargetsOnlyPublicOfficialReleaseMetadata() {
        let request = PixelDuetRelease.request
        XCTAssertEqual(request.url?.absoluteString, "https://api.github.com/repos/sundaysebasidian-byte/PixelDuet/releases?per_page=12")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.httpBody)
        XCTAssertNil(try? PixelDuetRelease.newest(in: Data("not JSON".utf8), after: PixelDuetVersion("0.1.2")!))
    }
}
#endif
