import Testing

/// These tests share AppKit's application, layout passes, and SwiftUI
/// transactions. Running hosted windows concurrently can cancel another
/// test's animation or hide its final geometry callbacks.
@Suite(.serialized)
struct AtelierInteractionTests {}
