import SwiftUI

/// A model object a view makes once and keeps for as long as the view is
/// there, as `@StateObject` kept an `ObservableObject`.
///
/// `@State private var model = Model()` makes a `Model` every time the
/// view's value is made, and lets go of all but the first: too much for a
/// model that starts listening, reads the defaults or allocates its caches
/// when it is made. Here only the one the view keeps is ever made, the
/// first time it is asked for.
@MainActor
@propertyWrapper
struct HorizontalOwnedObject<Object: AnyObject>: DynamicProperty {
    @MainActor
    private final class Box {
        private let make: @MainActor () -> Object
        private(set) lazy var object = make()

        init(make: @escaping @MainActor () -> Object) {
            self.make = make
        }
    }

    @State private var box: Box

    init(wrappedValue make: @autoclosure @escaping @MainActor () -> Object) {
        _box = State(initialValue: Box(make: make))
    }

    var wrappedValue: Object {
        box.object
    }
}
