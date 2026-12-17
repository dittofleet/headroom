import Foundation
#if os(Windows)
import WinSDK
#endif

/// Cross-platform atomic file write. On POSIX/Darwin delegates to Foundation's
/// `.atomic`. On Windows writes a sibling temp file and swaps via `MoveFileExW`
/// with brief retries so transient readers (antivirus, CLI tools) don't cause
/// a save failure after an OAuth token rotation.
public enum AtomicFile {
    public static func write(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #if os(Windows)
        let temp = dir.appendingPathComponent(".\(url.lastPathComponent).\(GetCurrentProcessId()).\(UUID().uuidString).tmp")
        do {
            try data.write(to: temp)
            var lastError: DWORD = 0
            var moved = false
            for attempt in 0..<20 {
                moved = temp.withUnsafeFileSystemRepresentation { src in
                    url.withUnsafeFileSystemRepresentation { dst in
                        guard let src, let dst else { return false }
                        return String(cString: src).withCString(encodedAs: UTF16.self) { wSrc in
                            String(cString: dst).withCString(encodedAs: UTF16.self) { wDst in
                                MoveFileExW(wSrc, wDst, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
                            }
                        }
                    }
                }
                if moved { break }
                lastError = GetLastError()
                let transient = lastError == DWORD(ERROR_ACCESS_DENIED) || lastError == DWORD(ERROR_SHARING_VIOLATION)
                if !transient || attempt == 19 { break }
                Sleep(50)
            }
            if !moved {
                try? FileManager.default.removeItem(at: temp)
                throw NSError(domain: "HeadroomAtomicFile", code: Int(lastError), userInfo: [NSLocalizedDescriptionKey: "MoveFileExW failed with error \(lastError)"])
            }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
}
