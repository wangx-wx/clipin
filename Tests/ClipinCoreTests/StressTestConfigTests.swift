import Foundation
import Testing
import ClipinCore

@Suite("StressTestConfig")
struct StressTestConfigTests {
    @Test("未传 --stress-test 参数时返回 nil")
    func disabledByDefault() {
        #expect(StressTestConfig.parse(arguments: ["/path/Clipin"]) == nil)
        #expect(StressTestConfig.parse(arguments: ["/path/Clipin", "--other"]) == nil)
    }

    @Test("传 --stress-test 返回默认压测强度")
    func defaultRounds() {
        let config = StressTestConfig.parse(arguments: ["/path/Clipin", "--stress-test"])
        #expect(config == StressTestConfig(
            historyRounds: 50,
            editorRounds: 30,
            pinCount: 12,
            settleSeconds: 5))
    }

    @Test("支持自定义轮数且对非法数值做下限钳制")
    func customRoundsAndClamping() {
        let config = StressTestConfig.parse(arguments: [
            "/path/Clipin",
            "--stress-test",
            "--history-rounds=10",
            "--editor-rounds=0",
            "--pin-count=-3",
            "--settle-seconds=2",
        ])
        #expect(config == StressTestConfig(
            historyRounds: 10,
            editorRounds: 1,
            pinCount: 1,
            settleSeconds: 2))
    }

    @Test("内存回落评估：增量在预算内通过，超标判定失败")
    func memoryRetentionEvaluation() {
        let ok = StressMemoryEvaluation.evaluate(
            baselineMB: 28.0, peakMB: 96.5, finalMB: 38.0, maxRetainedDeltaMB: 25.0)
        #expect(ok.retainedDeltaMB == 10.0)
        #expect(ok.passed)

        let leaked = StressMemoryEvaluation.evaluate(
            baselineMB: 28.0, peakMB: 140.0, finalMB: 72.0, maxRetainedDeltaMB: 25.0)
        #expect(leaked.retainedDeltaMB == 44.0)
        #expect(!leaked.passed)
    }
}
