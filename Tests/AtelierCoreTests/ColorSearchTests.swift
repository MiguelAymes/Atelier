import Testing
@testable import AtelierCore

@Test func colorSearchMatchesWithinAccuracyOnly() {
    let hexes = ["#FF2727", "#111111", "#47C595"]
    // The red swatch sits ~12 ΔE from pure red: inside the default
    // accuracy of 20, outside a strict accuracy of 5.
    #expect(ColorSearch.matches(hexes: hexes, query: "#FF0000", accuracy: 20))
    #expect(!ColorSearch.matches(hexes: hexes, query: "#FF0000", accuracy: 5))
    // No swatch is near this blue at the default accuracy.
    #expect(!ColorSearch.matches(hexes: hexes, query: "#2B76E7", accuracy: 20))
    #expect(ColorSearch.matches(hexes: hexes, query: "#2B76E7", accuracy: 40) == false)
    // Missing palettes never match a color query.
    #expect(!ColorSearch.matches(hexes: nil, query: "#FF0000"))
    #expect(!ColorSearch.matches(hexes: [], query: "#FF0000"))
    // Malformed queries match nothing instead of throwing.
    #expect(!ColorSearch.matches(hexes: hexes, query: "notahex"))
}

@Test func grayscaleDetectionRequiresAchromaticPalettes() {
    #expect(ColorSearch.isGrayscale(hexes: ["#111111", "#FFFFFF", "#9E9E9E"]))
    #expect(!ColorSearch.isGrayscale(hexes: ["#111111", "#FF2727"]))
    #expect(!ColorSearch.isGrayscale(hexes: nil))
    #expect(!ColorSearch.isGrayscale(hexes: []))
}
