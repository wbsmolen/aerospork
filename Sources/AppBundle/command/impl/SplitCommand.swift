import AppKit
import Common

/// Why `split` cannot nest a window while flatten normalization is on, and what to do instead. The
/// run-time error and the config warning say the same thing.
let splitUnderFlattenAdvice =
    "'split' nests a window alone in a new container, and enable-normalization-flatten-containers removes such a container at once. Use 'join-with left|down|up|right' to nest it with a neighbour, or set enable-normalization-flatten-containers = false. On a workspace with one window, 'split' still sets the direction the next window opens in."

struct SplitCommand: Command {
    let args: SplitCmdArgs

    func run(_ env: CmdEnv, _ io: CmdIo) -> Bool {
        guard let target = args.resolveTargetOrReportError(env, io) else { return false }
        guard let window = target.windowOrNil else {
            return io.err(noWindowIsFocused)
        }
        guard let parent = window.parent else { return false }
        switch parent.cases {
            case .workspace:
                // Nothing to do for floating and macOS native fullscreen windows
                return io.err("Can't split floating windows")
            case .tilingContainer(let parent):
                let orientation: Orientation = switch args.arg.val {
                    case .vertical: .v
                    case .horizontal: .h
                    case .opposite: parent.orientation.opposite
                }
                if parent.children.count == 1 {
                    // Under flatten too. There a container with one child is a workspace's root, which
                    // normalization keeps, so an i3 user's first `split` on a lone window works.
                    parent.changeOrientation(orientation)
                } else if config.enableNormalizationFlattenContainers {
                    // The container it would make is flattened by the next refresh, so it would do nothing.
                    return io.err(splitUnderFlattenAdvice)
                } else {
                    let data = window.unbindFromParent()
                    let newParent = TilingContainer(
                        parent: parent,
                        adaptiveWeight: data.adaptiveWeight,
                        orientation,
                        .tiles,
                        index: data.index,
                    )
                    window.bind(to: newParent, adaptiveWeight: WEIGHT_AUTO, index: 0)
                }
                return true
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer:
                return io.err("Can't split macos fullscreen, minimized windows and windows of hidden apps. This behavior may change in the future")
            case .macosPopupWindowsContainer, .scratchpadContainer:
                return false // Impossible: neither resolves as a target
        }
    }
}
