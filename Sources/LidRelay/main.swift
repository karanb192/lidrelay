import AppKit

// A helper that exits before reading its input must not take the app down with a broken-pipe signal.
signal(SIGPIPE, SIG_IGN)

if let i = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > i + 1 {
    MainActor.assumeIsolated { Render.run(into: CommandLine.arguments[i + 1]) }
    exit(0)
}
LidRelayApp.main()
