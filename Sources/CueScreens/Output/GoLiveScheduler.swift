import Foundation
import Observation

/// Goes live by the clock (the show's `goLiveSchedule`: Sunday 10:25, until the operator ends it or for 90 minutes),
/// and ends that stream when its entry has an end.
///
/// An entry's macro runs at the go-live, just before the schedule starts the stream: only when the schedule is the
/// one going live (not when cancelled, skipped, or already live, and not on a retry). It does only what its steps
/// say, so the camera layer stays as it is unless the macro changes it.
///
/// A few minutes before each start (the schedule's `warningMinutes`, 2 unless changed) the operator window shows a
/// countdown with Cancel and Go live now; Cancel skips that one time only. At the start it goes live to the saved
/// destination, the same as Go live by hand, so the recording follows through "Record when streaming". When going
/// live can't work (no ffmpeg, no stream key, no destination) the warning says why and nothing is tried.
///
/// A stream already live at the start is left alone, and the schedule never ends it: only a stream this schedule
/// started ends at the end time, and one with no end runs until the operator ends it. A scheduled stream that fails shows STREAM FAILED and is tried again a few
/// times, then left failed. An occurrence first seen late (the app opened mid-service, or the schedule changed a
/// minute before) still gets the whole warning before it goes live, so nothing goes on air unannounced; one with no
/// end is still gone live up to `ScheduledGoLive.lateStart` minutes after its start.
@MainActor
@Observable
final class GoLiveScheduler {
    static let shared = GoLiveScheduler()

    /// The go-live being counted down to.
    struct Pending: Equatable {
        var key: String
        var entry: ScheduledGoLive
        var goLiveAt: Date
        var end: Date?          // nil: runs until the operator ends it
    }
    /// A go-live that was due but couldn't happen, and why; shown until dismissed or its time is over.
    struct Skipped: Equatable {
        var key: String
        var entry: ScheduledGoLive
        var at: Date
        var until: Date         // shown until then: its end, or the late-start window of one with no end
        var reason: String
    }
    /// The stream this schedule started (or is trying to), until it ends.
    struct Run: Equatable {
        var key: String
        var entry: ScheduledGoLive
        var end: Date?          // nil: runs until the operator ends it
        var attempts = 1
        var nextRetry: Date?
        var gaveUp = false
    }

    private(set) var pending: Pending?
    private(set) var skipped: Skipped?
    private(set) var run: Run?

    /// Starts after the first that fails: a stream that won't go live is tried this many more times, this far apart.
    static let retries = 3
    static let retryDelay: TimeInterval = 20
    /// A countdown that starts this late still goes live on time, rather than pushing the start back a few seconds.
    static let slack: TimeInterval = 15

    @ObservationIgnored private var timer: Timer?
    /// Occurrences already gone live, cancelled, skipped or found live, by schedule id and start time.
    @ObservationIgnored private(set) var handled = Set<String>()

    func start() {
        guard timer == nil else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { GoLiveScheduler.shared.tick() } }
    }

    /// Stops looking at the clock (the self-tests drive `tick` themselves).
    func stop() { timer?.invalidate(); timer = nil }

    static func key(_ s: ScheduledGoLive, _ start: Date) -> String { "\(s.id.uuidString)@\(Int(start.timeIntervalSince1970))" }

    /// One look at the clock. `now` and `schedule` are for the self-tests.
    func tick(now: Date = Date(), schedule given: GoLiveSchedule? = nil) {
        let schedule = given ?? Store.shared.show.goLiveSchedule
        followRun(now: now)
        if let s = skipped, now >= s.until { skipped = nil }

        let lead = TimeInterval(schedule.warningMinutes * 60)
        // The pending one goes when the schedule no longer has it (removed, turned off or moved).
        if let p = pending, !schedule.entries.contains(where: { $0.enabled && $0.id == p.entry.id && Self.sameTime($0, p.entry) }) {
            pending = nil
        }
        if pending == nil {
            for s in schedule.entries where s.enabled {
                let start: Date
                if let o = s.occurrence(at: now) { start = o.start }
                else if let n = s.nextStart(after: now), n.timeIntervalSince(now) <= lead { start = n }
                else { continue }
                let end = s.end(from: start), latest = start.addingTimeInterval(s.window)
                let key = Self.key(s, start)
                guard !handled.contains(key) else { continue }
                let fullWarning = now.addingTimeInterval(lead)
                let at = fullWarning.timeIntervalSince(start) <= Self.slack ? start : max(start, fullWarning)
                guard at < latest.addingTimeInterval(-60) else { handled.insert(key); continue }    // too late to be worth it
                pending = Pending(key: key, entry: s, goLiveAt: at, end: end)
                Live.shared.log("Going live by schedule at \(ClockModel.clock(at)) (\(s.text))")
                break
            }
        }
        if let p = pending, now >= p.goLiveAt { goLive(p, now: now) }
    }

    /// The scheduled stream: ends it at its time, tries a failed one again, and lets go of it once the operator
    /// takes over (ends it, dismisses its failure, or goes live by hand).
    private func followRun(now: Date) {
        guard var r = run else { return }
        let b = Broadcast.shared
        if b.streaming {
            guard b.streamStarter == .schedule else { run = nil; return }      // the operator's stream now
            if let end = r.end, now >= end {
                b.endStream()
                Live.shared.log("Scheduled stream ended (\(r.entry.text))")
                run = nil
            } else if r.nextRetry != nil {
                r.nextRetry = nil; run = r
            }
            return
        }
        guard b.streamFailure != nil else { run = nil; return }               // ended or dismissed by the operator
        if let end = r.end, now >= end {
            b.endStream()                                                     // clears the failure, stops the recording it started
            run = nil
            return
        }
        guard !r.gaveUp else { return }
        guard let retry = r.nextRetry else {
            if r.attempts > Self.retries {
                r.gaveUp = true
                Live.shared.log("Scheduled stream failed \(r.attempts) times; not trying again")
            } else {
                r.nextRetry = now.addingTimeInterval(Self.retryDelay)
            }
            run = r
            return
        }
        guard now >= retry else { return }
        r.attempts += 1
        r.nextRetry = nil
        run = r
        Live.shared.log("Trying the scheduled stream again (\(r.attempts - 1) of \(Self.retries))")
        launch(&r)
    }

    private func launch(_ r: inout Run) {
        let b = Broadcast.shared
        do {
            try b.startStreaming(by: .schedule)
            b.streamEndsAt = r.end
        } catch {
            b.noteStreamFailure(error.localizedDescription)
            Live.shared.log("Scheduled stream didn't start: \(error.localizedDescription)")
        }
        run = r
    }

    private func goLive(_ p: Pending, now: Date) {
        handled.insert(p.key)
        pending = nil
        let b = Broadcast.shared
        if b.streaming {
            Live.shared.log("Scheduled go-live (\(p.entry.text)): already live, left as it is")
            return
        }
        if let problem = b.goLiveProblem {
            skipped = Skipped(key: p.key, entry: p.entry, at: now, until: p.end ?? now.addingTimeInterval(p.entry.window), reason: problem)
            Live.shared.log("Scheduled go-live (\(p.entry.text)) skipped: \(problem)")
            return
        }
        if let id = p.entry.macroID {
            if Store.shared.show.macros.contains(where: { $0.id == id }) {
                Live.shared.perform(.macro(id), source: "Scheduled go-live")
            } else {
                Live.shared.log("Scheduled go-live (\(p.entry.text)): its macro no longer exists")
            }
        }
        var r = Run(key: p.key, entry: p.entry, end: p.end)
        launch(&r)
    }

    /// Cancel on the warning: skips this one time; the next week's goes ahead.
    func cancel() {
        guard let p = pending else { return }
        handled.insert(p.key)
        pending = nil
        Live.shared.log("Scheduled go-live at \(ClockModel.clock(p.goLiveAt)) cancelled by the operator")
    }

    /// Go live now on the warning: this time's go-live, early. It still ends at the scheduled end, if it has one.
    func goLiveNow(now: Date = Date()) {
        guard let p = pending else { return }
        goLive(p, now: now)
    }

    func dismissSkipped() { skipped = nil }

    /// Why the pending go-live won't work, if it wouldn't; nil while it would.
    var pendingProblem: String? { pending == nil ? nil : Broadcast.shared.goLiveProblem }

    static func sameTime(_ a: ScheduledGoLive, _ b: ScheduledGoLive) -> Bool {
        a.weekday == b.weekday && a.hour == b.hour && a.minute == b.minute && a.noEnd == b.noEnd && (a.noEnd || a.length == b.length)
            && a.macroID == b.macroID
    }

    /// The next go-live after `now`: the one counting down, or the earliest start not cancelled or already done.
    func next(after now: Date = Date(), in schedule: GoLiveSchedule? = nil) -> (Date, ScheduledGoLive)? {
        if let p = pending { return (p.goLiveAt, p.entry) }
        let entries = (schedule ?? Store.shared.show.goLiveSchedule).entries.filter(\.enabled)
        return entries.compactMap { s -> (Date, ScheduledGoLive)? in
            var from = now
            // A cancelled (or done) start passes to the week after.
            for _ in 0..<3 {
                guard let n = s.nextStart(after: from) else { return nil }
                if !handled.contains(Self.key(s, n)) { return (n, s) }
                from = n
            }
            return nil
        }.min { $0.0 < $1.0 }
    }

    /// Forgets everything, so the self-tests can run a time again.
    func forget() { handled.removeAll(); pending = nil; skipped = nil; run = nil }
}
