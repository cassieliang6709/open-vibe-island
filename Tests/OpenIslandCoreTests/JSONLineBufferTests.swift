import Foundation
import Testing
@testable import OpenIslandCore

struct JSONLineBufferTests {
    @Test
    func keepsPartialLineAndSkipsEmptyLines() {
        var buffer = Data("一\n\ntwo\npart".utf8)
        #expect(JSONLineBuffer.takeCompleteLines(from: &buffer) == ["一", "two"])
        #expect(buffer == Data("part".utf8))

        buffer.append(Data("ial\n".utf8))
        #expect(JSONLineBuffer.takeCompleteLines(from: &buffer) == ["partial"])
        #expect(buffer.isEmpty)
        #expect(JSONLineBuffer.takeCompleteLines(from: &buffer).isEmpty)
    }

    @Test
    func readsSlicesThatDoNotStartAtZero() {
        var buffer = Data("skip\nkeep\nrest".utf8).dropFirst(5)
        #expect(JSONLineBuffer.takeCompleteLines(from: &buffer) == ["keep"])
        #expect(Data(buffer) == Data("rest".utf8))
    }

    @Test
    func splitsManyLinesWithoutShiftingTheBufferPerLine() {
        var buffer = Data(String(repeating: "{\"a\":1}\n", count: 500_000).utf8)
        let start = ContinuousClock.now
        #expect(JSONLineBuffer.takeCompleteLines(from: &buffer).count == 500_000)
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}
