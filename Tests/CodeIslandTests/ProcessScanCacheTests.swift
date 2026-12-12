import XCTest
@testable import CodeIsland

/// One discovery scan runs a scanner per enabled agent; the scan cache makes
/// each of them share one kernel read per process.
final class ProcessScanCacheTests: XCTestCase {
    func testEachProcessIsReadOncePerScanIncludingMisses() {
        let cache = ProcessScanCache()
        var pathReads = 0
        var argReads = 0
        let readPath: (pid_t) -> String? = { pid in pathReads += 1; return pid == 1 ? "/sbin/launchd" : nil }
        let readArgs: (pid_t) -> [String]? = { _ in argReads += 1; return ["claude"] }
        for _ in 0..<13 {
            XCTAssertEqual(cache.path(1, read: readPath), "/sbin/launchd")
            XCTAssertNil(cache.path(2, read: readPath), "a process that is gone stays gone for the scan")
            XCTAssertEqual(cache.args(1, read: readArgs), ["claude"])
        }
        XCTAssertEqual(pathReads, 2)
        XCTAssertEqual(argReads, 1)
    }

    func testReadsOutsideAScanAreNotCached() {
        XCTAssertNil(ProcessTable.scanCache)
        ProcessTable.withScanCache { XCTAssertNotNil(ProcessTable.scanCache) }
        XCTAssertNil(ProcessTable.scanCache)
    }
}
