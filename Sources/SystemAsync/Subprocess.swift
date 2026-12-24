public import SystemIO

public enum Subprocess {}

#if os(Linux) || os(macOS)
extension Subprocess {
    public static func capture(
        buffering bufferSize: Int = 8192,
        _ command: (
            (),
            _ stdout: FileDescriptor,
            _ stderr: FileDescriptor
        ) throws -> SystemProcess,
    ) async throws -> (
        stdout: String,
        stderr: String
    ) {
        let process: (
            stdout: [UInt8],
            stderr: [UInt8]
        ) = try await Self.capture(buffering: bufferSize, command)
        return (
            String.init(decoding: process.stdout, as: UTF8.self),
            String.init(decoding: process.stderr, as: UTF8.self)
        )
    }

    public static func capture(
        buffering bufferSize: Int = 8192,
        _ command: (
            (),
            _ stdout: FileDescriptor,
            _ stderr: FileDescriptor
        ) throws -> SystemProcess,
    ) async throws -> (
        stdout: [UInt8],
        stderr: [UInt8]
    ) {
        let process: (
            stdout: [UInt8],
            stderr: [UInt8],
            status: Result<(), SystemProcessError>
        ) = try await self.capture(buffering: bufferSize, command) {
            try await $0.reduce(into: [], +=)
        } stderr: {
            try await $0.reduce(into: [], +=)
        }

        switch process.status {
        case .failure(.exit(let code, let invocation)):
            throw SubprocessError.init(
                invocation: invocation,
                status: code,
                stderr: process.stderr
            )

        case .failure(let error):
            throw error

        case .success:
            return (process.stdout, process.stderr)
        }
    }

    private static func capture<F1, F2>(
        buffering bufferSize: Int = 8192,
        _ command: (
            (),
            _ stdout: FileDescriptor,
            _ stderr: FileDescriptor
        ) throws -> SystemProcess,
        stdout: sending (consuming AsyncThrowingStream<[UInt8], any Error>) async throws -> F1,
        stderr: sending (consuming AsyncThrowingStream<[UInt8], any Error>) async throws -> F2,
    ) async throws -> (stdout: F1, stderr: F2, status: Result<(), SystemProcessError>) {
        let readable: (stdout: FileDescriptor, stderr: FileDescriptor)
        let writable: (stdout: FileDescriptor, stderr: FileDescriptor)

        (readEnd: readable.stdout, writable.stdout) = try FileDescriptor.pipe()
        do {
            (readEnd: readable.stderr, writable.stderr) = try FileDescriptor.pipe()
        } catch let error {
            try? readable.stdout.close()
            try? writable.stdout.close()
            throw error
        }

        let process: SystemProcess
        do {
            // Close the parent’s write end of the pipe so EOF can be reached
            defer {
                try? writable.stdout.close()
                try? writable.stderr.close()
            }
            process = try command((), writable.stdout, writable.stderr)
        } catch let error {
            try? readable.stdout.close()
            try? readable.stderr.close()
            throw error
        }

        // The streams own the read ends, and close them once Dispatch stops watching them.
        // Closing them here, when the streams finish, could close a descriptor Dispatch is still
        // watching.
        let streams: (
            stdout: AsyncThrowingStream<[UInt8], any Error>,
            stderr: AsyncThrowingStream<[UInt8], any Error>
        )
        do {
            streams.stdout = try readable.stdout.read(buffering: bufferSize)
        } catch let error {
            try? readable.stderr.close()
            throw error
        }
        streams.stderr = try readable.stderr.read(buffering: bufferSize)

        async let stdout: F1 = stdout(streams.stdout)
        async let stderr: F2 = stderr(streams.stderr)

        let complete: (stdout: F1, stderr: F2) = (try await stdout, try await stderr)
        // now that the pipes have hit EOF (which happens when the child closes them
        // upon exiting), we can safely call `waitpid`. The child is almost certainly dead
        // already, so this synchronous call will return almost instantly without
        // blocking the thread pool
        return (complete.stdout, complete.stderr, process.status())
    }
}
#endif
