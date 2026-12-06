import Foundation
import Testing
@testable import HorizontalNative

/// A datasheet link reads as its site, "murata.com/…", so it fits on one
/// line; it opens the whole address.
@Suite struct HorizontalDatasheetLinkTests {
    private func short(_ value: String) -> String? {
        HorizontalDatasheetLink.url(value).map(HorizontalDatasheetLink.shortText)
    }

    @Test func testALongAddressReadsAsItsSite() {
        #expect(short("https://www.murata.com/en-us/api/pdfdownloadapi?cate=luCeramicCapacitorsSMD&partno=GRM155R71C104KA88%23") == "murata.com/…")
        #expect(short("https://product.tdk.com/system/files/dam/doc/product/emc/emc/beads/catalog/beads_commercial_signal_mmz1005_en.pdf")
                == "product.tdk.com/…", "only www. goes")
        #expect(short("http://www.ti.com/?q=opa328") == "ti.com/…", "a query goes further too")
    }

    @Test func testAFrontPageReadsWithoutAnEllipsis() {
        #expect(short("https://www.yageo.com") == "yageo.com")
        #expect(short("https://www.yageo.com/") == "yageo.com")
    }

    @Test func testABareAddressIsTakenAsHTTPS() {
        let url = HorizontalDatasheetLink.url(" www.ti.com/lit/ds/symlink/opa328.pdf ")
        #expect(url?.absoluteString == "https://www.ti.com/lit/ds/symlink/opa328.pdf")
        #expect(short("www.ti.com/lit/ds/symlink/opa328.pdf") == "ti.com/…")
        #expect(HorizontalDatasheetLink.url("see the binder") == nil)
    }
}
