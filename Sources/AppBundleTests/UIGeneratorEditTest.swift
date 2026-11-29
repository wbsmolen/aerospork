@testable import AppBundle
import Common
import XCTest

/// The Keys pane edits `mod` and `workspaces`. The list of generated bindings follows the controls
/// before anything is saved, a clash is named before the save refuses it, and a save writes the two
/// lines and nothing else.
@MainActor
final class UIGeneratorEditTest: XCTestCase {
    private static let base = """
        # the two lines
        mod = "alt" # double quotes, kept until edited
        workspaces = '1-3'
        accordion-padding = 30

        [keys]
        alt-enter = 'exec-and-forget open -na Ghostty'
        """

    private func loaded(_ text: String = base) -> ConfigurationViewModel {
        let vm = ConfigurationViewModel()
        vm.load(fromText: text)
        return vm
    }

    private func save(_ vm: ConfigurationViewModel, _ base: String = base) -> (refusal: String?, out: String) {
        let out = ConfigurationWriter.render(baseText: base, from: vm)
        return (ConfigurationWriter.refusal(rendered: out, base: base, from: vm), out)
    }

    private func generated(_ vm: ConfigurationViewModel) -> [String: String] {
        Dictionary(uniqueKeysWithValues: vm.displayBindings(mode: mainModeId).filter { $0.origin == .generated }.map { ($0.key, $0.command) })
    }

    func testLoadsTheTwoLinesAsWritten() {
        let vm = loaded()
        assertEquals(vm.settings.generator.mod, "alt")
        assertEquals(vm.settings.generator.workspaces.map(\.name), ["1-3"])
        assertEquals(generated(vm)["alt-3"], "workspace 3")
        assertEquals(vm.definedWorkspaces, ["1", "2", "3"])
        assertEquals(save(vm).out, Self.base)
    }

    func testTheModifierAndTheListApplyToThePreviewBeforeASave() {
        let vm = loaded()
        vm.settings.generator.mod = "ctrl-alt"
        vm.settings.generator.workspaces.append(.init(name: "web"))
        assertEquals(generated(vm)["ctrl-alt-w"], "workspace web")
        assertEquals(generated(vm)["ctrl-alt-shift-1"], "move-node-to-workspace 1")
        assertNil(generated(vm)["alt-1"])
        assertEquals(vm.definedWorkspaces, ["1", "2", "3", "web"])
        assertEquals(vm.generatorProblems, [])

        let (refusal, out) = save(vm)
        assertNil(refusal)
        XCTAssertTrue(out.contains("mod = 'ctrl-alt' # double quotes, kept until edited"), out)
        XCTAssertTrue(out.contains("workspaces = ['1-3', 'web']"), out)
        XCTAssertTrue(out.contains("# the two lines\n"), out)
        XCTAssertTrue(out.contains("alt-enter = 'exec-and-forget open -na Ghostty'"), out)
        assertEquals(parseErrors(out), [])
    }

    /// The clash the parser refuses is named in the pane first, with the way out, and a key of its own
    /// clears it.
    func testAClashIsNamedAndAKeyOfItsOwnClearsIt() {
        let vm = loaded()
        vm.settings.generator.workspaces = [.init(name: "dev"), .init(name: "docs")]
        assertEquals(vm.generatorProblems.count, 1)
        XCTAssertTrue(vm.generatorProblems[0].contains("“dev” and “docs”"), vm.generatorProblems[0])
        XCTAssertTrue(vm.generatorProblems[0].contains("key of its own"), vm.generatorProblems[0])
        XCTAssertNotNil(save(vm).refusal, "the parser refuses it too")

        vm.settings.generator.workspaces[1].key = "o"
        assertEquals(vm.generatorProblems, [])
        assertEquals(generated(vm)["alt-o"], "workspace docs")
        assertEquals(generated(vm)["alt-shift-o"], "move-node-to-workspace docs")
        let (refusal, out) = save(vm)
        assertNil(refusal)
        XCTAssertTrue(out.contains("workspaces = ['dev', { name = 'docs', key = 'o' }]"), out)
        assertEquals(loaded(out).settings.generator.workspaces, vm.settings.generator.workspaces)
    }

    func testAWorkspaceThatTakesADefaultKeyIsNamed() {
        let vm = loaded()
        vm.settings.generator.workspaces = [.init(name: "help")]
        assertEquals(vm.generatorProblems.count, 1)
        XCTAssertTrue(vm.generatorProblems[0].contains("focus left"), vm.generatorProblems[0])
    }

    func testANameTheParserRejectsIsNamed() {
        let vm = loaded()
        vm.settings.generator.workspaces = [.init(name: "next")]
        XCTAssertTrue(vm.generatorProblems.first?.contains("reserved") == true, "\(vm.generatorProblems)")
        vm.settings.generator.workspaces = [.init(name: "docs", key: "zz")]
        XCTAssertTrue(vm.generatorProblems.first?.contains("not a key") == true, "\(vm.generatorProblems)")
        XCTAssertNotNil(save(vm).refusal, "the parser refuses it too")
        vm.settings.generator.workspaces = [.init(name: "docs", key: "f1")]
        assertEquals(vm.generatorProblems, [])
        assertNil(save(vm).refusal)
    }

    /// Nothing is no `mod` line, which generates nothing, and the file keeps everything else.
    func testNothingRemovesTheModLine() {
        let vm = loaded()
        vm.settings.generator.mod = ""
        assertEquals(generated(vm), [:])
        let (refusal, out) = save(vm)
        assertNil(refusal)
        XCTAssertFalse(out.contains("mod ="), out)
        XCTAssertTrue(out.contains("workspaces = '1-3'"), out)
        assertEquals(parseErrors(out), [])
    }

    /// Blank rows are held back, like a blank command row, so adding one is not an edit.
    func testABlankRowIsNotAnEdit() {
        let vm = loaded()
        vm.settings.generator.workspaces.append(.init(name: " "))
        assertEquals(save(vm).out, Self.base)
    }

    /// A spelling a line edit can't change is refused when the edit touches it, and only then.
    func testAMultiLineListIsRefusedOnlyWhenEdited() {
        let base = "mod = 'alt'\nworkspaces = [\n    '1-3',\n    'web',\n]\naccordion-padding = 30\n"
        let vm = loaded(base)
        assertEquals(save(vm, base).out, base)
        vm.settings.general.accordionPadding = 12
        assertNil(save(vm, base).refusal)
        vm.settings.generator.workspaces.removeLast()
        XCTAssertNotNil(save(vm, base).refusal)
    }
}
