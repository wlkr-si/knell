import Foundation

@main
enum Benchmark {
    enum Failure: Error { case preparation, start, delivery }

    static func main() throws {
        print("Local left-click pairs only. No desktop clicks.")
        let samples = try (0..<7).map { _ in try unpaced() }.sorted()
        print(String(format: "Unpaced   7 × 50,000 pairs   median %.3f µs CPU/pair", samples[3]))
        try paced(at: 1000)
        try paced(at: UInt32(Unit.perSecond.maximum))
    }

    private static func cpu() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    }

    private static func unpaced() throws -> Double {
        let count: UInt64 = 50_000
        guard Output.prepare(button: .left, destination: .test) else { throw Failure.preparation }
        let start = cpu()
        for index in 1...count {
            if emitClick(index) != 0 { break }
        }
        let elapsed = cpu() - start
        guard Output.finish()?.received == count else { throw Failure.delivery }
        return Double(elapsed) / Double(count) / 1000
    }

    private static func paced(at target: UInt32) throws {
        let count = UInt64(target) * 3
        guard Output.prepare(button: .left, destination: .test) else { throw Failure.preparation }
        let start = cpu()
        guard knell_start(target, false, count, emitClick) else {
            _ = Output.finish()
            throw Failure.start
        }
        repeat {
            usleep(40_000)
        } while knell_poll().state == Outcome.running.rawValue
        let result = knell_stop()
        let elapsed = cpu() - start
        guard let receiver = Output.finish(), result.state == Outcome.complete.rawValue,
            result.clicks == count, receiver.received == count, let rate = receiver.rate
        else { throw Failure.delivery }
        let cost = Double(elapsed) / Double(count) / 1000
        print(
            String(
                format: "%u/s   %llu pairs   %.1f/s measured   %.3f µs CPU/pair", target, count, rate, cost)
        )
    }
}
