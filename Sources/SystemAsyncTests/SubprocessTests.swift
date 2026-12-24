import Testing
import SystemIO
import SystemAsync

@Suite struct SubprocessTests {
    @Test static func Capture() async throws {
        let process: (stdout: String, stderr: String) = try await Subprocess.capture {
            try SystemProcess.init(
                command: "/bin/sh",
                arguments: ["-c", "echo 'hello'; echo 'error' >&2"],
                stdout: $1,
                stderr: $2,
            )
        }

        #expect(process.stdout == "hello\n")
        #expect(process.stderr == "error\n")
    }

    /// Each capture gets the descriptor numbers the one before it closed, which Dispatch may
    /// still associate with the earlier capture’s sources if they were closed too early.
    @Test static func CapturesInSequence() async throws {
        for i: Int in 0 ..< 500 {
            let process: (stdout: String, stderr: String) = try await Subprocess.capture {
                try SystemProcess.init(
                    command: "/bin/sh",
                    arguments: ["-c", "echo \(i); echo \(i) >&2"],
                    stdout: $1,
                    stderr: $2,
                )
            }

            #expect(process.stdout == "\(i)\n")
            #expect(process.stderr == "\(i)\n")
        }
    }

    @Test static func WorkingDirectory() async throws {
        let process: (stdout: String, stderr: String) = try await Subprocess.capture {
            try SystemProcess.init(
                command: "ls",
                arguments: [],
                in: "Sources" / "SystemTests" / "files",
                stdout: $1,
                stderr: $2,
            )
        }

        #expect(process.stdout == "a.txt\n")
    }
}
