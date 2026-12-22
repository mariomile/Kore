import Foundation
import MetricKit

/// Apple's own daily report on Kore (MetricKit), into the speed log: how long
/// launches and hangs took, the hitches of every scroll, how many crashes. Only
/// the numbers are read; the call stacks stay where they are. The system
/// sends one at most once a day, for the day before.
///
/// `MXMetricManager` and not the 27 SDK's `MetricManager`: Kore is still built
/// on the 26 SDK too (ci/generate.sh). macOS sends metrics from 26 on, and does not say which:
/// the recorder times launches and stalls on both by itself.
final class SystemReports: NSObject, MXMetricManagerSubscriber {
    static let shared = SystemReports()

    func start() { MXMetricManager.shared.add(self) }

    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            report(payload.applicationLaunchMetrics?.histogrammedTimeToFirstDraw, as: .systemLaunch, of: payload)
            report(payload.applicationResponsivenessMetrics?.histogrammedApplicationHangTime, as: .systemHang, of: payload)
            if let hitches = payload.animationMetrics?.scrollHitchTimeRatio {
                send(.systemScrollHitch, ms: hitches.value, count: 1, on: payload.timeStampEnd, version: payload.latestApplicationVersion)
            }
        }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                send(.systemCrash, ms: 0, count: 1, on: payload.timeStampEnd, version: crash.applicationVersion)
            }
        }
    }

    private func report(_ histogram: MXHistogram<UnitDuration>?, as action: SpeedAction, of payload: MXMetricPayload) {
        guard let histogram else { return }
        for case let bucket as MXHistogramBucket<UnitDuration> in histogram.bucketEnumerator {
            let middle = (bucket.bucketStart.converted(to: .milliseconds).value + bucket.bucketEnd.converted(to: .milliseconds).value) / 2
            send(action, ms: middle, count: bucket.bucketCount, on: payload.timeStampEnd, version: payload.latestApplicationVersion)
        }
    }

    private func send(_ action: SpeedAction, ms: Double, count: Int, on date: Date, version: String) {
        DispatchQueue.main.async { SpeedRecorder.shared.reported(action, ms: ms, count: count, on: date, version: version) }
    }
}
