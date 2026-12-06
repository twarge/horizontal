import Testing

/// `#require` for a value inside another `#require` or `#expect`, where the
/// macro can't be used again. A nil fails the test where it is called.
func unwrap<T>(
    _ value: T?,
    _ comment: Comment? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> T {
    try #require(value, comment, sourceLocation: sourceLocation)
}
