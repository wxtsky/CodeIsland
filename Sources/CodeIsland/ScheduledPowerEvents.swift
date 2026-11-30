import Foundation

/// Reads `pmset -g sched` so Settings can say when a keep-awake assertion
/// cannot help: scheduled sleep and shutdown happen regardless of assertions.
enum ScheduledPowerEvents {
    static var readSchedule: () -> String? = {
        guard let data = ProcessRunner.run(path: "/usr/bin/pmset", args: ["-g", "sched"], timeout: 3),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    static var hasShutdownOrSleep: Bool {
        guard let text = readSchedule() else { return false }
        return text.split(whereSeparator: \.isNewline).contains { line in
            let lower = line.lowercased()
            return lower.contains("shutdown at") || lower.contains("sleep at")
        }
    }
}
