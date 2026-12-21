import ChefEngineKit
import Dispatch

// The agent loop as a process of its own, driven over stdin/stdout by the desktop app (see docs/WINDOWS.md).
MainActor.assumeIsolated {
    let host = StdioHost()
    host.run(Engine(host: host))
}
dispatchMain()
