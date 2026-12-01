import AppKit

if let i = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > i + 1 {
    Render.run(into: CommandLine.arguments[i + 1])
    exit(0)
}
LidRelayApp.main()
