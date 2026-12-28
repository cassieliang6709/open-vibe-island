import Foundation

enum JSONLineBuffer {
    /// Removes every complete line from `buffer` and returns the non-empty ones.
    /// A trailing partial line stays in the buffer for the next read.
    ///
    /// The consumed bytes are dropped once at the end. Dropping them per line
    /// shifts the rest of the buffer each time, which took seconds on
    /// multi-megabyte transcripts.
    static func takeCompleteLines(from buffer: inout Data) -> [String] {
        let newline = UInt8(ascii: "\n")
        var lines: [String] = []

        let consumed = buffer.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Int in
            guard let base = bytes.baseAddress else { return 0 }
            var lineStart = 0
            while lineStart < bytes.count,
                  let match = memchr(base + lineStart, Int32(newline), bytes.count - lineStart) {
                let lineEnd = base.distance(to: UnsafeRawPointer(match))
                if lineEnd > lineStart {
                    lines.append(String(decoding: bytes[lineStart..<lineEnd], as: UTF8.self))
                }
                lineStart = lineEnd + 1
            }
            return lineStart
        }

        if consumed > 0 {
            buffer = Data(buffer.dropFirst(consumed))
        }
        return lines
    }
}
