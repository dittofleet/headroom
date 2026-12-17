#if os(Windows)
import Foundation
import WinSDK

/// Values under HKEY_CURRENT_USER.
public enum Registry {
    /// A string value and its type, or why it couldn't be read. Variables
    /// such as `%USERPROFILE%` stay unexpanded.
    static func read(_ subkey: String, _ name: String) -> (status: LSTATUS, type: DWORD, string: String?) {
        subkey.withCString(encodedAs: UTF16.self) { key in
            name.withCString(encodedAs: UTF16.self) { value in
                let flags = DWORD(RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_NOEXPAND)
                var type: DWORD = 0
                var size: DWORD = 0
                var status = RegGetValueW(HKEY_CURRENT_USER, key, value, flags, &type, nil, &size)
                guard status == ERROR_SUCCESS else { return (status, type, nil) }
                var buffer = [WCHAR](repeating: 0, count: Int(size) / 2 + 1)
                size = DWORD(buffer.count * 2)
                status = RegGetValueW(HKEY_CURRENT_USER, key, value, flags, &type, &buffer, &size)
                return (status, type, status == ERROR_SUCCESS ? String(decodingCString: buffer, as: UTF16.self) : nil)
            }
        }
    }

    public static func string(_ subkey: String, _ name: String) -> String? {
        read(subkey, name).string
    }

    public static func dword(_ subkey: String, _ name: String) -> DWORD? {
        subkey.withCString(encodedAs: UTF16.self) { key in
            name.withCString(encodedAs: UTF16.self) { value in
                var result: DWORD = 0
                var size = DWORD(MemoryLayout<DWORD>.size)
                let status = RegGetValueW(HKEY_CURRENT_USER, key, value, DWORD(RRF_RT_REG_DWORD), nil, &result, &size)
                return status == ERROR_SUCCESS ? result : nil
            }
        }
    }

    @discardableResult
    public static func setString(_ subkey: String, _ name: String, _ string: String, type: DWORD = DWORD(REG_SZ)) -> LSTATUS {
        let utf16 = Array(string.utf16) + [0]
        return subkey.withCString(encodedAs: UTF16.self) { key in
            name.withCString(encodedAs: UTF16.self) { value in
                RegSetKeyValueW(HKEY_CURRENT_USER, key, value, type, utf16, DWORD(utf16.count * 2))
            }
        }
    }

    public static func delete(_ subkey: String, _ name: String) -> LSTATUS {
        subkey.withCString(encodedAs: UTF16.self) { key in
            name.withCString(encodedAs: UTF16.self) { value in
                RegDeleteKeyValueW(HKEY_CURRENT_USER, key, value)
            }
        }
    }
}

extension URL {
    /// The path with backslashes, as Win32 and the shell expect it.
    public var windowsPath: String {
        standardizedFileURL.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } }
            ?? path.replacingOccurrences(of: "/", with: "\\")
    }
}
#endif
