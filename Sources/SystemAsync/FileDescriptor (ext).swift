#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#else
#error("unsupported platform")
#endif

internal import Dispatch
internal import SystemIO
internal import SystemPackage

extension FileDescriptor {
    /// Reads all data from a non-blocking file descriptor asynchronously using Dispatch, and
    /// closes the descriptor.
    func readAll(
        buffering bufferSize: Int = 8192
    ) async throws -> [UInt8] {
        try await self.read(buffering: bufferSize).reduce(into: [], +=)
    }

    /// Returns a stream of the data read from the descriptor, using Dispatch, which takes
    /// ownership of the descriptor, even if this method throws.
    ///
    /// Dispatch must stop watching a descriptor before it is closed, and it does so only after
    /// a source is cancelled, so the descriptor is closed in the source’s cancel handler. The
    /// stream finishes there too, after the close, unless a read fails first.
    func read(
        buffering bufferSize: Int = 8192
    ) throws -> AsyncThrowingStream<[UInt8], any Error> {
        do {
            try self.setNonBlocking()
        } catch let error {
            try? self.close()
            throw error
        }

        let source: any DispatchSourceRead = DispatchSource.makeReadSource(
            fileDescriptor: self.rawValue,
            queue: DispatchQueue.global(qos: .default)
        )

        guard case let source as DispatchSource = source else {
            try? self.close()
            throw SystemRuntimeError.unsupportedDispatchSource
        }

        return .init { (
                output: AsyncThrowingStream<[UInt8], any Error>.Continuation
            ) in

            output.onTermination = { @Sendable _ in
                source.cancel()
            }

            source.setCancelHandler {
                try? self.close()
                output.finish()
            }
            source.setEventHandler {
                let buffer: UnsafeMutableRawBufferPointer = .allocate(
                    byteCount: bufferSize,
                    alignment: 1
                )
                defer {
                    buffer.deallocate()
                }
                do {
                    // Loop to drain all currently available bytes until we hit EAGAIN
                    while true {
                        let bytesRead: Int = try self.read(into: buffer)
                        if  bytesRead == 0 {
                            // EOF: The write end was closed. The stream finishes in the cancel
                            // handler, once the descriptor is closed.
                            source.cancel()
                            return
                        }

                        // Yield the chunk of bytes to the async context
                        output.yield([UInt8].init(buffer[..<bytesRead]))
                    }
                    // EAGAIN/EWOULDBLOCK: We drained the pipe for now.
                    // Do nothing and let the DispatchSource wait for the next event.
                } catch Errno.wouldBlock, Errno.resourceTemporarilyUnavailable {
                } catch {
                    // A real error occurred. The cancel handler still closes the descriptor, and
                    // its `finish` does nothing after this one.
                    output.finish(throwing: error)
                    source.cancel()
                }
            }
            // Start listening for events
            source.resume()
        }
    }
}
extension FileDescriptor {
    func setNonBlocking() throws {
        let flags: Int32 = fcntl(self.rawValue, F_GETFL, 0)
        if  flags == -1 {
            throw FileControlError.getFlags
        }

        let result: Int32 = fcntl(self.rawValue, F_SETFL, flags | O_NONBLOCK)
        if  result == -1 {
            throw FileControlError.setFlags
        }
    }
}
