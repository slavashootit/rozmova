import Foundation
import RozmovaCore

/// Writes design PNGs. Re-launches itself under an empty `ROZMOVA_HOME` so the author's
/// History is never on the path. Drops API keys from the child environment.
@main
enum RozmovaDesignShotsMain {
    static func main() {
        if ProcessInfo.processInfo.environment["ROZMOVA_HOME"] == nil {
            relaunchIsolated()
        }
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--demo" {
            let code: Int32 = MainActor.assumeIsolated {
                do { try DesignShots.writeDemo(); return 0 } catch { fputs("\(error)\n", stderr); return 1 }
            }
            exit(code)
        }
        guard let outFlag = args.firstIndex(of: "--out"), outFlag + 1 < args.count else {
            fputs("usage: RozmovaDesignShots --out <folder> [--only <name-fragment>]\n", stderr)
            exit(2)
        }
        let out = URL(fileURLWithPath: args[outFlag + 1], isDirectory: true)
        let only: String?
        if let flag = args.firstIndex(of: "--only"), flag + 1 < args.count {
            only = args[flag + 1]
        } else {
            only = nil
        }
        let code: Int32 = MainActor.assumeIsolated {
            do {
                let count = try DesignShots.writeAll(to: out, matching: only)
                print("wrote \(count)")
                return 0
            } catch {
                fputs("\(error)\n", stderr)
                return 1
            }
        }
        exit(code)
    }

    private static func relaunchIsolated() -> Never {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("rozmova-design-home-\(getpid())", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            proc.arguments = Array(CommandLine.arguments.dropFirst())
            var env = ProcessInfo.processInfo.environment
            env["ROZMOVA_HOME"] = root.path
            for key in ["ANTHROPIC_API_KEY", "OPENAI_API_KEY", "XAI_API_KEY", "GROQ_API_KEY"] {
                env.removeValue(forKey: key)
            }
            proc.environment = env
            try proc.run()
            proc.waitUntilExit()
            try? FileManager.default.removeItem(at: root)
            exit(proc.terminationStatus)
        } catch {
            fputs("\(error)\n", stderr)
            exit(1)
        }
    }
}
