/// Clean-ups a test registers as it goes, run last first by `run()`, which a
/// suite calls from its `deinit`. Swift Testing makes a suite instance for
/// each test and lets it go when the test ends, whether it passed, failed or
/// threw, so they run when XCTest ran `addTeardownBlock`'s blocks.
final class Teardown {
    private var blocks: [() -> Void] = []

    func add(_ block: @escaping () -> Void) {
        blocks.append(block)
    }

    func run() {
        while let block = blocks.popLast() {
            block()
        }
    }
}
