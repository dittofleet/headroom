import Foundation
#if os(Windows)
import WinSDK
#endif

package enum Subprocess {
    /// stdout of a short-lived command, or nil on failure or timeout.
    /// `input`, when given, is written to its stdin and then closed.
    package static func run(_ path: String, _ args: [String], input: Data? = nil, timeout: TimeInterval = 5) async -> Data? {
        #if os(Windows)
        return await runWindows(path, args, input: input, timeout: timeout)
        #else
        return await runPOSIX(path, args, input: input, timeout: timeout)
        #endif
    }

    #if !os(Windows)
    private static func runPOSIX(_ path: String, _ args: [String], input: Data?, timeout: TimeInterval) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = args
                let stdout = Pipe()
                process.standardOutput = stdout
                process.standardError = FileHandle.nullDevice
                let stdin = input.map { _ in Pipe() }
                process.standardInput = stdin ?? FileHandle.nullDevice
                do { try process.run() } catch {
                    continuation.resume(returning: nil)
                    return
                }
                if let stdin, let input {
                    // On its own queue, so a child that talks before it has
                    // read everything cannot deadlock against us.
                    DispatchQueue.global(qos: .utility).async {
                        try? stdin.fileHandleForWriting.write(contentsOf: input)
                        try? stdin.fileHandleForWriting.close()
                    }
                }
                let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
                let data = stdout.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                killer.cancel()
                continuation.resume(returning: process.terminationStatus == 0 ? data : nil)
            }
        }
    }
    #else
    /// Uses CreateProcessW with CREATE_NO_WINDOW so running CLIs (like `agy`)
    /// from the tray app never flashes a console window.
    private static func runWindows(_ path: String, _ args: [String], input: Data?, timeout: TimeInterval) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: runWindowsSync(path, args, input: input, timeout: timeout))
            }
        }
    }

    private static func runWindowsSync(_ path: String, _ args: [String], input: Data?, timeout: TimeInterval) -> Data? {
        var sa = SECURITY_ATTRIBUTES()
        sa.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
        sa.bInheritHandle = true

        var outRead: HANDLE?
        var outWrite: HANDLE?
        guard CreatePipe(&outRead, &outWrite, &sa, 0) else { return nil }
        defer {
            if let h = outRead { CloseHandle(h) }
            if let h = outWrite { CloseHandle(h) }
        }
        SetHandleInformation(outRead, DWORD(HANDLE_FLAG_INHERIT), 0)

        var inRead: HANDLE?
        var inWrite: HANDLE?
        if input != nil {
            guard CreatePipe(&inRead, &inWrite, &sa, 0) else { return nil }
            SetHandleInformation(inWrite, DWORD(HANDLE_FLAG_INHERIT), 0)
        }
        defer {
            if let h = inRead { CloseHandle(h) }
            if let h = inWrite { CloseHandle(h) }
        }

        let nulHandle: HANDLE? = "NUL".withCString(encodedAs: UTF16.self) {
            let h = CreateFileW($0, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), &sa, DWORD(OPEN_EXISTING), 0, nil)
            return h == INVALID_HANDLE_VALUE ? nil : h
        }
        defer { if let h = nulHandle { CloseHandle(h) } }

        var si = STARTUPINFOW()
        si.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        si.dwFlags = DWORD(STARTF_USESTDHANDLES)
        si.hStdOutput = outWrite
        si.hStdError = nulHandle
        si.hStdInput = inRead ?? nulHandle

        var pi = PROCESS_INFORMATION()
        let commandLine = ([path] + args).map(quoteWindowsArg).joined(separator: " ")
        var cmdUTF16 = Array(commandLine.utf16) + [0]
        let created = cmdUTF16.withUnsafeMutableBufferPointer { buf in
            CreateProcessW(nil, buf.baseAddress, nil, nil, true, DWORD(CREATE_NO_WINDOW), nil, nil, &si, &pi)
        }
        guard created else { return nil }
        defer {
            CloseHandle(pi.hThread)
            CloseHandle(pi.hProcess)
        }

        // Close parent copies of child-side pipe ends so reads reach EOF.
        CloseHandle(outWrite)
        outWrite = nil
        if let h = inRead {
            CloseHandle(h)
            inRead = nil
        }

        if let input, let writeEnd = inWrite {
            let rawHandle = UInt(bitPattern: writeEnd)
            inWrite = nil
            DispatchQueue.global(qos: .utility).async {
                let captured = HANDLE(bitPattern: rawHandle)
                input.withUnsafeBytes { raw in
                    var written: DWORD = 0
                    var offset = 0
                    while offset < raw.count {
                        let ptr = raw.baseAddress!.advanced(by: offset)
                        if !WriteFile(captured, ptr, DWORD(raw.count - offset), &written, nil) || written == 0 { break }
                        offset += Int(written)
                    }
                }
                CloseHandle(captured)
            }
        }

        let procRaw = UInt(bitPattern: pi.hProcess)
        let killer = DispatchWorkItem {
            TerminateProcess(HANDLE(bitPattern: procRaw), 1)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            var bytesRead: DWORD = 0
            let ok = buffer.withUnsafeMutableBytes { raw in
                ReadFile(outRead, raw.baseAddress, DWORD(raw.count), &bytesRead, nil)
            }
            if !ok || bytesRead == 0 { break }
            output.append(contentsOf: buffer[0..<Int(bytesRead)])
        }

        WaitForSingleObject(pi.hProcess, DWORD(max(1000, Int(timeout * 1000))))
        killer.cancel()

        var exitCode: DWORD = 1
        GetExitCodeProcess(pi.hProcess, &exitCode)
        return exitCode == 0 ? output : nil
    }

    private static func quoteWindowsArg(_ arg: String) -> String {
        guard arg.isEmpty || arg.contains(where: { $0 == " " || $0 == "\t" || $0 == "\"" }) else { return arg }
        var out = "\""
        var backslashes = 0
        for ch in arg {
            if ch == "\\" {
                backslashes += 1
            } else if ch == "\"" {
                out += String(repeating: "\\", count: backslashes * 2 + 1)
                out.append("\"")
                backslashes = 0
            } else {
                if backslashes > 0 {
                    out += String(repeating: "\\", count: backslashes)
                    backslashes = 0
                }
                out.append(ch)
            }
        }
        if backslashes > 0 {
            out += String(repeating: "\\", count: backslashes * 2)
        }
        out.append("\"")
        return out
    }
    #endif
}
