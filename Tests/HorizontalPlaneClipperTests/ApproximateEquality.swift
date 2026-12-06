import Testing

/// What `XCTAssertEqual(_:_:accuracy:)` checked: `actual` is within
/// `accuracy` of `expected`. A failure gives both values and the difference.
func expectEqual<T: FloatingPoint>(
    _ actual: T,
    _ expected: T,
    accuracy: T,
    _ comment: Comment? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let difference = abs(actual - expected)
    #expect(
        difference <= accuracy,
        "\(actual) is not within \(accuracy) of \(expected)\(comment.map { ": \($0.rawValue)" } ?? "")",
        sourceLocation: sourceLocation
    )
}

/// What `XCTAssertNotEqual(_:_:accuracy:)` checked: `actual` is further than
/// `accuracy` from `expected`.
func expectNotEqual<T: FloatingPoint>(
    _ actual: T,
    _ expected: T,
    accuracy: T,
    _ comment: Comment? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let difference = abs(actual - expected)
    #expect(
        difference > accuracy,
        "\(actual) is within \(accuracy) of \(expected)\(comment.map { ": \($0.rawValue)" } ?? "")",
        sourceLocation: sourceLocation
    )
}
