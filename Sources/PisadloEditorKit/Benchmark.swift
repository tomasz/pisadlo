import AppKit

/// `make bench`, for both front ends: with `PISADLO_BENCH=<file>` the app opens that
/// file (empty value: an untitled document), prints the milliseconds from process
/// start to the first window's first frame, and exits.
@MainActor
public enum Benchmark {
    /// The file to open, when the app runs as a benchmark.
    public static let file = getenv("PISADLO_BENCH").map { String(cString: $0) }

    /// Reports at the end of the first run-loop turn that leaves a window on screen:
    /// its first frame is committed by then. An observer rather than a call after
    /// ordering front, because SwiftUI shows its window whenever it gets to it.
    public static func reportFirstWindow() {
        // One before the last: ahead of anything else deferred to the first idle moment.
        let whenIdle = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max - 1) { _, _ in
            MainActor.assumeIsolated {
                guard NSApp.windows.contains(where: \.isVisible) else { return }
                CATransaction.flush()
                print(String(format: "%.1f", millisecondsSinceProcessStart()))
                exit(0)
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), whenIdle, .commonModes)
    }

    private static func millisecondsSinceProcessStart() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0 else { return -1 }
        var now = timeval()
        gettimeofday(&now, nil)
        let start = info.kp_proc.p_starttime
        return Double(now.tv_sec - start.tv_sec) * 1000 + Double(now.tv_usec - start.tv_usec) / 1000
    }
}
