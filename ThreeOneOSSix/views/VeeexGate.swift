//
//  VeeexGate.swift
//  VEEX 0.3
//

import Foundation
import Security

enum VeeexNetError: LocalizedError {
    case session
    case download(String)

    var errorDescription: String? {
        switch self {
        case .session:
            return "Sesión vencida. Vuelve a entrar."
        case .download(let name):
            return "No se pudo bajar el parche \(name)."
        }
    }
}

enum VeeexGate {
    static let base = "https://veeex-gate.lyvstoremxweb.workers.dev"

    private static let service = "com.lyvstoremx.veeex.session"
    private static let account = "token"

    struct Reply {
        let ok: Bool
        let message: String
    }

    static var token: String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let value = String(data: data, encoding: .utf8) else { return nil }
        return value
    }

    private static func payload(_ raw: String) -> [String: Any]? {
        guard let body = raw.split(separator: ".").first else { return nil }
        var text = String(body)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        guard let data = Data(base64Encoded: text) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static var expiresAt: Double {
        guard let token, let body = payload(token) else { return 0 }
        return (body["exp"] as? NSNumber)?.doubleValue ?? 0
    }

    static var valid: Bool {
        token != nil && expiresAt > Date().timeIntervalSince1970 + 60
    }

    static func store(_ value: String) {
        clear()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func open(key: String, tier: VeeexTier) async -> Reply {
        guard let url = URL(string: base + "/session") else {
            return Reply(ok: false, message: "Servidor inválido")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "key": VeeexKey.normalize(key),
            "hwid": VeeexHWID.value,
            "tier": tier.rawValue
        ])

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return Reply(ok: false, message: "Respuesta inválida")
            }
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if http.statusCode == 200, let value = body["token"] as? String, !value.isEmpty {
                store(value)
                return Reply(ok: true, message: "")
            }
            return Reply(ok: false, message: reason(body["reason"] as? String))
        } catch {
            return Reply(ok: false, message: "Sin conexión")
        }
    }

    private static func reason(_ value: String?) -> String {
        switch value {
        case "unknown": return "Key inválida"
        case "expired": return "Key vencida"
        case "device_mismatch": return "Key en otro dispositivo"
        case "tier_mismatch": return "Esta key es de otro plan"
        case "unauthorized": return "App no autorizada"
        case "outdated": return "Actualiza VEEX"
        case "session": return "Sesión vencida"
        default: return "No se pudo validar"
        }
    }
}

enum VeeexPackages {
    private static let folderName = "VEEXPackages"

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent(folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func fileURL(_ name: String) -> URL {
        folder.appendingPathComponent(name + ".3106")
    }

    static func has(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(name).path)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: folder)
    }

    static func sync(tier: VeeexTier) async throws {
        guard VeeexGate.valid else { throw VeeexNetError.session }

        let wanted = tier.aimNames + tier.holoNames
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for file in existing where file.hasSuffix(".3106") {
            let name = String(file.dropLast(5))
            if !wanted.contains(name) {
                try? FileManager.default.removeItem(at: fileURL(name))
            }
        }

        for name in wanted {
            if has(name) { continue }
            guard let token = VeeexGate.token else { throw VeeexNetError.session }

            var comps = URLComponents(string: "\(VeeexGate.base)/pkg/\(name).3106")!
            comps.queryItems = [
                URLQueryItem(name: "t", value: token),
                URLQueryItem(name: "h", value: VeeexHWID.value)
            ]
            guard let url = comps.url else { throw VeeexNetError.download(name) }

            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse else {
                throw VeeexNetError.download(name)
            }
            if http.statusCode == 401 { throw VeeexNetError.session }
            guard http.statusCode == 200, !data.isEmpty else {
                throw VeeexNetError.download(name)
            }
            try data.write(to: fileURL(name), options: .atomic)
        }
    }
}
