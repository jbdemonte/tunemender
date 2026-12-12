#if DEBUG
import AppKit
import Foundation

/// What `classic.perf` measures (tasks/084 B4, DEBUG builds): the three Classic views' counters
/// over a measured time, the app's CPU time and physical memory, and the preparations' events from
/// the probe.
///
/// The start of the views' stats and their stop are each done in one synchronous run of the main
/// actor, with no suspension between them; only the sampling of the memory in between awaits, so
/// the measurement never blocks a frame for longer than a clock read. Nothing is counted outside a
/// measurement: `ClassicHDStats` costs nothing while it does not run.
@MainActor
enum ClassicHDMeasure {

    /// One view's numbers, read in the run that stopped it.
    private struct Numbers {
        let name: String
        let refreshes: Int
        let states: Int
        let drawings: Int
        let unchanged: Int
        let partial: Int
        let full: Int
        let reasons: String
        let pixels: Int
        let share: String
        let tiles: Int
        let pictures: Int
        let patches: Int
        let layerBytesPerSecond: String
        let patchBytesPerSecond: String
        let rowsBytes: Int
        let allocations: Int
        let p50: String
        let p95: String
        let max: String
        let wakeupsPerSecond: String
    }

    /// Measures while the app runs normally: the counters of each window showing a Classic view
    /// start together, the memory is sampled every 100 ms until `seconds` are over, then the
    /// counters stop and every number is printed. The peak memory keeps the largest sample, the
    /// start itself included; a shorter peak between two samples is not seen.
    ///
    /// The counters belong to the windows (`FlyingPlayerController.classicStats`), not to the
    /// views: a view made again during the measurement (a skin, size or form change) counts in the
    /// same place, and the measurement keeps neither a view nor the controller alive. One
    /// measurement at a time: `start` puts the counters back to zero.
    static func measure(seconds: Double, visual: Visual) async {
        guard !ClassicHDStats.measurementRunning else {
            print("DO classic.perf busy")
            return
        }
        ClassicHDStats.measurementRunning = true
        defer { ClassicHDStats.measurementRunning = false }

        // One synchronous run: the windows' counters start with the counters of the renderers
        // alive now (no suspension between them), then the probe's clock, the CPU time, the wall
        // time and the memory are noted.
        weak var controller = visual.flyingPlayer
        typealias Counters = ClassicHDStats.RendererCounters
        var started: [(name: String, stats: ClassicHDStats, live: () -> Counters)] = []
        if let controller {
            let windows: [(name: String, stats: ClassicHDStats, view: (FlyingPlayerController) -> NSView?)] = [
                ("reader", controller.classicStats.reader, { $0.reader.contentView }),
                ("equaliser", controller.classicStats.equaliser, { $0.equaliser.contentView }),
                ("playlist", controller.classicStats.queue, { $0.queue.contentView }),
            ]
            for window in windows {
                let view = window.view(controller)
                guard view is ClassicMainView || view is ClassicEqualiserView || view is ClassicPlaylistView
                else { continue }
                window.stats.start(live: FlyingPlayerController.classicLiveCounters(view))
                let read = window.view
                started.append((name: window.name, stats: window.stats, live: { [weak controller] in
                    // The view the window shows now; none once the player is closed (its views
                    // handed their counters over as they went).
                    guard let controller else { return Counters() }
                    return FlyingPlayerController.classicLiveCounters(read(controller))
                }))
            }
        }
        let probeBefore = ClassicHDProbe.shared.now()
        let cpuBefore = cpuSeconds()
        let surfacesBefore = (made: ClassicHDSurface.surfacesMade, reused: ClassicHDSurface.surfacesReused)
        let wallBefore = Date().timeIntervalSinceReferenceDate
        let footprintStart = physFootprint()

        // The memory sampled every 100 ms until the time is over; the peak keeps the largest.
        var peak = footprintStart
        while Date().timeIntervalSinceReferenceDate - wallBefore < seconds {
            try? await Task.sleep(nanoseconds: 100_000_000)
            peak = max(peak, physFootprint())
        }

        // One synchronous run again: the end values are read, then each view's stats stop with
        // the counters of the renderers alive now, and their numbers are taken.
        let wallAfter = Date().timeIntervalSinceReferenceDate
        let footprintEnd = physFootprint()
        let cpuAfter = cpuSeconds()
        let elapsed = max(wallAfter - wallBefore, 0.000001)
        var numbers: [Numbers] = []
        for entry in started {
            let stats = entry.stats
            let renderers = stats.stop(live: entry.live())
            let share: String
            if stats.renderedArea > 0, stats.pixelsReplayed > 0 {
                share = String(format: "%.1f%%",
                               Double(stats.pixelsReplayed) / Double(stats.renderedArea) * 100)
            } else {
                share = "-"
            }
            let reasons = stats.fullReasons.sorted { $0.key < $1.key }
                .map { "\($0.key):\($0.value)" }.joined(separator: ",")
            numbers.append(Numbers(
                name: entry.name,
                refreshes: stats.refreshes, states: stats.stateChanges, drawings: stats.drawings,
                unchanged: stats.unchangedRenders, partial: stats.partialRenders,
                full: stats.fullRenders, reasons: reasons.isEmpty ? "-" : reasons,
                pixels: stats.pixelsReplayed, share: share,
                tiles: stats.tilesRenewed, pictures: stats.picturesRenewed,
                patches: stats.patchesRenewed,
                layerBytesPerSecond: String(format: "%.1f", Double(stats.bytesToLayers) / elapsed),
                patchBytesPerSecond: String(format: "%.1f", Double(stats.bytesToPatch) / elapsed),
                rowsBytes: renderers.rowsBytes, allocations: renderers.bufferAllocations,
                p50: String(format: "%.2f", stats.percentile(0.5)),
                p95: String(format: "%.2f", stats.percentile(0.95)),
                max: String(format: "%.2f", stats.slowest()),
                wakeupsPerSecond: String(format: "%.1f", Double(stats.wakeUps) / elapsed)))
        }

        // The app's own numbers, from the probe's events after the noted count.
        let allEvents = ClassicHDProbe.shared.report().events
        let events = allEvents.filter { $0.time >= probeBefore }
        let began = events.filter { $0.what == "began" }.count
        let cancelled = events.filter { $0.what == "cancelled" }.count
        let published = events.filter { $0.what == "published" }.count
        let dropped = events.filter { $0.what == "dropped" }.count
        // One time per preparation that ended in the measured time: from its "began" to its
        // "prepared", "cancelled" or "failed". The "began" is looked for in every event: a
        // preparation held before the measurement began has its end here and its start before. A
        // preparation with no "began" at all (never past the start gate, or forgotten by a
        // `classic.hd.clear`) has no time to tell.
        var beganTimes: [Int: Double] = [:]
        for event in allEvents where event.what == "began" {
            beganTimes[event.serial] = event.time
        }
        var times: [String] = []
        for event in events where event.what == "prepared" || event.what == "cancelled"
            || event.what == "failed" {
            guard let startedAt = beganTimes[event.serial] else { continue }
            times.append("\(event.serial):\(String(format: "%.1f", (event.time - startedAt) * 1000))")
        }
        let cpu = (cpuAfter - cpuBefore) / elapsed * 100

        print("DO classic.perf seconds=\(String(format: "%.1f", seconds)) shown=\(visual.classicHDState.shown) tiles=\(visual.flyingPlayer?.classicTiles == true ? 1 : 0) from=\(String(format: "%.3f", wallBefore + Date.timeIntervalBetween1970AndReferenceDate)) to=\(String(format: "%.3f", wallAfter + Date.timeIntervalBetween1970AndReferenceDate))")
        for view in numbers {
            print("DO classic.perf \(view.name) refreshes=\(view.refreshes) states=\(view.states) drawings=\(view.drawings) unchanged=\(view.unchanged) partial=\(view.partial) full=\(view.full) reasons=\(view.reasons) pixels=\(view.pixels) share=\(view.share) tiles=\(view.tiles) pictures=\(view.pictures) patches=\(view.patches) layerBytesPerSecond=\(view.layerBytesPerSecond) patchBytesPerSecond=\(view.patchBytesPerSecond) rowsBytes=\(view.rowsBytes) allocations=\(view.allocations) p50=\(view.p50) p95=\(view.p95) max=\(view.max) wakeupsPerSecond=\(view.wakeupsPerSecond)")
        }
        print("DO classic.perf app cpu=\(String(format: "%.1f", cpu)) footprintStart=\(footprintStart) footprintEnd=\(footprintEnd) footprintPeak=\(peak) prepared=\(visual.classicHDState.preparedBytes) began=\(began) cancelled=\(cancelled) published=\(published) dropped=\(dropped) surfacesMade=\(ClassicHDSurface.surfacesMade - surfacesBefore.made) surfacesReused=\(ClassicHDSurface.surfacesReused - surfacesBefore.reused)")
        print("DO classic.perf app times=\(times.isEmpty ? "-" : times.joined(separator: ","))")
        if !started.isEmpty, controller == nil || visual.flyingPlayer !== controller {
            print("DO classic.perf player closed during the measurement")
        }
    }

    // MARK: The clocks and the memory

    /// The CPU time of this process, user and system together, in seconds (getrusage).
    private static func cpuSeconds() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        func seconds(_ time: timeval) -> Double {
            return Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000
        }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// The physical memory the process holds, in bytes (task_vm_info's phys_footprint); 0 when it
    /// cannot be read.
    private static func physFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size
                                           / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return info.phys_footprint
    }
}
#endif