//
//  VeeexMenu.swift
//  VEEX 0.3
//

import SwiftUI
import UIKit
import ObjectiveC
import CryptoKit
import Security
import AVFoundation
import AudioToolbox

// MARK: - Red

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
        request.setValue(VeeexAuth.appVersion, forHTTPHeaderField: "x-app-version")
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

// MARK: - Tema

enum VeeexTheme {
    static let background = Color(red: 0.035, green: 0.020, blue: 0.025)
    static let surface = Color(red: 0.080, green: 0.045, blue: 0.052)
    static let surfaceHigh = Color(red: 0.150, green: 0.075, blue: 0.088)
    static let accent = Color(red: 0.94, green: 0.24, blue: 0.24)
    static let edge = Color(red: 0.55, green: 0.24, blue: 0.26)
    static let silver = Color(white: 0.84)
    static let textSecondary = Color(white: 0.55)
    static let good = Color(white: 0.96)
    static let soportado = Color(red: 0.24, green: 0.88, blue: 0.50)
    static let bad = Color(red: 1.0, green: 0.30, blue: 0.30)
    static let holoRojo = Color(red: 0.94, green: 0.22, blue: 0.22)
    static let holoNegro = Color(white: 0.96)
    static let holoAzul = Color(red: 0.30, green: 0.60, blue: 1.0)
    static let holoAmarillo = Color(red: 0.98, green: 0.85, blue: 0.25)
    static let holoRosa = Color(red: 1.0, green: 0.42, blue: 0.75)
    static let holoVerde = Color(red: 0.24, green: 0.88, blue: 0.50)
    static let holoCian = Color(red: 0.30, green: 0.90, blue: 0.95)

    static let amarilloEdge = Color(red: 0.60, green: 0.50, blue: 0.10)
    static let azulEdge = Color(red: 0.16, green: 0.32, blue: 0.62)

    static let chrome = LinearGradient(
        stops: [
            .init(color: Color(red: 1.0, green: 0.76, blue: 0.72), location: 0.0),
            .init(color: Color(red: 0.98, green: 0.34, blue: 0.30), location: 0.30),
            .init(color: Color(red: 0.62, green: 0.06, blue: 0.10), location: 0.50),
            .init(color: Color(red: 1.0, green: 0.44, blue: 0.38), location: 0.72),
            .init(color: Color(red: 0.66, green: 0.08, blue: 0.12), location: 1.0)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let chromeAmarillo = LinearGradient(
        stops: [
            .init(color: Color(red: 1.0, green: 0.97, blue: 0.72), location: 0.0),
            .init(color: Color(red: 0.99, green: 0.88, blue: 0.36), location: 0.30),
            .init(color: Color(red: 0.80, green: 0.62, blue: 0.06), location: 0.50),
            .init(color: Color(red: 1.0, green: 0.92, blue: 0.48), location: 0.72),
            .init(color: Color(red: 0.82, green: 0.64, blue: 0.08), location: 1.0)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let chromeAzul = LinearGradient(
        stops: [
            .init(color: Color(red: 0.72, green: 0.86, blue: 1.0), location: 0.0),
            .init(color: Color(red: 0.34, green: 0.62, blue: 1.0), location: 0.30),
            .init(color: Color(red: 0.09, green: 0.24, blue: 0.62), location: 0.50),
            .init(color: Color(red: 0.42, green: 0.70, blue: 1.0), location: 0.72),
            .init(color: Color(red: 0.10, green: 0.28, blue: 0.68), location: 1.0)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Paleta por plan

struct VeeexPalette {
    let accent: Color
    let edge: Color
    let chrome: LinearGradient
}

// MARK: - Recursos

enum VeeexAssets {
    static func url(_ prefix: String) -> URL? {
        let root = Bundle.main.urls(forResourcesWithExtension: nil, subdirectory: nil) ?? []
        if let hit = root.first(where: { $0.lastPathComponent.lowercased().hasPrefix(prefix.lowercased()) }) {
            return hit
        }
        let patched = Bundle.main.urls(forResourcesWithExtension: nil, subdirectory: "Patches") ?? []
        return patched.first { $0.lastPathComponent.lowercased().hasPrefix(prefix.lowercased()) }
    }

    static func image(_ prefix: String) -> UIImage? {
        guard let url = url(prefix), let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }
}

// MARK: - Fondo

struct VeeexBackdrop: View {
    var tier: VeeexTier? = nil
    var imageName: String? = nil
    var dim: Double = 0.74

    private var resolved: String { imageName ?? (tier ?? .premium).backgroundName }

    private var picture: UIImage? { VeeexAssets.image(resolved) }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                VeeexTheme.background

                Group {
                    if let picture {
                        Image(uiImage: picture)
                            .resizable()
                            .scaledToFill()
                    } else if Bundle.main.url(forResource: "veeex_bg", withExtension: "mp4") != nil {
                        VeeexVideoBackdrop()
                    } else {
                        Image("veeex_bg")
                            .resizable()
                            .scaledToFill()
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()

                LinearGradient(
                    colors: [
                        Color.black.opacity(dim),
                        Color.black.opacity(dim * 0.55),
                        Color.black.opacity(min(dim + 0.14, 0.92))
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                RadialGradient(
                    colors: [.clear, Color.black.opacity(dim * 0.85)],
                    center: .center,
                    startRadius: 90,
                    endRadius: 430
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

struct VeeexVideoBackdrop: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { VeeexPlayerView() }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

final class VeeexPlayerView: UIView {
    private let playerLayer = AVPlayerLayer()
    private var looper: AVPlayerLooper?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        backgroundColor = .black
        guard let url = Bundle.main.url(forResource: "veeex_bg", withExtension: "mp4") else { return }
        let queue = AVQueuePlayer()
        queue.isMuted = true
        looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
        playerLayer.player = queue
        playerLayer.videoGravity = .resizeAspectFill
        layer.addSublayer(playerLayer)
        queue.play()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
    }
}

// MARK: - Sonido

enum VeeexSound {
    private static var player: AVAudioPlayer?

    static func play(_ name: String, fallback: Bool = true) {
        activateSession()
        for ext in ["mp3", "m4a", "caf", "wav", "aiff"] {
            for resource in [name, "\(name).\(ext)"] {
                if let url = Bundle.main.url(
                    forResource: resource,
                    withExtension: ext,
                    subdirectory: "Patches"
                ) ?? Bundle.main.url(forResource: resource, withExtension: ext) {
                    player?.stop()
                    player = try? AVAudioPlayer(contentsOf: url)
                    player?.volume = 1.0
                    player?.play()
                    return
                }
            }
        }
        if fallback {
            AudioServicesPlaySystemSound(name == "on" ? 1104 : 1105)
        }
    }

    private static func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true, options: [])
    }
}

// MARK: - Juego

enum VeeexGame: String, CaseIterable, Identifiable {
    case normal
    case max

    var id: String { rawValue }
    var title: String { self == .max ? "FREE FIRE MAX" : "FREE FIRE NORMAL" }
    var detail: String { self == .max ? "com.dts.freefiremax" : "com.dts.freefireth" }
    var bundleID: String { self == .max ? "com.dts.freefiremax" : "com.dts.freefireth" }
    var scheme: String { self == .max ? "freefiremax://" : "freefire://" }
    var available: Bool { self == .normal }
}

// MARK: - Planes

enum VeeexTier: String, CaseIterable, Identifiable {
    case free, basic, premium

    var id: String { rawValue }
    var title: String { rawValue.uppercased() }

    var subtitle: String {
        switch self {
        case .free: return "3 funciones"
        case .basic: return "10 funciones"
        case .premium: return "18 funciones"
        }
    }

    var tint: Color {
        switch self {
        case .free: return VeeexTheme.holoAmarillo
        case .basic: return VeeexTheme.holoAzul
        case .premium: return VeeexTheme.holoRojo
        }
    }

    var palette: VeeexPalette {
        switch self {
        case .free:
            return VeeexPalette(
                accent: VeeexTheme.holoAmarillo,
                edge: VeeexTheme.amarilloEdge,
                chrome: VeeexTheme.chromeAmarillo
            )
        case .basic:
            return VeeexPalette(
                accent: VeeexTheme.holoAzul,
                edge: VeeexTheme.azulEdge,
                chrome: VeeexTheme.chromeAzul
            )
        case .premium:
            return VeeexPalette(
                accent: VeeexTheme.accent,
                edge: VeeexTheme.edge,
                chrome: VeeexTheme.chrome
            )
        }
    }

    var backgroundName: String { "veeex_bg_" + rawValue }
    var requiresKey: Bool { self != .free }

    var keyPlaceholder: String {
        switch self {
        case .free: return ""
        case .basic: return "VEEX-BASIC-XXXX-XXXX_XXXX"
        case .premium: return "VEEX-PREMIUM-XXXX-XXXX-XXXX"
        }
    }

    var aimNames: [String] {
        switch self {
        case .free:
            return ["aim_head"]
        case .basic:
            return ["aim_head", "aim_pecho", "aim_head_antena", "aim_pecho_antena"]
        case .premium:
            return VeeexAim.allCases.map(\.packageName)
        }
    }

    var holoNames: [String] {
        switch self {
        case .free:
            return ["holo_armas_verde", "holo_pj_verde"]
        case .basic:
            return ["holo_armas_amarillo", "holo_armas_azul", "holo_armas_rosa",
                    "holo_pj_amarillo", "holo_pj_azul", "holo_pj_rosa"]
        case .premium:
            return ["holo_armas_negro", "holo_armas_robo_rojo", "holo_armas_robo_azul",
                    "holo_armas_x_cian", "holo_armas_x_rosamorado",
                    "holo_pj_negro", "holo_pj_robo_rojo", "holo_pj_robo_azul",
                    "holo_pj_x_cian", "holo_pj_x_rosamorado"]
        }
    }
}

// MARK: - Lanzador

enum VeeexLauncher {
    static let botURL = "https://t.me/Brouhsresellers_bot"

    @discardableResult
    static func open(_ game: VeeexGame) -> Bool {
        if openWithWorkspace(bundleID: game.bundleID) { return true }
        if let url = URL(string: game.scheme) {
            UIApplication.shared.open(url)
            return true
        }
        return false
    }

    static func openBot() {
        if let url = URL(string: botURL) {
            UIApplication.shared.open(url)
        }
    }

    private static func openWithWorkspace(bundleID: String) -> Bool {
        guard let cls: AnyObject = NSClassFromString("LSApplicationWorkspace") else { return false }
        guard let workspace = cls.perform?(NSSelectorFromString("defaultWorkspace"))?
            .takeUnretainedValue() else { return false }
        _ = workspace.perform?(
            NSSelectorFromString("openApplicationWithBundleID:"),
            with: bundleID as NSString
        )
        return true
    }
}

// MARK: - Huella del dispositivo

enum VeeexHWID {
    private static let service = "com.lyvstoremx.veeex.hwid"
    private static let account = "device"

    static var value: String {
        let base = storedUUID() ?? createUUID()
        let vendor = UIDevice.current.identifierForVendor?.uuidString ?? ""
        let raw = [base, vendor, AppInfo.machineName].joined(separator: "|")
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func storedUUID() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var output: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &output) == errSecSuccess,
              let data = output as? Data,
              let value = String(data: data, encoding: .utf8) else { return nil }
        return value
    }

    private static func createUUID() -> String {
        let value = UUID().uuidString
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
        return value
    }
}

// MARK: - Estado remoto

enum VeeexState {
    static let base = "https://veeex-gate.lyvstoremxweb.workers.dev/state"
    static let defaultMessage = "Estamos actualizando VEEX. Vuelve en un rato."

    struct Info {
        let maintenance: Bool
        let message: String
        let minVersion: Int
    }

    static func fetch() async -> Info? {
        guard let url = URL(string: base + "?t=\(Int(Date().timeIntervalSince1970))") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(VeeexAuth.appVersion, forHTTPHeaderField: "x-app-version")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return nil
            }
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let flag = (body["maintenance"] as? Bool) ?? false
            let message = (body["message"] as? String) ?? ""
            let minVersion = (body["minVersion"] as? NSNumber)?.intValue ?? 0
            return Info(maintenance: flag, message: message, minVersion: minVersion)
        } catch {
            return nil
        }
    }
}

// MARK: - Servidor

enum VeeexAuth {
    static let endpoint = URL(string: "https://veeex-gate.lyvstoremxweb.workers.dev/validate")!
    static let adminEndpoint = "https://veeex-gate.lyvstoremxweb.workers.dev/admin"
    private static let secretParts = ["VEEX-A", "PP-K3", "X9"]
    static var appSecret: String { secretParts.joined() }
    static let appVersion = "6"

    struct Outcome {
        let ok: Bool
        let expiresAt: Double?
        let message: String
    }

    static func check(_ key: String) async -> Outcome {
        let normalized = VeeexKey.normalize(key)

        if VeeexKey.isMaster(normalized) {
            return Outcome(ok: true, expiresAt: 0, message: "")
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(appSecret, forHTTPHeaderField: "x-app-secret")
        request.setValue(appVersion, forHTTPHeaderField: "x-app-version")
        request.httpBody = try? JSONSerialization.data(
            withJSONObject: ["key": normalized, "hwid": VeeexHWID.value]
        )

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return Outcome(ok: false, expiresAt: nil, message: "Respuesta inválida")
            }
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if http.statusCode == 200, (body["ok"] as? Bool) == true {
                let expiry = ((body["expiresAt"] as? NSNumber)?.doubleValue ?? 0) / 1000
                return Outcome(ok: true, expiresAt: expiry, message: "")
            }
            return Outcome(ok: false, expiresAt: nil, message: reason(body["reason"] as? String))
        } catch {
            return Outcome(ok: false, expiresAt: nil, message: "Sin conexión")
        }
    }

    private static func reason(_ value: String?) -> String {
        switch value {
        case "unknown": return "Key inválida"
        case "expired": return "Key vencida"
        case "device_mismatch": return "Key en otro dispositivo"
        case "unauthorized": return "App no autorizada"
        case "outdated": return "Actualiza VEEX"
        default: return "No se pudo validar"
        }
    }
}

// MARK: - Soporte

enum VeeexSupport {
    static let rangeText = "iOS 17.0 a 27.3"

    static var isSupported: Bool {
        let v = AppInfo.versionTuple
        return ExploitSupportPolicy.isSupported(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
    }

    static var currentText: String { "iOS \(AppInfo.osVersion)" }
}

// MARK: - Keys

enum VeeexKey {
    private static let masterParts = ["LEVI-9F4", "K-2XQ7-", "R3MZ"]
    static var master: String { masterParts.joined() }

    private static let basicPattern = #"^VEEX-BASIC-[A-Z0-9]{4}-[A-Z0-9]{4}_[A-Z0-9]{4}$"#
    private static let premiumPattern = #"^VEEX-PREMIUM-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$"#
    private static let legacyPattern = #"^VEEX-[A-Z0-9]{4}-[A-Z0-9]{4}$"#

    static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func tier(of raw: String) -> VeeexTier? {
        let value = normalize(raw)
        if value.hasPrefix("VEEX-BASIC-") { return .basic }
        if value.hasPrefix("VEEX-PREMIUM-") { return .premium }
        if value.range(of: legacyPattern, options: .regularExpression) != nil { return .premium }
        return nil
    }

    static func isValidFormat(_ raw: String) -> Bool {
        let value = normalize(raw)
        if value == master { return true }
        if value.range(of: legacyPattern, options: .regularExpression) != nil { return true }
        guard let tier = tier(of: value) else { return false }
        let pattern = tier == .basic ? basicPattern : premiumPattern
        return value.range(of: pattern, options: .regularExpression) != nil
    }

    static func isMaster(_ raw: String) -> Bool {
        normalize(raw) == master
    }

    static func isActive(_ raw: String, expiry: Double, tier: VeeexTier) -> Bool {
        if tier == .free { return true }
        if isMaster(raw) { return true }
        guard isValidFormat(raw), self.tier(of: raw) == tier else { return false }
        if expiry <= 0 { return true }
        return expiry > Date().timeIntervalSince1970
    }

    static func remainingText(_ expiry: Double) -> String {
        if expiry <= 0 { return "Permanente" }
        let left = Int(expiry - Date().timeIntervalSince1970)
        if left <= 0 { return "Vencida" }
        let days = left / 86400
        let hours = (left % 86400) / 3600
        let minutes = (left % 3600) / 60
        let seconds = left % 60
        if days > 0 { return "\(days)d \(hours)h \(minutes)m" }
        return String(format: "%02dh %02dm %02ds", hours, minutes, seconds)
    }
}

// MARK: - Catálogo

enum VeeexAim: String, CaseIterable, Identifiable, Hashable {
    case head, drag, cuello, pecho
    case headAntena = "head_antena"
    case dragAntena = "drag_antena"
    case cuelloAntena = "cuello_antena"
    case pechoAntena = "pecho_antena"

    var id: String { rawValue }
    var hasAntenna: Bool { rawValue.hasSuffix("_antena") }
    var packageName: String { "aim_" + rawValue }

    var label: String {
        switch self {
        case .cuello, .cuelloAntena: return "Cuello"
        case .head, .headAntena: return "Cabeza"
        case .drag, .dragAntena: return "Drag"
        case .pecho, .pechoAntena: return "Pecho"
        }
    }

    var fullLabel: String { hasAntenna ? "\(label) con antena" : label }

    static var withoutAntenna: [VeeexAim] { [.head, .drag, .cuello, .pecho] }
    static var withAntenna: [VeeexAim] { [.headAntena, .dragAntena, .cuelloAntena, .pechoAntena] }
}

enum VeeexCatalog {
    static func label(for packageName: String) -> String {
        let base = packageName
            .replacingOccurrences(of: "holo_armas_", with: "")
            .replacingOccurrences(of: "holo_pj_", with: "")
        switch base {
        case "robo_azul": return "Azul"
        case "robo_rojo": return "Rojo"
        case "x_cian": return "Cian X"
        case "x_rosamorado": return "Rosa Morado X"
        case "verde": return "Verde"
        case "amarillo": return "Amarillo"
        case "azul": return "Azul"
        case "rosa": return "Rosa"
        case "negro": return "Negro"
        default: return base.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func isWeapon(_ packageName: String) -> Bool {
        packageName.hasPrefix("holo_armas_")
    }

    static func tint(for packageName: String) -> Color {
        let name = packageName.lowercased()
        if name.contains("robo_rojo") || name.hasSuffix("_rojo") { return VeeexTheme.holoRojo }
        if name.contains("cian") { return VeeexTheme.holoCian }
        if name.contains("verde") { return VeeexTheme.holoVerde }
        if name.contains("amarillo") { return VeeexTheme.holoAmarillo }
        if name.contains("azul") { return VeeexTheme.holoAzul }
        if name.contains("rosa") { return VeeexTheme.holoRosa }
        return VeeexTheme.holoNegro
    }
}

enum VeeexError: LocalizedError {
    case missingPackage(String)
    case nothingSelected

    var errorDescription: String? {
        switch self {
        case .missingPackage(let name):
            return "Falta el parche \(name) en el teléfono."
        case .nothingSelected:
            return "Selecciona al menos una opción."
        }
    }
}

// MARK: - Composición

enum VeeexComposer {
    static let packagePassword = "9"
    static let projectID = UUID(uuidString: "5A9C41E7-2D63-4F10-9B84-7C1E2A3D4F60")!
    private static var prewarmed = false

    static var allPackageNames: [String] {
        var seen = Set<String>()
        var names: [String] = []
        for tier in VeeexTier.allCases {
            for name in tier.aimNames + tier.holoNames where seen.insert(name).inserted {
                names.append(name)
            }
        }
        return names
    }

    static func has(_ name: String) -> Bool {
        VeeexPackages.has(name)
    }

    static func packageURL(_ name: String) throws -> URL {
        let url = VeeexPackages.fileURL(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw VeeexError.missingPackage(name)
        }
        return url
    }

    static func prewarm() {
        guard !prewarmed else { return }
        prewarmed = true
        for name in allPackageNames {
            guard let url = try? packageURL(name),
                  let data = try? Data(contentsOf: url),
                  let summary = try? PatchPackageCodec.inspect(data) else { continue }
            if let cached = try? PatchKeyStore.load(for: summary), cached != nil { continue }
            guard let unlocked = try? PatchPackageCodec.decode(data, password: packagePassword)
            else { continue }
            try? PatchKeyStore.store(unlocked.contentKey, for: summary)
        }
    }

    static func build(aim: VeeexAim?, holos: Set<String>, game: VeeexGame) throws -> PatchProject {
        var names: [String] = []
        if let aim { names.append(aim.packageName) }
        names.append(contentsOf: allPackageNames.filter { holos.contains($0) })
        guard !names.isEmpty else { throw VeeexError.nothingSelected }

        var directories: [PatchDirectory] = []
        var rules: [PatchRule] = []
        var seenTargets = Set<String>()

        for name in names {
            let data = try Data(contentsOf: try packageURL(name))
            let summary = try PatchPackageCodec.inspect(data)

            let contentKey: Data
            if let cached = try PatchKeyStore.load(for: summary) {
                contentKey = cached
            } else {
                let unlocked = try PatchPackageCodec.decode(data, password: packagePassword)
                try PatchKeyStore.store(unlocked.contentKey, for: summary)
                contentKey = unlocked.contentKey
            }

            let decoded = try PatchPackageCodec.decode(data, contentKey: contentKey)

            for directory in decoded.project.directories {
                let target = "D\0\(game.bundleID)\0\(directory.relativePath)"
                guard seenTargets.insert(target).inserted else { continue }
                directories.append(PatchDirectory(
                    bundleID: game.bundleID,
                    relativePath: directory.relativePath
                ))
            }

            for rule in decoded.project.rules {
                let target = "R\0\(game.bundleID)\0\(rule.relativePath)"
                guard seenTargets.insert(target).inserted else { continue }
                rules.append(PatchRule(
                    bundleID: game.bundleID,
                    relativePath: rule.relativePath,
                    replacementFilename: rule.replacementFilename,
                    replacementData: rule.replacementData
                ))
            }
        }

        let project = PatchProject(
            id: projectID,
            name: "VEEX",
            author: "lyvstoremx",
            directories: directories,
            rules: rules
        )
        try PatchPackageCodec.validate(project)
        return project
    }
}

// MARK: - Ejecución

enum VeeexRunner {
    static func activeReceipt() -> PatchTransactionReceipt? {
        DevicePatchService.latestReceipt(projectID: VeeexComposer.projectID)
    }

    static func restore(_ receipt: PatchTransactionReceipt) throws {
        do {
            try DevicePatchService.restore(receipt: receipt)
        } catch PatchPackageError.restoreTargetsChanged(_) {
            try DevicePatchService.restore(receipt: receipt, allowChangedTargets: true)
        }
    }

    static func apply(aim: VeeexAim?, holos: Set<String>, game: VeeexGame) throws {
        guard VeeexGate.valid else { throw VeeexNetError.session }
        if let receipt = activeReceipt() { try restore(receipt) }
        let project = try VeeexComposer.build(aim: aim, holos: holos, game: game)
        _ = try DevicePatchService.apply(project: project)
    }

    static func restoreActive() throws {
        guard let receipt = activeReceipt() else { return }
        try restore(receipt)
    }
}

// MARK: - Piezas compartidas

struct VeeexLogo: View {
    var compact = false
    var chrome: LinearGradient = VeeexTheme.chrome
    var glow: Color = VeeexTheme.accent
    @State private var shimmer = false

    var body: some View {
        VStack(spacing: compact ? 4 : 10) {
            Text("BY LEVI")
                .font(.system(size: 8, weight: .semibold))
                .tracking(3.5)
                .foregroundStyle(glow.opacity(0.7))

            HStack(alignment: .center, spacing: 8) {
                Text("VEEX")
                    .font(.system(size: compact ? 26 : 42, weight: .black, design: .rounded))
                    .italic()
                    .foregroundStyle(chrome)
                    .overlay {
                        LinearGradient(
                            colors: [.clear, Color.white.opacity(0.85), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: compact ? 26 : 42)
                        .offset(x: shimmer ? 52 : -52)
                        .blendMode(.plusLighter)
                        .mask(
                            Text("VEEX")
                                .font(.system(size: compact ? 26 : 42, weight: .black, design: .rounded))
                                .italic()
                        )
                    }
                    .shadow(color: glow.opacity(0.85), radius: compact ? 9 : 20)

                Text("0.3")
                    .font(.system(size: compact ? 9 : 12, weight: .heavy))
                    .tracking(1)
                    .foregroundStyle(glow)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .overlay(Capsule().stroke(glow.opacity(0.85), lineWidth: 1))
            }
        }
        .onAppear {
            withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: false)) {
                shimmer = true
            }
        }
    }
}

struct VeeexContacts: View {
    var tint: Color = VeeexTheme.accent
    var edge: Color = VeeexTheme.edge

    var body: some View {
        HStack(spacing: 8) {
            chip(icon: "paperplane.fill", title: "Contacto", url: "https://t.me/levibrouh")
            chip(icon: "megaphone.fill", title: "Canal", url: "https://t.me/levibrouhs")
        }
    }

    private func chip(icon: String, title: String, url: String) -> some View {
        Button {
            if let target = URL(string: url) {
                UIApplication.shared.open(target)
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(VeeexTheme.silver)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(VeeexTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(edge.opacity(0.45), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

struct VeeexSupportBadge: View {
    let supported: Bool
    let detail: String

    var body: some View {
        let tint = supported ? VeeexTheme.soportado : VeeexTheme.bad
        return HStack(spacing: 7) {
            Image(systemName: supported ? "checkmark.seal.fill" : "xmark.seal.fill")
                .font(.system(size: 12))
                .foregroundStyle(tint)
            Text(supported ? "iOS SOPORTADO" : "iOS NO SOPORTADO")
                .font(.system(size: 10, weight: .black))
                .tracking(1.3)
                .foregroundStyle(tint)
            Spacer(minLength: 6)
            Text(detail)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(tint.opacity(0.85))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(VeeexTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(tint.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: tint.opacity(0.25), radius: 8)
    }
}

struct VeeexSection<Content: View>: View {
    let title: String
    let subtitle: String?
    let tint: Color
    let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        tint: Color = VeeexTheme.accent,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                    .shadow(color: tint.opacity(0.95), radius: 7)
                Text(title)
                    .font(.system(size: 13, weight: .black))
                    .tracking(1.3)
                    .foregroundStyle(tint)
                    .shadow(color: tint.opacity(0.5), radius: 6)
                Spacer()
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(VeeexTheme.textSecondary)
                }
            }
            VStack(alignment: .leading, spacing: 2) { content }
                .padding(12)
                .background(
                    LinearGradient(
                        colors: [tint.opacity(0.16), VeeexTheme.surface],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(tint.opacity(0.40), lineWidth: 1)
                )
                .shadow(color: tint.opacity(0.18), radius: 14)
        }
    }
}

struct VeeexCountdown: View {
    let expiry: Double
    var size: CGFloat = 11
    var tint: Color = VeeexTheme.good

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { _ in
            Text(VeeexKey.remainingText(expiry))
                .font(.system(size: size, weight: .bold, design: .monospaced))
                .foregroundStyle(expiry <= 0 ? tint : VeeexTheme.silver)
        }
    }
}

// MARK: - Splash

struct VeeexSplashView: View {
    @State private var pulse = false

    private var splash: UIImage? { VeeexAssets.image("veeex_splash") }

    var body: some View {
        ZStack {
            VeeexTheme.background.ignoresSafeArea()

            if let splash {
                GeometryReader { geo in
                    Image(uiImage: splash)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: 30)
                        .opacity(0.6)
                        .clipped()

                    Image(uiImage: splash)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                .ignoresSafeArea()
            }

            LinearGradient(
                colors: [
                    Color.black.opacity(0.60),
                    Color.black.opacity(0.24),
                    Color.black.opacity(0.85)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 16) {
                Spacer()

                VeeexLogo()
                    .scaleEffect(pulse ? 1.05 : 0.96)
                    .shadow(color: VeeexTheme.accent.opacity(pulse ? 0.85 : 0.25), radius: 30)
                    .animation(
                        .easeInOut(duration: 1.15).repeatForever(autoreverses: true),
                        value: pulse
                    )

                Text("BIENVENIDO A VEEX")
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(3.2)
                    .foregroundStyle(VeeexTheme.silver)
                    .multilineTextAlignment(.center)

                Text("BY LEVI")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(4.5)
                    .foregroundStyle(VeeexTheme.edge)

                Text("CARGANDO…")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(3.5)
                    .foregroundStyle(VeeexTheme.accent)

                ProgressView()
                    .tint(VeeexTheme.accent)
                    .scaleEffect(0.8)

                Spacer()

                VeeexSupportBadge(
                    supported: VeeexSupport.isSupported,
                    detail: "\(VeeexSupport.currentText) · \(VeeexSupport.rangeText)"
                )
                .padding(.bottom, 26)
            }
            .padding(.horizontal, 24)
        }
        .onAppear { pulse = true }
    }
}

// MARK: - No soportado

struct VeeexUnsupportedView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 50)
                VeeexLogo()

                VStack(spacing: 10) {
                    Image(systemName: "xmark.seal.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(VeeexTheme.bad)
                    Text("iOS NO SOPORTADO")
                        .font(.system(size: 18, weight: .black))
                        .tracking(2)
                        .foregroundStyle(VeeexTheme.bad)
                    Text("Tu \(VeeexSupport.currentText) no está en el rango")
                        .font(.footnote)
                        .foregroundStyle(VeeexTheme.textSecondary)
                    Text("Soportado: \(VeeexSupport.rangeText)")
                        .font(.footnote)
                        .foregroundStyle(VeeexTheme.silver)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .background(VeeexTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(VeeexTheme.bad.opacity(0.4), lineWidth: 1)
                )

                VeeexContacts()
                Spacer(minLength: 20)
            }
            .padding(22)
        }
        .background(VeeexBackdrop())
    }
}

// MARK: - Mantenimiento

struct VeeexMaintenanceView: View {
    let message: String
    var onRetry: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 44)
                VeeexLogo()

                VStack(spacing: 10) {
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(VeeexTheme.accent)
                        .shadow(color: VeeexTheme.accent.opacity(0.8), radius: 20)
                    Text("MANTENIMIENTO")
                        .font(.system(size: 17, weight: .black))
                        .tracking(2)
                        .foregroundStyle(VeeexTheme.chrome)
                    Text(message)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(VeeexTheme.textSecondary)
                        .padding(.horizontal, 6)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .background(VeeexTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(VeeexTheme.edge.opacity(0.55), lineWidth: 1)
                )

                Button {
                    if let url = URL(string: "https://t.me/levibrouhs") {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "megaphone.fill")
                            .font(.system(size: 12))
                        Text("IR AL CANAL")
                            .font(.system(size: 13, weight: .bold))
                            .tracking(1.5)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(VeeexTheme.surfaceHigh)
                    .foregroundStyle(VeeexTheme.silver)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(VeeexTheme.edge.opacity(0.7), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                Button(action: onRetry) {
                    Text("REINTENTAR")
                        .font(.system(size: 12, weight: .bold))
                        .tracking(1.6)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.white.opacity(0.05))
                        .foregroundStyle(VeeexTheme.textSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 20)
            }
            .padding(22)
        }
        .background(VeeexBackdrop())
    }
}

// MARK: - Versión vieja

struct VeeexOutdatedView: View {
    var onRetry: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 44)
                VeeexLogo()

                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(VeeexTheme.accent)
                        .shadow(color: VeeexTheme.accent.opacity(0.8), radius: 20)
                    Text("ACTUALIZA VEEX")
                        .font(.system(size: 17, weight: .black))
                        .tracking(2)
                        .foregroundStyle(VeeexTheme.chrome)
                    Text("Esta copia ya no sirve. Baja la última versión del canal y vuelve a instalar.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(VeeexTheme.textSecondary)
                        .padding(.horizontal, 6)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .background(VeeexTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(VeeexTheme.accent.opacity(0.55), lineWidth: 1)
                )

                Button {
                    if let url = URL(string: "https://t.me/levibrouhs") {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "megaphone.fill")
                            .font(.system(size: 12))
                        Text("IR AL CANAL")
                            .font(.system(size: 13, weight: .bold))
                            .tracking(1.5)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(VeeexTheme.chrome)
                    .foregroundStyle(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: VeeexTheme.accent.opacity(0.6), radius: 18)
                }
                .buttonStyle(.plain)

                Button(action: onRetry) {
                    Text("REINTENTAR")
                        .font(.system(size: 12, weight: .bold))
                        .tracking(1.6)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.white.opacity(0.05))
                        .foregroundStyle(VeeexTheme.textSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 20)
            }
            .padding(22)
        }
        .background(VeeexBackdrop())
    }
}

// MARK: - Raíz

struct VeeexRootView: View {
    @AppStorage("veeex.key") private var storedKey = ""
    @AppStorage("veeex.expiry") private var expiryStamp = 0.0
    @AppStorage("veeex.tier") private var tierRaw = ""
    @State private var showKeyScreen = false
    @State private var showSplash = true
    @State private var maintenance: String?
    @State private var outdated = false
    @State private var game: VeeexGame?
    @Environment(\.scenePhase) private var scenePhase

    private var tier: VeeexTier? { VeeexTier(rawValue: tierRaw) }

    private var isAdmin: Bool { VeeexKey.isMaster(storedKey) }

    private var appVersionNumber: Int {
        Int(VeeexAuth.appVersion) ?? 0
    }

    private var activeTint: Color { tier?.palette.accent ?? VeeexTheme.accent }

    private func unlocked(_ tier: VeeexTier) -> Bool {
        guard VeeexGate.valid else { return false }
        guard tier.requiresKey else { return true }
        return VeeexKey.isActive(storedKey, expiry: expiryStamp, tier: tier)
    }

    var body: some View {
        ZStack {
            if showSplash {
                VeeexSplashView()
                    .transition(.opacity)
            } else if !VeeexSupport.isSupported {
                VeeexUnsupportedView()
            } else if let maintenance, !isAdmin {
                VeeexMaintenanceView(
                    message: maintenance,
                    onRetry: { Task { await checkState() } }
                )
            } else if outdated && !isAdmin && !showKeyScreen {
                VeeexOutdatedView(onRetry: { Task { await checkState() } })
            } else if game == nil {
                VeeexGamePickerView(
                    onPick: { picked in
                        game = picked
                        VeeexSound.play("on")
                    },
                    onSignOut: signOut
                )
            } else if tier == nil {
                VeeexTierPickerView(
                    onPick: { picked in
                        tierRaw = picked.rawValue
                        if !unlocked(picked) {
                            showKeyScreen = true
                        }
                        VeeexSound.play("on")
                    },
                    onChangeGame: {
                        game = nil
                        tierRaw = ""
                    }
                )
            } else if let current = tier, showKeyScreen || !unlocked(current) {
                VeeexKeyView(
                    tier: current,
                    storedKey: storedKey,
                    expiry: expiryStamp,
                    onSave: save,
                    onDelete: delete,
                    onEnter: enter,
                    onBack: {
                        tierRaw = ""
                        showKeyScreen = false
                    }
                )
            } else if let current = tier {
                VeeexMenuView(
                    tier: current,
                    game: game ?? .normal,
                    onChangeGame: {
                        game = nil
                        tierRaw = ""
                    },
                    onSettings: { showKeyScreen = true },
                    onSignOut: signOut
                )
            }
        }
        .tint(activeTint)
        .preferredColorScheme(.dark)
        .task { await boot() }
        .onChange(of: scenePhase) { phase in
            guard phase == .active, !showSplash else { return }
            Task {
                await checkState()
                await revalidate()
            }
        }
    }

    private func boot() async {
        VeeexSound.play("voz.bienvenida", fallback: false)
        let info = await VeeexState.fetch()
        try? await Task.sleep(nanoseconds: 2_200_000_000)
        withAnimation(.easeInOut(duration: 0.35)) { showSplash = false }
        if let info {
            outdated = info.minVersion > appVersionNumber
            if info.maintenance {
                maintenance = info.message.isEmpty ? VeeexState.defaultMessage : info.message
            }
        }
        await revalidate()
    }

    private func checkState() async {
        guard let info = await VeeexState.fetch() else { return }
        await MainActor.run {
            outdated = info.minVersion > appVersionNumber
            maintenance = info.maintenance
                ? (info.message.isEmpty ? VeeexState.defaultMessage : info.message)
                : nil
        }
    }

    private func revalidate() async {
        guard let current = tier else { return }

        guard !storedKey.isEmpty else {
            _ = await VeeexGate.open(key: "", tier: current)
            return
        }

        if VeeexKey.isMaster(storedKey) {
            _ = await VeeexGate.open(key: storedKey, tier: current)
            return
        }

        let outcome = await VeeexAuth.check(storedKey)
        if outcome.ok {
            if let expiry = outcome.expiresAt {
                await MainActor.run { expiryStamp = expiry }
            }
            _ = await VeeexGate.open(key: storedKey, tier: current)
            return
        }

        guard outcome.message != "Sin conexión", outcome.message != "Actualiza VEEX" else { return }
        await MainActor.run {
            delete()
            if current.requiresKey { showKeyScreen = true }
        }
    }

    private func save(_ key: String, _ expiry: Double) {
        storedKey = key
        expiryStamp = expiry
        showKeyScreen = false
    }

    private func delete() {
        storedKey = ""
        expiryStamp = 0
        VeeexGate.clear()
    }

    private func enter() {
        showKeyScreen = false
    }

    private func signOut() {
        delete()
        VeeexPackages.clear()
        tierRaw = ""
        game = nil
        showKeyScreen = false
    }
}

// MARK: - Keys

struct VeeexKeyView: View {
    var tier: VeeexTier
    var storedKey: String
    var expiry: Double
    var onSave: (String, Double) -> Void
    var onDelete: () -> Void
    var onEnter: () -> Void
    var onBack: () -> Void

    @State private var key = ""
    @State private var error: String?
    @State private var busy = false

    private var palette: VeeexPalette { tier.palette }

    private var hasStored: Bool { !storedKey.isEmpty }

    private var storedMatchesTier: Bool {
        VeeexKey.isMaster(storedKey) || VeeexKey.tier(of: storedKey) == tier
    }

    private var storedActive: Bool {
        hasStored && storedMatchesTier && VeeexKey.isActive(storedKey, expiry: expiry, tier: tier)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Button {
                        onBack()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .bold))
                            Text("PLANES")
                                .font(.system(size: 10, weight: .bold))
                                .tracking(1.2)
                        }
                        .foregroundStyle(palette.accent.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }

                Spacer(minLength: 6)

                VeeexLogo(compact: true, chrome: palette.chrome, glow: palette.accent)

                Text("PLAN \(tier.title)")
                    .font(.system(size: 14, weight: .black))
                    .tracking(2.4)
                    .foregroundStyle(palette.chrome)
                    .shadow(color: palette.accent.opacity(0.7), radius: 10)

                if tier.requiresKey {
                    if hasStored && storedMatchesTier {
                        savedPanel
                    } else {
                        editor
                    }
                } else {
                    freePanel
                }

                VeeexContacts(tint: palette.accent, edge: palette.edge)
                Spacer(minLength: 20)
            }
            .padding(22)
        }
        .background(VeeexBackdrop(tier: tier, dim: 0.68))
        .scrollDismissesKeyboard(.interactively)
        .onAppear { key = storedKey }
    }

    private var freePanel: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.open.fill")
                .font(.system(size: 30))
                .foregroundStyle(palette.accent)
                .shadow(color: palette.accent.opacity(0.7), radius: 12)
            Text("Este plan no necesita key.")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(VeeexTheme.silver)
            Text("3 funciones desbloqueadas.")
                .font(.system(size: 10))
                .foregroundStyle(VeeexTheme.textSecondary)
                .multilineTextAlignment(.center)

            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(VeeexTheme.bad)
            }

            Button(action: openFree) {
                HStack(spacing: 8) {
                    if busy { ProgressView().tint(.black) }
                    Text("ENTRAR")
                        .font(.system(size: 14, weight: .black))
                        .tracking(2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(palette.chrome)
                .foregroundStyle(.black)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .shadow(color: palette.accent.opacity(0.6), radius: 16)
            }
            .buttonStyle(.plain)
            .disabled(busy)
        }
        .padding(16)
        .background(VeeexTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(palette.accent.opacity(0.45), lineWidth: 1)
        )
    }

    private var savedPanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(VeeexTheme.surfaceHigh)
                        .frame(width: 34, height: 34)
                    Image(systemName: VeeexKey.isMaster(storedKey) ? "crown.fill" : "person.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(palette.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(VeeexKey.isMaster(storedKey) ? "MASTER" : storedKey)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(VeeexTheme.silver)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("PERFIL")
                        .font(.system(size: 8, weight: .heavy))
                        .tracking(1.4)
                        .foregroundStyle(palette.edge)
                }
                Spacer()
            }

            HStack(spacing: 6) {
                Text(VeeexKey.isMaster(storedKey) ? "Permanente" : (storedActive ? "Vence en" : "Vencida"))
                    .font(.system(size: 10))
                    .foregroundStyle(VeeexTheme.textSecondary)
                if !VeeexKey.isMaster(storedKey) {
                    VeeexCountdown(expiry: expiry, tint: palette.accent)
                }
                Spacer()
            }

            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(VeeexTheme.bad)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                if storedActive {
                    Button(action: openStored) {
                        HStack(spacing: 8) {
                            if busy { ProgressView().tint(.black) }
                            Text("ENTRAR")
                                .font(.system(size: 14, weight: .black))
                                .tracking(2)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(palette.chrome)
                        .foregroundStyle(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .shadow(color: palette.accent.opacity(0.6), radius: 16)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }

                Button(action: onDelete) {
                    Text("ELIMINAR KEY")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(VeeexTheme.surfaceHigh)
                        .foregroundStyle(VeeexTheme.bad)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(VeeexTheme.bad.opacity(0.55), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(VeeexTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(palette.accent.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: palette.accent.opacity(0.2), radius: 14)
    }

    private var editor: some View {
        VStack(spacing: 10) {
            TextField(tier.keyPlaceholder, text: $key)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(VeeexTheme.silver)
                .padding(14)
                .background(VeeexTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(palette.accent.opacity(0.65), lineWidth: 1)
                )
                .shadow(color: palette.accent.opacity(0.25), radius: 10)
                .onChange(of: key) { newValue in
                    let normalized = VeeexKey.normalize(newValue)
                    if normalized != newValue { key = normalized }
                    error = nil
                }

            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(VeeexTheme.bad)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                Button(action: save) {
                    HStack(spacing: 8) {
                        if busy { ProgressView().tint(.black) }
                        Text("GUARDAR KEY")
                            .font(.system(size: 13, weight: .black))
                            .tracking(1.4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(palette.chrome)
                    .foregroundStyle(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: palette.accent.opacity(0.6), radius: 18)
                }
                .buttonStyle(.plain)
                .disabled(busy)

                Button(action: onDelete) {
                    Text("ELIMINAR")
                        .font(.system(size: 12, weight: .bold))
                        .tracking(1.2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(VeeexTheme.surfaceHigh)
                        .foregroundStyle(VeeexTheme.bad)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(VeeexTheme.bad.opacity(0.55), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }

            Text("Key \(tier.title): \(tier.keyPlaceholder)")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(VeeexTheme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func openFree() {
        busy = true
        error = nil
        Task {
            let reply = await VeeexGate.open(key: "", tier: .free)
            await MainActor.run {
                busy = false
                if reply.ok {
                    onEnter()
                } else {
                    error = reply.message
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                }
            }
        }
    }

    private func openStored() {
        busy = true
        error = nil
        Task {
            let reply = await VeeexGate.open(key: storedKey, tier: tier)
            await MainActor.run {
                busy = false
                if reply.ok {
                    onEnter()
                } else {
                    error = reply.message
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                }
            }
        }
    }

    private func save() {
        let value = VeeexKey.normalize(key)

        guard VeeexKey.isValidFormat(value) else {
            error = "Formato inválido"
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }

        if !VeeexKey.isMaster(value), VeeexKey.tier(of: value) != tier {
            error = "Esta key es de otro plan"
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }

        busy = true
        error = nil
        Task {
            var stamp: Double = 0
            if !VeeexKey.isMaster(value) {
                let outcome = await VeeexAuth.check(value)
                guard outcome.ok else {
                    await MainActor.run {
                        busy = false
                        error = outcome.message
                        UINotificationFeedbackGenerator().notificationOccurred(.error)
                    }
                    return
                }
                stamp = outcome.expiresAt ?? 0
            }

            let reply = await VeeexGate.open(key: value, tier: tier)
            await MainActor.run {
                busy = false
                if reply.ok {
                    onSave(value, stamp)
                } else {
                    error = reply.message
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                }
            }
        }
    }
}

// MARK: - Selector de juego

struct VeeexGamePickerView: View {
    var onPick: (VeeexGame) -> Void
    var onSignOut: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button("Salir", action: onSignOut)
                        .font(.footnote)
                        .foregroundStyle(VeeexTheme.textSecondary)
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("SELECCIONA JUEGO")
                        .font(.system(size: 20, weight: .black))
                        .tracking(1.8)
                        .foregroundStyle(VeeexTheme.chrome)
                        .shadow(color: VeeexTheme.accent.opacity(0.55), radius: 12)
                    Text("Los parches son distintos para cada versión.")
                        .font(.system(size: 10))
                        .foregroundStyle(VeeexTheme.textSecondary)
                }
                .padding(.top, 4)

                ForEach(VeeexGame.allCases) { option in
                    card(option)
                }

                VeeexContacts()
                    .padding(.top, 6)

                Spacer(minLength: 20)
            }
            .padding(20)
        }
        .background(VeeexBackdrop(imageName: "veeex_splash", dim: 0.58))
    }

    private func card(_ option: VeeexGame) -> some View {
        Button {
            guard option.available else { return }
            onPick(option)
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(option.available ? VeeexTheme.accent.opacity(0.22) : Color.white.opacity(0.05))
                    .frame(width: 42, height: 42)
                    .overlay(
                        Image(systemName: "flame.fill")
                            .foregroundStyle(option.available ? VeeexTheme.accent : VeeexTheme.textSecondary)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(option.title)
                        .font(.system(size: 14, weight: .black))
                        .tracking(0.8)
                        .foregroundStyle(option.available ? VeeexTheme.silver : VeeexTheme.textSecondary)
                    Text(option.detail)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(VeeexTheme.textSecondary)
                }

                Spacer()

                if option.available {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(VeeexTheme.accent)
                } else {
                    Text("PRÓXIMAMENTE")
                        .font(.system(size: 8, weight: .heavy))
                        .tracking(1.2)
                        .foregroundStyle(VeeexTheme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .overlay(
                            Capsule().stroke(VeeexTheme.edge.opacity(0.7), lineWidth: 1)
                        )
                }
            }
            .padding(14)
            .background(
                LinearGradient(
                    colors: [
                        option.available ? VeeexTheme.accent.opacity(0.16) : Color.white.opacity(0.03),
                        VeeexTheme.surface.opacity(0.92)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(
                        option.available ? VeeexTheme.accent.opacity(0.6) : VeeexTheme.edge.opacity(0.30),
                        lineWidth: 1
                    )
            )
            .shadow(color: option.available ? VeeexTheme.accent.opacity(0.22) : .clear, radius: 14)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Planes

struct VeeexTierPickerView: View {
    var onPick: (VeeexTier) -> Void
    var onChangeGame: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button("Cambiar juego", action: onChangeGame)
                    .font(.footnote)
                    .foregroundStyle(VeeexTheme.silver.opacity(0.8))

                VStack(alignment: .leading, spacing: 5) {
                    Text("ELIGE TU PLAN")
                        .font(.system(size: 22, weight: .black))
                        .tracking(1.6)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    VeeexTheme.holoAmarillo,
                                    VeeexTheme.holoAzul,
                                    VeeexTheme.holoRojo
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .shadow(color: VeeexTheme.accent.opacity(0.5), radius: 12)
                    Text("Cada plan desbloquea parches distintos.")
                        .font(.system(size: 10))
                        .foregroundStyle(VeeexTheme.silver.opacity(0.75))
                }
                .padding(.top, 2)

                ForEach(VeeexTier.allCases) { tier in
                    card(tier)
                }

                VeeexContacts()
                    .padding(.top, 6)

                Spacer(minLength: 20)
            }
            .padding(20)
        }
        .background(VeeexBackdrop(imageName: "veeex_splash", dim: 0.55))
    }

    private func card(_ tier: VeeexTier) -> some View {
        let palette = tier.palette
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            onPick(tier)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(tier.title)
                        .font(.system(size: 16, weight: .black))
                        .tracking(1.8)
                        .foregroundStyle(palette.chrome)
                        .shadow(color: palette.accent.opacity(0.55), radius: 10)
                    Spacer()
                    Image(systemName: tier.requiresKey ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.accent)
                        .shadow(color: palette.accent.opacity(0.6), radius: 8)
                }

                Text(tier.subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(VeeexTheme.silver.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    Circle()
                        .fill(palette.accent)
                        .frame(width: 5, height: 5)
                        .shadow(color: palette.accent.opacity(0.9), radius: 6)
                    Text(tier.requiresKey ? "REQUIERE KEY" : "SIN KEY")
                        .font(.system(size: 8, weight: .heavy))
                        .tracking(1.3)
                        .foregroundStyle(palette.accent)
                }
            }
            .padding(16)
            .background(
                LinearGradient(
                    colors: [
                        palette.accent.opacity(0.20),
                        VeeexTheme.background.opacity(0.92)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(palette.accent.opacity(0.7), lineWidth: 1)
            )
            .shadow(color: palette.accent.opacity(0.30), radius: 16)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Menú

enum VeeexTab: String, CaseIterable, Identifiable {
    case armas, personaje, aim, antena

    var id: String { rawValue }

    var title: String {
        switch self {
        case .armas: return "HOLOGRAMAS ARMAS"
        case .personaje: return "HOLOGRAMAS PJ"
        case .aim: return "AIMBOT"
        case .antena: return "AIMBOT ANTENA"
        }
    }

    var short: String {
        switch self {
        case .armas: return "ARMAS"
        case .personaje: return "PJ"
        case .aim: return "AIMBOT"
        case .antena: return "ANTENA"
        }
    }

    var subtitle: String {
        switch self {
        case .armas, .personaje: return "uno a la vez"
        case .aim: return "solo uno a la vez"
        case .antena: return "reemplaza al anterior"
        }
    }
}

struct VeeexMenuView: View {
    let tier: VeeexTier
    let game: VeeexGame
    var onChangeGame: () -> Void
    var onSettings: () -> Void
    var onSignOut: () -> Void

    @AppStorage("veeex.key") private var storedKey = ""
    @AppStorage("veeex.expiry") private var expiryStamp = 0.0
    @AppStorage("veeex.aim") private var aimRaw = ""
    @AppStorage("veeex.holo") private var holoRaw = ""

    @State private var tab: VeeexTab = .armas
    @State private var syncing = false
    @State private var queued = false
    @State private var errorText: String?
    @State private var applied = false
    @State private var showDone = false
    @State private var showSettings = false
    @State private var syncTask: Task<Void, Never>?

    @State private var conflict: String?
    @State private var pendingAim: VeeexAim?
    @State private var pendingHolo: String?
    @State private var removing = false
    @State private var glow = false

    @State private var loading = true
    @State private var loadError: String?

    private var palette: VeeexPalette { tier.palette }
    private var aim: VeeexAim? { VeeexAim(rawValue: aimRaw) }

    private var holos: Set<String> {
        Set(holoRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }

    private var hasSelection: Bool { aim != nil || !holos.isEmpty }

    private var weaponActive: String? { holos.first(where: VeeexCatalog.isWeapon) }
    private var pjActive: String? { holos.first(where: { !VeeexCatalog.isWeapon($0) }) }

    private func holosFor(_ prefix: String) -> [String] {
        tier.holoNames.filter { $0.hasPrefix(prefix) && VeeexComposer.has($0) }
    }

    private var armasNames: [String] { holosFor("holo_armas_") }
    private var pjNames: [String] { holosFor("holo_pj_") }

    private func aims(antena: Bool) -> [VeeexAim] {
        tier.aimNames
            .filter { $0.hasSuffix("_antena") == antena && VeeexComposer.has($0) }
            .compactMap { VeeexAim(rawValue: String($0.dropFirst(4))) }
    }

    private var availableTabs: [VeeexTab] {
        VeeexTab.allCases.filter { item in
            switch item {
            case .armas: return !armasNames.isEmpty
            case .personaje: return !pjNames.isEmpty
            case .aim: return !aims(antena: false).isEmpty
            case .antena: return !aims(antena: true).isEmpty
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    profileCard
                    statusBar

                    if let loadError {
                        errorCard(loadError)
                    }

                    if !loading {
                        tabBar

                        VeeexSection(title: tab.title, subtitle: tab.subtitle, tint: palette.accent) {
                            switch tab {
                            case .armas:
                                ForEach(armasNames, id: \.self) { name in
                                    holoRow(name, "Armas " + VeeexCatalog.label(for: name),
                                            VeeexCatalog.tint(for: name), weapon: true)
                                }
                            case .personaje:
                                ForEach(pjNames, id: \.self) { name in
                                    holoRow(name, "Personaje " + VeeexCatalog.label(for: name),
                                            VeeexCatalog.tint(for: name), weapon: false)
                                }
                            case .aim:
                                ForEach(aims(antena: false)) { option in
                                    aimRow(option)
                                }
                            case .antena:
                                ForEach(aims(antena: true)) { option in
                                    aimRow(option)
                                }
                            }
                        }

                        if hasSelection {
                            Button(action: clearAll) {
                                Text("QUITAR TODO")
                                    .font(.system(size: 12, weight: .black))
                                    .tracking(1.6)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(VeeexTheme.surface)
                                    .foregroundStyle(VeeexTheme.silver)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(VeeexTheme.bad.opacity(0.6), lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VeeexContacts(tint: palette.accent, edge: palette.edge)

                    Text("Cierra el juego antes de tocar un parche.")
                        .font(.system(size: 10))
                        .foregroundStyle(VeeexTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .padding(20)
                .padding(.bottom, 6)
            }
            .background(VeeexBackdrop(tier: tier, dim: 0.70))
            .overlay(alignment: .top) {
                if showDone { doneBadge }
            }
            .overlay {
                if loading { loadingCover }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { dock }
            .onAppear {
                withAnimation(.easeInOut(duration: 1.9).repeatForever(autoreverses: true)) {
                    glow = true
                }
                Task { await loadPackages() }
            }
            .alert("Un parche por grupo", isPresented: Binding(
                get: { conflict != nil },
                set: { if !$0 { clearConflict() } }
            )) {
                Button("Cambiar") { applyPending() }
                Button("Cancelar", role: .cancel) { clearConflict() }
            } message: {
                Text(conflict ?? "")
            }
            .alert("Error", isPresented: Binding(
                get: { errorText != nil },
                set: { if !$0 { errorText = nil } }
            )) {
                Button("Cerrar", role: .cancel) { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cambiar", action: onChangeGame)
                        .font(.footnote)
                        .foregroundStyle(palette.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .foregroundStyle(palette.accent)
                    }
                }
            }
            .toolbarBackground(VeeexTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                VeeexSettingsView(tier: tier, onSignOut: {
                    showSettings = false
                    onSignOut()
                })
            }
        }
    }

    private var loadingCover: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                    .tint(palette.accent)
                    .scaleEffect(1.2)
                Text("PREPARANDO PARCHES…")
                    .font(.system(size: 10, weight: .black))
                    .tracking(1.6)
                    .foregroundStyle(palette.accent)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
            .background(VeeexTheme.surfaceHigh.opacity(0.96))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(palette.accent.opacity(0.6), lineWidth: 1)
            )
        }
    }

    private func errorCard(_ message: String) -> some View {
        VStack(spacing: 10) {
            Text(message)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(VeeexTheme.bad)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Button {
                    Task { await loadPackages() }
                } label: {
                    Text("REINTENTAR")
                        .font(.system(size: 11, weight: .black))
                        .tracking(1.2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(palette.accent.opacity(0.18))
                        .foregroundStyle(palette.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)

                Button(action: onSettings) {
                    Text("VOLVER A ENTRAR")
                        .font(.system(size: 11, weight: .black))
                        .tracking(1.2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(VeeexTheme.surfaceHigh)
                        .foregroundStyle(VeeexTheme.silver)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(VeeexTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(VeeexTheme.bad.opacity(0.5), lineWidth: 1)
        )
    }

    private func loadPackages() async {
        loading = true
        loadError = nil

        do {
            if !VeeexGate.valid {
                let reply = await VeeexGate.open(key: storedKey, tier: tier)
                guard reply.ok else { throw VeeexNetError.session }
            }
            try await VeeexPackages.sync(tier: tier)
        } catch {
            loadError = error.localizedDescription
        }

        loading = false
        applied = VeeexRunner.activeReceipt() != nil
        if !availableTabs.contains(tab) {
            tab = availableTabs.first ?? .armas
        }
        if loadError == nil {
            Task.detached(priority: .utility) { VeeexComposer.prewarm() }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text(game.title)
                .font(.system(size: 19, weight: .black))
                .tracking(2.0)
                .foregroundStyle(palette.chrome)
                .shadow(color: palette.accent.opacity(0.75), radius: 12)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)

            Text("PLAN \(tier.title) · USAR MÉTODO 40%")
                .font(.system(size: 9, weight: .bold))
                .tracking(2.0)
                .foregroundStyle(palette.accent.opacity(0.85))
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [palette.accent.opacity(0.26), VeeexTheme.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(palette.accent.opacity(glow ? 0.85 : 0.45), lineWidth: 1)
        )
        .shadow(color: palette.accent.opacity(glow ? 0.42 : 0.16), radius: glow ? 22 : 12)
    }

    private var profileCard: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(VeeexTheme.surfaceHigh)
                    .frame(width: 30, height: 30)
                Image(systemName: VeeexKey.isMaster(storedKey) ? "crown.fill" : "person.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(VeeexKey.isMaster(storedKey) ? "MASTER" : (storedKey.isEmpty ? "SIN KEY" : storedKey))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(VeeexTheme.textSecondary)
                    .lineLimit(1)
                Text(tier.requiresKey ? "PERFIL · \(tier.title)" : "PERFIL · FREE")
                    .font(.system(size: 7, weight: .heavy))
                    .tracking(1.4)
                    .foregroundStyle(palette.edge)
            }
            Spacer()
            if tier.requiresKey {
                if VeeexKey.isMaster(storedKey) {
                    Text("PERMANENTE")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.accent)
                } else {
                    VeeexCountdown(expiry: expiryStamp, size: 10, tint: palette.accent)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(VeeexTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(palette.edge.opacity(0.40), lineWidth: 1)
        )
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(availableTabs) { item in
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { tab = item }
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    Text(item.short)
                        .font(.system(size: 9, weight: .black))
                        .tracking(0.9)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(tab == item ? .black : VeeexTheme.textSecondary)
                        .background(
                            RoundedRectangle(cornerRadius: 9)
                                .fill(tab == item ? AnyShapeStyle(palette.chrome) : AnyShapeStyle(Color.clear))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(VeeexTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(palette.edge.opacity(0.50), lineWidth: 1)
        )
    }

    private var dock: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(syncing || applied ? palette.accent : palette.edge)
                    .frame(width: 7, height: 7)
                    .shadow(color: palette.accent.opacity(syncing || applied ? 0.95 : 0.3), radius: 6)
                Text(syncing ? "APLICANDO" : (applied ? "ACTIVO" : "ORIGINAL"))
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(1.1)
                    .foregroundStyle(applied || syncing ? palette.accent : VeeexTheme.textSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(VeeexTheme.surfaceHigh.opacity(0.85))
            .clipShape(Capsule())

            Button {
                VeeexLauncher.open(game)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10))
                    Text("ABRIR")
                        .font(.system(size: 11, weight: .black))
                        .tracking(1.2)
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(palette.chrome)
                .clipShape(Capsule())
                .shadow(color: palette.accent.opacity(0.6), radius: 14)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.accent.opacity(0.40))
                .frame(height: 0.5)
        }
    }

    private var doneBadge: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(palette.chrome)
                .shadow(color: palette.accent.opacity(0.95), radius: 26)
            Text("LISTO")
                .font(.system(size: 22, weight: .black))
                .tracking(4)
                .foregroundStyle(palette.chrome)
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 20)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(VeeexTheme.surfaceHigh.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(palette.accent.opacity(0.95), lineWidth: 2)
        )
        .shadow(color: palette.accent.opacity(0.6), radius: 30)
        .padding(.top, 8)
        .transition(.scale(scale: 0.85).combined(with: .opacity))
    }

    private var statusBar: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(syncing || applied ? palette.accent : palette.edge)
                .frame(width: 6, height: 6)
                .shadow(color: palette.accent.opacity(0.8), radius: 5)
            Text(syncing ? "APLICANDO…" : (applied ? "ACTIVADO" : "ORIGINALES"))
                .font(.system(size: 9, weight: .black))
                .tracking(1.4)
                .foregroundStyle(applied || syncing ? palette.accent : VeeexTheme.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 2)
    }

    private func aimRow(_ option: VeeexAim) -> some View {
        let active = aim == option
        return Button {
            requestAim(option)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(active ? palette.accent : palette.edge)
                    .shadow(color: active ? palette.accent.opacity(0.8) : .clear, radius: 6)
                Text(option.label)
                    .font(.system(size: 14, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? Color.white : VeeexTheme.silver)
                if option.hasAntenna {
                    Text("ANTENA")
                        .font(.system(size: 8, weight: .heavy))
                        .tracking(1)
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .overlay(Capsule().stroke(palette.accent.opacity(0.65), lineWidth: 1))
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(active ? palette.accent.opacity(0.18) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func holoRow(_ packageName: String, _ label: String, _ tint: Color, weapon: Bool) -> some View {
        let active = holos.contains(packageName)
        return Button {
            requestHolo(packageName, weapon: weapon)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(active ? tint : VeeexTheme.edge)
                    .shadow(color: active ? tint.opacity(0.85) : .clear, radius: 6)
                Circle()
                    .fill(tint)
                    .frame(width: 7, height: 7)
                    .shadow(color: tint.opacity(0.8), radius: 5)
                Text(label)
                    .font(.system(size: 14, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? Color.white : VeeexTheme.silver)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(active ? tint.opacity(0.16) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func requestAim(_ option: VeeexAim) {
        UISelectionFeedbackGenerator().selectionChanged()
        if aim == option {
            aimRaw = ""
            removing = true
            scheduleSync()
            return
        }
        if let current = aim {
            pendingAim = option
            conflict = "Ya tienes \(current.fullLabel) activo. Solo se puede un aimbot a la vez."
            return
        }
        aimRaw = option.rawValue
        removing = false
        scheduleSync()
    }

    private func requestHolo(_ packageName: String, weapon: Bool) {
        UISelectionFeedbackGenerator().selectionChanged()
        var set = holos
        if set.contains(packageName) {
            set.remove(packageName)
            holoRaw = set.sorted().joined(separator: ",")
            removing = true
            scheduleSync()
            return
        }
        let current = weapon ? weaponActive : pjActive
        if let current {
            pendingHolo = packageName
            conflict = "Ya tienes \(VeeexCatalog.label(for: current)) activo. Solo un holograma de \(weapon ? "armas" : "personaje") a la vez."
            return
        }
        set.insert(packageName)
        holoRaw = set.sorted().joined(separator: ",")
        removing = false
        scheduleSync()
    }

    private func applyPending() {
        var set = holos
        if let next = pendingAim {
            aimRaw = next.rawValue
        }
        if let next = pendingHolo {
            let isWeapon = VeeexCatalog.isWeapon(next)
            set = set.filter { VeeexCatalog.isWeapon($0) != isWeapon }
            set.insert(next)
            holoRaw = set.sorted().joined(separator: ",")
        }
        removing = false
        clearConflict()
        scheduleSync()
    }

    private func clearConflict() {
        conflict = nil
        pendingAim = nil
        pendingHolo = nil
    }

    private func clearAll() {
        aimRaw = ""
        holoRaw = ""
        removing = true
        scheduleSync()
    }

    private func scheduleSync() {
        syncTask?.cancel()
        syncTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            await performSync()
        }
    }

    @MainActor
    private func performSync() async {
        if syncing {
            queued = true
            return
        }
        syncing = true
        errorText = nil

        if !VeeexGate.valid {
            let reply = await VeeexGate.open(key: storedKey, tier: tier)
            if !reply.ok {
                if reply.message != "Sin conexión" {
                    VeeexPackages.clear()
                    applied = false
                }
                errorText = reply.message
                syncing = false
                return
            }
        }

        do {
            if hasSelection {
                let a = aim
                let h = holos
                let g = game
                try await Task.detached(priority: .userInitiated) {
                    try VeeexRunner.apply(aim: a, holos: h, game: g)
                }.value
                applied = true
                VeeexSound.play(removing ? "voz_desactivado" : "voz_activado", fallback: false)
                flashDone()
            } else {
                try await Task.detached(priority: .userInitiated) {
                    try VeeexRunner.restoreActive()
                }.value
                applied = VeeexRunner.activeReceipt() != nil
                VeeexSound.play("voz_desactivado", fallback: false)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            errorText = error.localizedDescription
            applied = VeeexRunner.activeReceipt() != nil
        }
        syncing = false
        if queued {
            queued = false
            await performSync()
        }
    }

    private func flashDone() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            showDone = true
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            withAnimation(.easeOut(duration: 0.25)) { showDone = false }
        }
    }
}

// MARK: - Ajustes

struct VeeexSettingsView: View {
    var tier: VeeexTier
    var onSignOut: () -> Void

    @AppStorage("veeex.key") private var storedKey = ""
    @AppStorage("veeex.expiry") private var expiryStamp = 0.0
    @Environment(\.dismiss) private var dismiss

    @State private var paused = false

    private var palette: VeeexPalette { tier.palette }

    private var keyText: String {
        if VeeexKey.isMaster(storedKey) { return "MASTER" }
        if storedKey.isEmpty { return "—" }
        return storedKey
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    row(icon: "crown.fill", title: "PLAN") {
                        Text(tier.title)
                            .font(.system(size: 11, weight: .black))
                            .tracking(1.2)
                            .foregroundStyle(palette.accent)
                    }

                    row(icon: "key.fill", title: "KEY") {
                        Text(keyText)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(VeeexTheme.silver)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }

                    if tier.requiresKey {
                        row(icon: "clock.fill", title: "TIEMPO RESTANTE") {
                            if VeeexKey.isMaster(storedKey) {
                                Text("Permanente")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(palette.accent)
                            } else {
                                VeeexCountdown(expiry: expiryStamp, size: 12, tint: palette.accent)
                            }
                        }
                    }

                    row(icon: "iphone", title: "iOS") {
                        Text(VeeexSupport.currentText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(VeeexTheme.silver)
                    }

                    row(icon: "checkmark.seal.fill", title: "SOPORTADO") {
                        Text(VeeexSupport.rangeText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(VeeexTheme.soportado)
                    }

                    row(icon: paused ? "pause.circle.fill" : "play.circle.fill", title: "APP") {
                        Text(paused ? "PAUSADA" : "ABIERTA")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(paused ? VeeexTheme.bad : VeeexTheme.soportado)
                    }

                    Button {
                        onSignOut()
                    } label: {
                        Text("CERRAR SESIÓN")
                            .font(.system(size: 12, weight: .black))
                            .tracking(1.6)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(VeeexTheme.surface)
                            .foregroundStyle(VeeexTheme.bad)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(VeeexTheme.bad.opacity(0.55), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)

                    VeeexContacts(tint: palette.accent, edge: palette.edge)
                        .padding(.top, 6)
                }
                .padding(20)
            }
            .background(VeeexBackdrop(tier: tier, dim: 0.70))
            .navigationTitle("AJUSTES")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cerrar") { dismiss() }
                        .font(.footnote)
                        .foregroundStyle(palette.accent)
                }
            }
            .toolbarBackground(VeeexTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .task {
            if let info = await VeeexState.fetch() {
                paused = info.maintenance
            }
        }
    }

    private func row<Content: View>(
        icon: String,
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(palette.accent)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(VeeexTheme.textSecondary)
            Spacer(minLength: 10)
            content()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(VeeexTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(palette.edge.opacity(0.35), lineWidth: 1)
        )
    }
}
