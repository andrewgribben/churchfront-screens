import Foundation

/// Starts and stops recordings by the clock (the show's `recordSchedule`: Sunday 10:25 for 90 minutes).
///
/// Checked every few seconds. A run whose start has passed and whose stop hasn't starts once: an app opened
/// (or reopened after a crash) in the middle of one starts recording then. A recording already running when one
/// is due is left alone, and isn't stopped by the schedule either. The schedule stops only a recording it
/// started, so one the operator stopped and started again by hand runs until stopped. Only recording runs by
/// the clock; going live always needs a person (the top bar, the Record tab, a slide or a remote).
@MainActor
final class RecordingScheduler {
    static let shared = RecordingScheduler()

    private var timer: Timer?
    /// Runs already started (or found running), by schedule id and start time, so each starts once.
    private(set) var handled = Set<String>()

    func start() {
        guard timer == nil else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in MainActor.assumeIsolated { RecordingScheduler.shared.tick() } }
    }

    /// Stops looking at the clock (the self-tests drive `tick` themselves).
    func stop() { timer?.invalidate(); timer = nil }

    /// One look at the clock. `now` and `schedule` are for the self-tests.
    func tick(now: Date = Date(), schedule: [ScheduledRecording]? = nil) {
        let b = Broadcast.shared
        // Stop the one the schedule started when its time is up.
        if b.recording, b.recordingStarter == .schedule, let until = b.recordingStopsAt, now >= until {
            b.stopRecording()
            Live.shared.log("Scheduled recording stopped")
        }
        for s in schedule ?? Store.shared.show.recordSchedule where s.enabled {
            guard let run = s.occurrence(at: now) else { continue }
            let key = "\(s.id.uuidString)@\(Int(run.start.timeIntervalSince1970))"
            guard handled.insert(key).inserted else { continue }
            if b.recording {
                Live.shared.log("Scheduled recording (\(s.text)): already recording, left as it is")
                continue
            }
            do {
                try b.startRecording(ask: false, by: .schedule)
                b.recordingStopsAt = run.stop
                Live.shared.log("Scheduled recording started, until " + ClockModel.clock(run.stop))
            } catch {
                Live.shared.log("Scheduled recording didn't start: \(error.localizedDescription)")
            }
        }
    }

    /// The next scheduled start after `now`, and the schedule it belongs to.
    static func next(after now: Date = Date(), in schedule: [ScheduledRecording]) -> (Date, ScheduledRecording)? {
        schedule.filter(\.enabled).compactMap { s in s.nextStart(after: now).map { ($0, s) } }.min { $0.0 < $1.0 }
    }

    /// Forgets the runs handled, so the self-tests can run one again.
    func forget() { handled.removeAll() }
}
