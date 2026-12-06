import Foundation
import Testing
@testable import HorizontalNative

/// Every bucket batch is named and listed, so the scene verifier, which walks
/// `batchKeyPaths` and names what differs from `namedBatches`, misses none.
@Suite struct BoardMetalElementBucketsTests {
    @Test func testEveryBatchIsListedAndNamed() {
        #expect(BoardMetalElementBuckets.batchKeyPaths.count == BoardMetalElementBuckets().namedBatches().count)
    }
}
