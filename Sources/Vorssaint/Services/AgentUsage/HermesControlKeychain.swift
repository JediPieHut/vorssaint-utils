// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import LocalAuthentication
import Security
#if VORSSAINT_DEVELOPMENT
import Darwin
#endif

/// The item is scoped to the app bundle and the canonical HTTPS origin.
/// The snapshot client never consults this store.
enum HermesControlKeychain {
    private static func item(origin: URL) -> [String: Any]? {
        guard HermesControl.origin(for: origin)?.absoluteString == origin.absoluteString,
              let bundleID = Bundle.main.bundleIdentifier else { return nil }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: bundleID + ".hermes-control",
                kSecAttrAccount as String: origin.absoluteString,
                kSecAttrSynchronizable as String: false]
    }

    static func token(for origin: URL) -> String? {
        guard var query = item(origin: origin) else { return nil }
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let token = String(data: data, encoding: .utf8),
              HermesControl.validToken(token) else { return nil }
        return token
    }

    #if VORSSAINT_DEVELOPMENT
    static func pairFromStdinAndExit() -> Never {
        let ok = pairFromStdin()
        print(ok ? "success" : "failure")
        exit(ok ? EXIT_SUCCESS : EXIT_FAILURE)
    }

    private static func pairFromStdin() -> Bool {
        let defaults = UserDefaults.standard
        guard isatty(STDIN_FILENO) == 0,
              let endpoint = HermesSnapshotClient.endpoint(defaults.string(forKey: DefaultsKey.notchAgentsHermesSnapshotURL) ?? ""),
              let origin = HermesControl.origin(for: endpoint), let query = item(origin: origin) else { return false }
        // Read a bounded token line (optional final LF or CRLF) and reject extra input.
        var input = Data()
        let limit = 4_098
        do {
            while let next = try FileHandle.standardInput.read(upToCount: limit + 1 - input.count), !next.isEmpty {
                input.append(next)
                guard input.count <= limit else { return false }
            }
        } catch { return false }
        if input.last == 10 {
            input.removeLast()
            if input.last == 13 { input.removeLast() }
        }
        guard let token = String(data: input, encoding: .utf8), HermesControl.validToken(token) else { return false }
        // Pairing from SSH must fail rather than asking to unlock or grant access.
        guard SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else { return false }
        let values: [String: Any] = [kSecValueData as String: input]
        let status = SecItemAdd(query.merging(values) { _, value in value } as CFDictionary, nil)
        guard status == errSecSuccess || (status == errSecDuplicateItem
              && SecItemUpdate(query as CFDictionary, values as CFDictionary) == errSecSuccess) else { return false }
        defaults.set(origin.absoluteString, forKey: DefaultsKey.notchAgentsHermesControlOrigin)
        return defaults.synchronize()
    }
    #endif
}
