import SwiftUI

/// `@State`, without the macro.
///
/// From the macOS 27 SDK on, `@State` is a macro whose implementation (`SwiftUIMacros`) ships
/// with Xcode and not with the Command Line Tools, so `make run` on a Mac with only the
/// tools fails on every `@State`. The `State` type itself is still there — the app targets
/// macOS 14, which knows nothing else — and SwiftUI finds a `DynamicProperty` nested inside
/// another one, so wrapping it keeps the same storage and the same view updates.
///
/// Use it exactly like `@State`: `@ViewState private var isHovering = false`, `$isHovering`
/// for the binding. An optional with no initial value starts as `nil`, as it does there.
@propertyWrapper
struct ViewState<Value>: DynamicProperty {
    private var storage: SwiftUI.State<Value>

    init(wrappedValue: Value) {
        storage = SwiftUI.State(initialValue: wrappedValue)
    }

    init<Wrapped>() where Value == Wrapped? {
        self.init(wrappedValue: nil)
    }

    var wrappedValue: Value {
        get { storage.wrappedValue }
        nonmutating set { storage.wrappedValue = newValue }
    }

    var projectedValue: Binding<Value> {
        storage.projectedValue
    }
}
