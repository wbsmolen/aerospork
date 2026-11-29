@testable import AppBundle
import Carbon
import XCTest

/// `Key.carbonKeyCode` is a hand-copied table, and a wrong row registers a hotkey on another key with no error.
final class KeyTest: XCTestCase {
    func testLettersDigitsAndArrowsHaveTheirCarbonKeyCodes() {
        let expected: [Key: Int] = [
            .a: kVK_ANSI_A, .b: kVK_ANSI_B, .c: kVK_ANSI_C, .d: kVK_ANSI_D, .e: kVK_ANSI_E, .f: kVK_ANSI_F,
            .g: kVK_ANSI_G, .h: kVK_ANSI_H, .i: kVK_ANSI_I, .j: kVK_ANSI_J, .k: kVK_ANSI_K, .l: kVK_ANSI_L,
            .m: kVK_ANSI_M, .n: kVK_ANSI_N, .o: kVK_ANSI_O, .p: kVK_ANSI_P, .q: kVK_ANSI_Q, .r: kVK_ANSI_R,
            .s: kVK_ANSI_S, .t: kVK_ANSI_T, .u: kVK_ANSI_U, .v: kVK_ANSI_V, .w: kVK_ANSI_W, .x: kVK_ANSI_X,
            .y: kVK_ANSI_Y, .z: kVK_ANSI_Z,
            .zero: kVK_ANSI_0, .one: kVK_ANSI_1, .two: kVK_ANSI_2, .three: kVK_ANSI_3, .four: kVK_ANSI_4,
            .five: kVK_ANSI_5, .six: kVK_ANSI_6, .seven: kVK_ANSI_7, .eight: kVK_ANSI_8, .nine: kVK_ANSI_9,
            .leftArrow: kVK_LeftArrow, .rightArrow: kVK_RightArrow, .upArrow: kVK_UpArrow, .downArrow: kVK_DownArrow,
        ]
        for (key, code) in expected {
            assertEquals(key.carbonKeyCode, UInt32(code), additionalMsg: "\(key)")
        }
    }

    /// Catches a swapped or copied row anywhere in the table, not only in the keys above.
    func testNoTwoKeysShareAKeyCode() {
        let codes = Key.allCases.map(\.carbonKeyCode)
        assertEquals(Set(codes).count, codes.count)
    }

    /// A layout preset moves notations between physical keys. It stays a permutation of the bindable keys: every
    /// notation it reads is one a qwerty config can write, every key it targets is bindable, and no two notations
    /// land on one key, so the map inverts back to the notation it came from.
    func testEveryLayoutPresetIsAPermutationOfTheBindableKeys() {
        let bindable = keyNotationToKeyCode
        for preset in KeyMapping.Preset.allCases {
            let map = getKeysPreset(preset)
            assertEquals(Set(map.keys), Set(bindable.keys), additionalMsg: "\(preset) notations")
            assertEquals(Set(map.values), Set(bindable.values), additionalMsg: "\(preset) targets")
            let inverse = Dictionary(map.map { ($1, $0) }, uniquingKeysWith: { a, b in "\(a)|\(b)" })
            for (notation, key) in map {
                assertEquals(inverse[key], notation, additionalMsg: "\(preset): two notations on \(key)")
            }
        }
    }
}
