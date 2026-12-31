import Foundation

/// 真实 App 自动化压测配置（仅在显式传入 `--stress-test` 启动参数时激活）。
public struct StressTestConfig: Equatable, Sendable {
    public let historyRounds: Int
    public let editorRounds: Int
    public let pinCount: Int
    public let settleSeconds: Int

    public init(
        historyRounds: Int = 50,
        editorRounds: Int = 30,
        pinCount: Int = 12,
        settleSeconds: Int = 5
    ) {
        self.historyRounds = max(1, historyRounds)
        self.editorRounds = max(1, editorRounds)
        self.pinCount = max(1, pinCount)
        self.settleSeconds = max(1, settleSeconds)
    }

    public static func parse(arguments: [String]) -> StressTestConfig? {
        guard arguments.contains("--stress-test") else { return nil }
        var historyRounds = 50
        var editorRounds = 30
        var pinCount = 12
        var settleSeconds = 5

        for arg in arguments {
            if let value = intValue(arg, prefix: "--history-rounds=") {
                historyRounds = value
            } else if let value = intValue(arg, prefix: "--editor-rounds=") {
                editorRounds = value
            } else if let value = intValue(arg, prefix: "--pin-count=") {
                pinCount = value
            } else if let value = intValue(arg, prefix: "--settle-seconds=") {
                settleSeconds = value
            }
        }
        return StressTestConfig(
            historyRounds: historyRounds,
            editorRounds: editorRounds,
            pinCount: pinCount,
            settleSeconds: settleSeconds)
    }

    private static func intValue(_ arg: String, prefix: String) -> Int? {
        guard arg.hasPrefix(prefix) else { return nil }
        return Int(arg.dropFirst(prefix.count))
    }
}

/// 压测结束后内存回落判定：衡量静置后相对基线的残留增量，辅助识别泄漏。
public struct StressMemoryEvaluation: Equatable, Sendable {
    public let baselineMB: Double
    public let peakMB: Double
    public let finalMB: Double
    public let retainedDeltaMB: Double
    public let passed: Bool

    public static func evaluate(
        baselineMB: Double,
        peakMB: Double,
        finalMB: Double,
        maxRetainedDeltaMB: Double
    ) -> StressMemoryEvaluation {
        let delta = ((finalMB - baselineMB) * 100).rounded() / 100
        return StressMemoryEvaluation(
            baselineMB: baselineMB,
            peakMB: peakMB,
            finalMB: finalMB,
            retainedDeltaMB: delta,
            passed: delta <= maxRetainedDeltaMB)
    }
}
