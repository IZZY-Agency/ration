import CZstd
import Darwin
import Foundation

enum ZstdFailure: Error { case damaged, noMemory }

/// Unpacks a zstd file piece by piece: a log is never held in memory whole.
private final class ZstdSource {
    private let fd: Int32
    private let stream: OpaquePointer
    private var packed = [UInt8](repeating: 0, count: ZSTD_DStreamInSize())
    private var filled = 0
    private var consumed = 0
    private var position: off_t = 0
    /// Inside a frame: a file that ends here was cut off.
    private var midFrame = false

    init(fd: Int32) throws {
        guard let stream = ZSTD_createDStream() else { throw ZstdFailure.noMemory }
        self.fd = fd
        self.stream = stream
    }

    deinit { ZSTD_freeDStream(stream) }

    /// Fills `buffer` with the next bytes; 0 at the end of the file.
    func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        while true {
            // Empty frames are read without a byte to hand on.
            try Task.checkCancellation()
            if consumed == filled {
                let got = packed.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, position) }
                if got < 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                position += off_t(got)
                filled = got
                consumed = 0
            }
            let atEnd = filled == 0
            if atEnd && !midFrame { return 0 }
            var output = ZSTD_outBuffer(dst: buffer.baseAddress, size: buffer.count, pos: 0)
            let result = packed.withUnsafeBytes { bytes in
                var input = ZSTD_inBuffer(src: bytes.baseAddress, size: filled, pos: consumed)
                let result = ZSTD_decompressStream(stream, &output, &input)
                consumed = input.pos
                return result
            }
            guard ZSTD_isError(result) == 0 else { throw ZstdFailure.damaged }
            midFrame = result != 0
            if output.pos > 0 { return output.pos }
            // Nothing left to read, nothing more to flush, and the frame is
            // still open.
            if atEnd && midFrame { throw ZstdFailure.damaged }
        }
    }
}

extension LineReader {
    /// Every complete line of a zstd file, from the top: a compressed log
    /// cannot be entered half way. Throws when it is damaged or cut off.
    func readZstd(fd: Int32, line: (Data) throws -> Void) throws -> Outcome {
        let source = try ZstdSource(fd: fd)
        return try read(from: 0, to: .max, next: { buffer, _ in try source.read(into: buffer) }) { data, _ in
            try line(data)
            return false
        }
    }
}
