//
//  VeeexMenu.swift
//  veex 0.7
//

import SwiftUI
import UIKit
import ObjectiveC
import CryptoKit
import Security
import AVFoundation
import AVKit
import AudioToolbox

#if canImport(GoogleMobileAds)
import GoogleMobileAds
#endif

// MARK: - Errores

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

enum VeeexVersion {
    static let marketing = "0.7"
}

// MARK: - Gratis (queda el código, ya no se muestra)

enum VeeexFree {
    struct Reply {
        let ok: Bool
        let key: String?
        let retry: Double
        let message: String
    }

    static func issue(horas: Int) async -> Reply {
        guard let url = URL(string: VeeexGate.base + "/free/issue") else {
            return Reply(ok: false, key: nil, retry: 0, message: "Servidor inválido")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(VeeexAuth.appSecret, forHTTPHeaderField: "x-app")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "hwid": VeeexHWID.value,
            "hours": horas
        ])

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return Reply(ok: false, key: nil, retry: 0, message: "Respuesta inválida")
            }
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if http.statusCode == 200, let key = body["key"] as? String {
                return Reply(ok: true, key: key, retry: 0, message: "")
            }
            let retry = ((body["retry"] as? NSNumber)?.doubleValue ?? 0) / 1000
            switch body["reason"] as? String {
            case "cooldown":
                let horasRestantes = max(1, Int(retry / 3600))
                return Reply(ok: false, key: nil, retry: retry, message: "Espera \(horasRestantes) h")
            case "hwid": return Reply(ok: false, key: nil, retry: 0, message: "Dispositivo inválido")
            case "hours": return Reply(ok: false, key: nil, retry: 0, message: "Horas inválidas")
            case "app": return Reply(ok: false, key: nil, retry: 0, message: "App no autorizada")
            default: return Reply(ok: false, key: nil, retry: 0, message: "No se pudo sacar la key")
            }
        } catch {
            return Reply(ok: false, key: nil, retry: 0, message: "Sin conexión")
        }
    }

    static func status() async -> Double {
        guard var comps = URLComponents(string: VeeexGate.base + "/free/status") else { return 0 }
        comps.queryItems = [URLQueryItem(name: "h", value: VeeexHWID.value)]
        guard let url = comps.url else { return 0 }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let ms = (body["retry"] as? NSNumber)?.doubleValue else { return 0 }
        return ms / 1000
    }
}

// MARK: - Anuncios (guardados, sin uso por ahora)

#if canImport(GoogleMobileAds)

@MainActor
final class VeeexAds: NSObject, ObservableObject {
    static let shared = VeeexAds()
    static let unit = "ca-app-pub-1267332055963707/4748239575"
    static let testUnit = "ca-app-pub-3940256099942544/1712485313"

    @Published var busy = false
    @Published var note: String?

    private var current: RewardedAd?
    private var remaining = 0
    private var horas = 0
    private var started = false
    private var usingTest = false
    private var fails = 0
    private var onDone: ((Int) -> Void)?
    private var watchdog: Task<Void, Never>?
    private var stuck: Task<Void, Never>?

    func start(ads: Int, horas: Int, onDone: @escaping (Int) -> Void) {
        guard !busy else { return }
        watchdog?.cancel()
        watchdog = nil
        stuck?.cancel()
        stuck = nil
        current = nil
        busy = true
        note = nil
        remaining = max(1, ads)
        self.horas = horas
        self.onDone = onDone
        fails = 0
        usingTest = false
        boot()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            load()
        }
    }

    private func boot() {
        guard !started else { return }
        started = true
        MobileAds.shared.start(completionHandler: nil)
    }

    private func load() {
        guard busy, remaining > 0, current == nil else { return }
        note = "Cargando anuncio \(remaining)…"
        armWatchdog()
        RewardedAd.load(with: usingTest ? Self.testUnit : Self.unit, request: Request()) { [weak self] ad, _ in
            Task { @MainActor in
                guard let self, self.busy else { return }
                self.watchdog?.cancel()
                guard let ad else {
                    self.retry()
                    return
                }
                self.fails = 0
                self.show(ad)
            }
        }
    }

    private func retry() {
        guard busy, current == nil else { return }
        fails += 1
        if fails >= 2 { usingTest = true }
        if fails > 10 {
            finish(nil, "No hay anuncios ahora")
            return
        }
        note = "Reintentando…"
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard self.busy, self.current == nil else { return }
            self.load()
        }
    }

    private func armWatchdog() {
        watchdog?.cancel()
        watchdog = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard !Task.isCancelled, self.busy, self.current == nil else { return }
            self.retry()
        }
    }

    private func show(_ ad: RewardedAd) {
        guard busy, let root = Self.top else {
            retry()
            return
        }
        current = ad
        ad.fullScreenContentDelegate = self
        note = "Mira el anuncio (\(remaining))"
        ad.present(from: root) { }
        watchClose(from: root)
    }

    private func watchClose(from root: UIViewController) {
        stuck?.cancel()
        stuck = Task { @MainActor in
            var seen = false
            var gone = 0
            for tick in 0..<600 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, self.busy else { return }

                if root.presentedViewController != nil {
                    seen = true
                    gone = 0
                } else if seen {
                    gone += 1
                    if gone >= 2 { break }
                } else if tick >= 60 {
                    self.current = nil
                    self.retry()
                    return
                }
            }
            guard self.busy, self.current != nil else { return }
            self.current = nil
            self.advance()
        }
    }

    private func advance() {
        stuck?.cancel()
        watchdog?.cancel()
        remaining -= 1
        guard remaining > 0 else {
            finish(horas, "Listo")
            return
        }
        note = "Preparando el siguiente…"
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard self.busy, self.current == nil else { return }
            self.load()
        }
    }

    private static var top: UIViewController? {
        guard let root = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController else { return nil }
        var vc = root
        while let next = vc.presentedViewController { vc = next }
        return vc
    }

    private func finish(_ horas: Int?, _ message: String) {
        watchdog?.cancel()
        watchdog = nil
        stuck?.cancel()
        stuck = nil
        current = nil
        busy = false
        note = message
        let done = onDone
        onDone = nil
        if let horas { done?(horas) }
    }
}

extension VeeexAds: FullScreenContentDelegate {
    nonisolated func fullScreenContentDidDismiss(_ ad: FullScreenPresentingAd) {
        Task { @MainActor in
            guard current != nil else { return }
            current = nil
            advance()
        }
    }

    nonisolated func fullScreenContent(
        _ ad: FullScreenPresentingAd,
        didFailToPresentWithError error: Error
    ) {
        Task { @MainActor in
            guard current != nil else { return }
            current = nil
            stuck?.cancel()
            retry()
        }
    }
}

#else

@MainActor
final class VeeexAds: ObservableObject {
    static let shared = VeeexAds()
    @Published var busy = false
    @Published var note: String?

    func start(ads: Int, horas: Int, onDone: @escaping (Int) -> Void) {
        note = "Falta el SDK de anuncios"
        onDone(horas)
    }
}

#endif

// MARK: - Secreto del paquete

enum VeeexSecret {
    private static let service = "com.lyvstoremx.veeex.secret"
    private static let account = "pkg"

    static var value: String? {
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
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty else { return nil }
        return text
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
}

// MARK: - Gate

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
        guard let token, !token.isEmpty else { return false }
        let exp = expiresAt
        if exp <= 0 { return true }
        return exp > Date().timeIntervalSince1970 + 60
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
            return Reply(ok: false, message: "URL inválida")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(VeeexAuth.appSecret, forHTTPHeaderField: "x-app")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "key": VeeexKey.normalize(key),
            "hwid": VeeexHWID.value,
            "tier": tier.rawValue,
            "version": Int(VeeexAuth.appVersion) ?? 0
        ])

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return Reply(ok: false, message: "Respuesta inválida")
            }
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if http.statusCode == 200, let value = body["token"] as? String, !value.isEmpty {
                if let pwd = body["pwd"] as? String, !pwd.isEmpty {
                    VeeexSecret.store(pwd)
                }
                store(value)
                return Reply(ok: true, message: "")
            }
            let reason = (body["reason"] as? String) ?? "sin motivo"
            return Reply(ok: false, message: "\(reason) [\(http.statusCode)]")
        } catch {
            return Reply(ok: false, message: "Sin conexión")
        }
    }
}

// MARK: - Paquetes en memoria

enum VeeexPackages {
    static func fetch(_ name: String) async throws -> Data {
        guard let token = VeeexGate.token, !token.isEmpty else { throw VeeexNetError.session }

        var datos = Data()
        var partes = 1
        var total = -1
        var i = 0

        while i < partes {
            var comps = URLComponents(string: "\(VeeexGate.base)/pkg/\(name).3106")!
            comps.queryItems = [
                URLQueryItem(name: "t", value: token),
                URLQueryItem(name: "h", value: VeeexHWID.value),
                URLQueryItem(name: "i", value: "\(i)")
            ]
            guard let url = comps.url else { throw VeeexNetError.download(name) }

            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse else {
                throw VeeexNetError.download(name)
            }
            if http.statusCode == 401 || http.statusCode == 403 { throw VeeexNetError.session }
            if http.statusCode == 404 { throw VeeexNetError.download("\(name) no está") }
            guard http.statusCode == 200 else {
                throw VeeexNetError.download("\(name) \(http.statusCode)")
            }

            partes = Int(http.value(forHTTPHeaderField: "x-parts") ?? "1") ?? 1
            if total < 0 { total = Int(http.value(forHTTPHeaderField: "x-size") ?? "0") ?? 0 }
            datos.append(data)
            i += 1
        }

        guard !datos.isEmpty else { throw VeeexNetError.download(name) }
        if total > 0, datos.count != total { throw VeeexNetError.download(name) }
        return datos
    }
}

@MainActor
enum VeeexCatalogStore {
    private(set) static var names: Set<String> = []
    private(set) static var loaded = false

    static func has(_ name: String) -> Bool { names.contains(name) }

    static func load(free: Bool = false) async throws {
        let tier = free ? "free" : "paid"
        guard let url = URL(string: VeeexGate.base + "/catalog?tier=\(tier)&t=\(Int(Date().timeIntervalSince1970))") else {
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw VeeexNetError.download("catálogo \(code)")
        }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let packs = (body["packs"] as? [String]) ?? []
        names = Set(packs.map { $0.replacingOccurrences(of: ".3106", with: "") })
        loaded = true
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
    static let soportado = Color(red: 0.24, green: 0.88, blue: 0.50)
    static let bad = Color(red: 1.0, green: 0.30, blue: 0.30)
}

enum VeeexLight {
    static let paper = Color.white
    static let caja = Color(white: 0.96)
    static let cajaAlta = Color(white: 0.90)
    static let tinta = Color.black
    static let suave = Color(white: 0.45)
    static let tenue = Color(white: 0.62)
    static let linea = Color(white: 0.86)
    static let bad = Color(red: 0.78, green: 0.10, blue: 0.10)
    static let rojo = Color(red: 0.86, green: 0.13, blue: 0.19)
    static let rojoSuave = Color(red: 0.86, green: 0.13, blue: 0.19).opacity(0.10)
    static let hueso = Color(red: 0.985, green: 0.965, blue: 0.965)
}

struct VeeexPalette {
    let accent: Color
    let edge: Color
}

// MARK: - Fondo

struct VeeexBackdrop: View {
    var dim: Double = 0.70

    var body: some View {
        ZStack {
            VeeexTheme.background

            LinearGradient(
                colors: [
                    Color.black.opacity(dim * 0.35),
                    Color(red: 0.10, green: 0.03, blue: 0.04).opacity(dim),
                    Color.black.opacity(min(dim + 0.18, 0.94))
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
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

    var icon: UIImage? {
        guard let proxyClass = NSClassFromString("LSApplicationProxy") as? NSObject.Type,
              let unmanaged = proxyClass.perform(
                NSSelectorFromString("applicationProxyForIdentifier:"),
                with: bundleID as NSString
              ) else { return nil }
        let proxy = unmanaged.takeUnretainedValue() as? NSObject
        guard let proxy else { return nil }
        for name in ["iconForInterfaceStyle:", "iconForStyle:"] {
            let sel = NSSelectorFromString(name)
            guard proxy.responds(to: sel),
                  let icon = proxy.perform(sel, with: 2)?.takeUnretainedValue() as? UIImage
            else { continue }
            return icon
        }
        return nil
    }
}

// MARK: - Plan

enum VeeexTier: String, CaseIterable, Identifiable {
    case free, basic, premium

    var id: String { rawValue }
    var title: String { rawValue.uppercased() }
    var requiresKey: Bool { self != .free }

    var keyPlaceholder: String { "VEEX-XXXX-XXXX-XXXX-XXXX-XXXX" }

    var aimNames: [String] { VeeexAim.allCases.map(\.packageName) }

    var holoNames: [String] {
        (1...VeeexCatalog.maxHolos).map { "hologramaar\($0)" }
            + (1...VeeexCatalog.maxPjs).map { "holopj\($0)" }
    }
}

// MARK: - Lanzador

enum VeeexLauncher {
    @discardableResult
    static func open(_ game: VeeexGame) -> Bool {
        if openWithWorkspace(bundleID: game.bundleID) { return true }
        if let url = URL(string: game.scheme) {
            UIApplication.shared.open(url)
            return true
        }
        return false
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
    static let defaultMessage = "Estamos actualizando veex. Vuelve en un rato."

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
    private static let secretParts = ["VEEX-A", "PP-K3", "X9"]
    static var appSecret: String { secretParts.joined() }
    static let appVersion = "10"
    static var marketingVersion: String { VeeexVersion.marketing }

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
        request.setValue(appSecret, forHTTPHeaderField: "x-app")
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
        case "app": return "App no autorizada"
        case "update": return "Actualiza veex"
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

    private static let paidPattern = #"^VEEX(-[A-Z0-9]{4}){2,6}$"#
    private static let freePattern = #"^VEEX-FREE(-[A-Z0-9]{4}){5}$"#

    static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func isFree(_ raw: String) -> Bool {
        normalize(raw).hasPrefix("VEEX-FREE-")
    }

    static func isValidFormat(_ raw: String) -> Bool {
        let value = normalize(raw)
        if value == master { return true }
        if value.range(of: freePattern, options: .regularExpression) != nil { return true }
        return value.range(of: paidPattern, options: .regularExpression) != nil
    }

    static func isMaster(_ raw: String) -> Bool {
        normalize(raw) == master
    }

    static func isActive(_ raw: String, expiry: Double) -> Bool {
        if isMaster(raw) { return true }
        guard isValidFormat(raw) else { return false }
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
    case balas
    case balasAntena = "balas_antena"

    var id: String { rawValue }

    var hasAntenna: Bool {
        switch self {
        case .headAntena, .dragAntena, .cuelloAntena, .pechoAntena, .balasAntena: return true
        default: return false
        }
    }

    var packageName: String {
        switch self {
        case .balas: return "balas_magicas"
        case .balasAntena: return "balas_magicas_antena"
        default: return "aim_" + rawValue
        }
    }

    var label: String {
        switch self {
        case .cuello, .cuelloAntena: return "Cuello"
        case .head, .headAntena: return "Cabeza"
        case .drag, .dragAntena: return "Drag"
        case .pecho, .pechoAntena: return "Pecho"
        case .balas, .balasAntena: return "Balas mágicas"
        }
    }

    var fullLabel: String { hasAntenna ? "\(label) con antena" : label }

    var menuLabel: String {
        switch self {
        case .head, .headAntena: return hasAntenna ? "Aim cabeza antena" : "Aim cabeza"
        case .cuello, .cuelloAntena: return hasAntenna ? "Aim cuello antena" : "Aim cuello"
        case .pecho, .pechoAntena: return hasAntenna ? "Aim pecho antena" : "Aim pecho"
        case .drag, .dragAntena: return hasAntenna ? "Aim drag antena" : "Aim drag"
        case .balas: return "Balas mágicas"
        case .balasAntena: return "Balas mágicas antena"
        }
    }

    var detail: String {
        switch self {
        case .head, .headAntena: return "Apunta a la cabeza"
        case .cuello, .cuelloAntena: return "Apunta al cuello"
        case .pecho, .pechoAntena: return "Apunta al pecho"
        case .drag, .dragAntena: return "Arrastre suave"
        case .balas, .balasAntena: return "Balas alrededor del cuerpo"
        }
    }
}

enum VeeexCatalog {
    static let weaponPrefix = "hologramaar"
    static let pjPrefix = "holopj"
    static let holoCount = 4
    static let pjCount = 4
    static let maxHolos = 40
    static let maxPjs = 20

    static func name(_ prefix: String, _ number: Int) -> String {
        prefix == weaponPrefix ? "\(weaponPrefix)\(number)" : "\(pjPrefix)\(number)"
    }

    static func asset(weapon: Bool, _ number: Int) -> String {
        weapon ? "holo.ar\(number)" : "holo.pj\(number)"
    }

    static func isWeapon(_ packageName: String) -> Bool {
        packageName.hasPrefix(weaponPrefix)
    }
}

enum VeeexError: LocalizedError {
    case missingPackage(String)
    case nothingSelected

    var errorDescription: String? {
        switch self {
        case .missingPackage(let name):
            return "Falta el parche \(name)."
        case .nothingSelected:
            return "Selecciona al menos una opción."
        }
    }
}

// MARK: - Composición

enum VeeexComposer {
    static var packagePassword: String { VeeexSecret.value ?? "9" }
    static let projectID = UUID(uuidString: "5A9C41E7-2D63-4F10-9B84-7C1E2A3D4F60")!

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

    static func build(
        aim: VeeexAim?,
        holos: Set<String>,
        game: VeeexGame,
        blobs: [String: Data]
    ) throws -> PatchProject {
        var names: [String] = []
        if let aim { names.append(aim.packageName) }
        names.append(contentsOf: allPackageNames.filter { holos.contains($0) })
        guard !names.isEmpty else { throw VeeexError.nothingSelected }

        var directories: [PatchDirectory] = []
        var rules: [PatchRule] = []
        var seenTargets = Set<String>()

        for name in names {
            guard let data = blobs[name] else { throw VeeexError.missingPackage(name) }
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
            name: "veex",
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

    static func apply(
        aim: VeeexAim?,
        holos: Set<String>,
        game: VeeexGame,
        blobs: [String: Data]
    ) throws {
        guard VeeexGate.valid else { throw VeeexNetError.session }
        if let receipt = activeReceipt() { try restore(receipt) }
        let project = try VeeexComposer.build(aim: aim, holos: holos, game: game, blobs: blobs)
        _ = try DevicePatchService.apply(project: project)
    }

    static func restoreActive() throws {
        guard let receipt = activeReceipt() else { return }
        try restore(receipt)
    }
}

// MARK: - Reporte

enum VeeexReport {
    static func text(lastError: String?, paquetes: Int) -> String {
        var lines: [String] = []
        lines.append("VEEX \(VeeexVersion.marketing) (app \(VeeexAuth.appVersion))")
        lines.append("iOS \(AppInfo.osVersion) (\(AppInfo.osBuild)) · \(AppInfo.machineName)")
        lines.append("motor: \(SandboxAccess.backend.displayName)")
        lines.append("app group: \(SandboxAccess.hasAppGroup ? "sí" : "no")")
        lines.append("soporte: \(VeeexSupport.isSupported ? "sí" : "no")")
        lines.append("paquetes: \(paquetes)")
        lines.append("activo: \(VeeexRunner.activeReceipt() != nil ? "sí" : "no")")
        if let lastError, !lastError.isEmpty {
            lines.append("error: \(lastError)")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Piezas

struct VeeexContacts: View {
    var tint: Color = VeeexTheme.accent
    var edge: Color = VeeexTheme.edge
    var surface: Color = VeeexTheme.surface
    var label: Color = VeeexTheme.silver

    var body: some View {
        HStack(spacing: 8) {
            chip(icon: "paperplane.fill", title: "Contacto", url: "https://t.me/levibrouh")
            chip(icon: "megaphone.fill", title: "Canal", url: "https://t.me/levibrouhs")
            chip(icon: "bubble.left.and.bubble.right.fill", title: "Grupo", url: "https://t.me/brouhscheat")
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
                    .foregroundStyle(label)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(surface)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(edge.opacity(0.45), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

struct VeeexCopyright: View {
    var body: some View {
        VStack(spacing: 2) {
            Text("© 2026 BY LEVI")
                .font(.system(size: 9, weight: .black))
                .tracking(1.8)
            Text("Todos los derechos reservados")
                .font(.system(size: 8, weight: .medium))
                .tracking(0.5)
        }
        .foregroundStyle(VeeexLight.tenue)
        .frame(maxWidth: .infinity)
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
    }
}

struct VeeexCountdown: View {
    let expiry: Double
    var size: CGFloat = 11
    var tint: Color = VeeexLight.tinta

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { _ in
            Text(VeeexKey.remainingText(expiry))
                .font(.system(size: size, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
        }
    }
}

// MARK: - Esqueleto

struct VeeexShimmer: ViewModifier {
    @State private var x: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay(
                GeometryReader { geo in
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.85), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 0.55)
                    .offset(x: x * geo.size.width * 1.5)
                    .onAppear {
                        withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                            x = 1.1
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
            )
    }
}

struct VeeexBone: View {
    var height: CGFloat = 12
    var width: CGFloat? = nil
    var radius: CGFloat = 6

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(VeeexLight.cajaAlta)
            .frame(width: width, height: height)
            .modifier(VeeexShimmer())
    }
}

struct VeeexSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VeeexBone(height: 96, radius: 16)
            VeeexBone(height: 18, width: 210)
            VeeexBone(height: 44, radius: 12)

            HStack(spacing: 10) {
                ForEach(0..<2, id: \.self) { _ in
                    VeeexBone(height: 74, radius: 14)
                }
            }

            ForEach(0..<2, id: \.self) { _ in
                VeeexBone(height: 66, radius: 14)
            }

            VeeexBone(height: 34, width: 150, radius: 10)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Tarjeta de holograma

struct VeeexHoloTile: View {
    let number: Int
    let asset: String
    let weapon: Bool
    let active: Bool
    let missing: Bool
    var onTap: () -> Void

    private var foto: UIImage? { UIImage(named: asset) }

    private var remota: URL? {
        URL(string: VeeexGate.base + "/foto/" + asset + ".jpg")
    }

    private var sinFoto: some View {
        VStack(spacing: 4) {
            Image(systemName: "sparkles")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(VeeexLight.tenue)
            Text("SIN FOTO")
                .font(.system(size: 7, weight: .heavy))
                .tracking(0.8)
                .foregroundStyle(VeeexLight.tenue)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Rectangle().fill(VeeexLight.cajaAlta)

                if let foto {
                    Image(uiImage: foto)
                        .resizable()
                        .scaledToFill()
                } else {
                    AsyncImage(url: remota) { fase in
                        if let img = fase.image {
                            img.resizable().scaledToFill()
                        } else if fase.error != nil {
                            sinFoto
                        } else {
                            ProgressView().tint(VeeexLight.tenue)
                        }
                    }
                }
            }
            .frame(height: 126)
            .frame(maxWidth: .infinity)
            .clipped()
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.62)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .frame(height: 78)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .topLeading) {
                Text(String(format: "%02d", number))
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(active ? VeeexLight.rojo : Color.black.opacity(0.55))
                    )
                    .padding(9)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(weapon ? "HOLOGRAMA DE ARMA" : "HOLOGRAMA DE PERSONAJE")
                        .font(.system(size: 7, weight: .black))
                        .tracking(1.1)
                        .foregroundStyle(.white.opacity(0.75))
                    Text("HOLOGRAMA \(number)")
                        .font(.system(size: 15, weight: .black))
                        .tracking(0.6)
                        .foregroundStyle(.white)
                }
                .shadow(color: .black.opacity(0.6), radius: 4, y: 1)
                .padding(.horizontal, 11)
                .padding(.bottom, 9)
            }
            .overlay(alignment: .topTrailing) {
                if active {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .black))
                        Text("ACTIVO")
                            .font(.system(size: 8, weight: .black))
                            .tracking(0.8)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(VeeexLight.rojo))
                    .padding(9)
                }
            }

            HStack(spacing: 8) {
                Text(missing
                     ? "Todavía no está"
                     : (active ? "Puesto en el \(weapon ? "arma" : "personaje")" : "Listo para activar"))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(active ? VeeexLight.rojo : VeeexLight.suave)

                Spacer(minLength: 4)

                Button(action: onTap) {
                    Text(active ? "QUITAR" : "ACTIVAR")
                        .font(.system(size: 10, weight: .black))
                        .tracking(0.9)
                        .foregroundStyle(active ? VeeexLight.rojo : .white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(
                            Capsule().fill(
                                active
                                ? VeeexLight.cajaAlta
                                : VeeexLight.rojo
                            )
                        )
                }
                .buttonStyle(.plain)
                .disabled(missing)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(active ? VeeexLight.rojoSuave : VeeexLight.hueso)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(active ? VeeexLight.rojo : VeeexLight.linea, lineWidth: active ? 2 : 1)
        )
        .shadow(color: VeeexLight.rojo.opacity(active ? 0.30 : 0.06), radius: active ? 16 : 6, y: 4)
        .opacity(missing ? 0.55 : 1)
    }
}

// MARK: - Marca

struct VeeexMark: View {
    var side: CGFloat = 16
    var radius: CGFloat = 5

    var body: some View {
        Image("veeex_marca")
            .resizable()
            .scaledToFill()
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(VeeexLight.rojo.opacity(0.35), lineWidth: 1)
            )
    }
}

struct VeeexVersionTag: View {
    var tint: Color = VeeexLight.tenue
    var mark: Bool = true
    var side: CGFloat = 15

    var body: some View {
        HStack(spacing: 6) {
            if mark {
                VeeexMark(side: side, radius: 4)
            }
            Text("versión \(VeeexVersion.marketing)")
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(tint)
        }
    }
}

// MARK: - Splash

struct VeeexSplashView: View {
    @State private var avance: CGFloat = 0.05

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                Image("veeex_marca")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 180, height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 40, style: .continuous)
                            .stroke(VeeexLight.rojo.opacity(0.25), lineWidth: 1.5)
                    )
                    .shadow(color: VeeexLight.rojo.opacity(0.28), radius: 26, y: 10)

                Spacer()

                ZStack(alignment: .leading) {
                    Capsule().fill(VeeexLight.rojo.opacity(0.15)).frame(height: 3)
                    Capsule().fill(VeeexLight.rojo).frame(width: 180 * avance, height: 3)
                }
                .frame(width: 180)
                .padding(.bottom, 60)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.2)) { avance = 1 }
        }
    }
}

// MARK: - No soportado

struct VeeexUnsupportedView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 60)

                VStack(spacing: 10) {
                    Image(systemName: "xmark.seal.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(VeeexLight.bad)
                    Text("iOS NO SOPORTADO")
                        .font(.system(size: 18, weight: .black))
                        .tracking(2)
                        .foregroundStyle(VeeexLight.bad)
                    Text("Tu \(VeeexSupport.currentText) no está en el rango")
                        .font(.footnote)
                        .foregroundStyle(VeeexLight.tinta)
                    Text("Soportado: \(VeeexSupport.rangeText)")
                        .font(.footnote)
                        .foregroundStyle(VeeexLight.suave)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .background(VeeexLight.caja)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(VeeexLight.bad.opacity(0.4), lineWidth: 1)
                )

                VeeexContacts(
                    tint: VeeexLight.tinta,
                    edge: VeeexLight.linea,
                    surface: VeeexLight.caja,
                    label: VeeexLight.tinta
                )
                VeeexVersionTag()
                VeeexCopyright()
                Spacer(minLength: 20)
            }
            .padding(22)
        }
        .background(Color.white.ignoresSafeArea())
    }
}

// MARK: - Mantenimiento

struct VeeexMaintenanceView: View {
    let message: String
    var onRetry: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 60)

                VStack(spacing: 10) {
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(VeeexLight.rojo)
                    Text("MANTENIMIENTO")
                        .font(.system(size: 17, weight: .black))
                        .tracking(2)
                        .foregroundStyle(VeeexLight.tinta)
                    Text(message)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(VeeexLight.suave)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .background(VeeexLight.caja)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(VeeexLight.rojo.opacity(0.3), lineWidth: 1)
                )

                Button(action: onRetry) {
                    Text("REINTENTAR")
                        .font(.system(size: 12, weight: .bold))
                        .tracking(1.6)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(VeeexLight.rojo)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)

                VeeexVersionTag()
                VeeexCopyright()
                Spacer(minLength: 20)
            }
            .padding(22)
        }
        .background(Color.white.ignoresSafeArea())
    }
}

// MARK: - Versión vieja

struct VeeexOutdatedView: View {
    var onRetry: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 60)

                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(VeeexLight.rojo)
                    Text("ACTUALIZA VEEX")
                        .font(.system(size: 19, weight: .black))
                        .tracking(2.4)
                        .foregroundStyle(VeeexLight.tinta)
                    Text("Esta copia ya no sirve. Baja la última versión del canal y vuelve a instalar.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(VeeexLight.suave)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .background(
                    LinearGradient(
                        colors: [VeeexLight.rojoSuave, VeeexLight.caja],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(VeeexLight.rojo.opacity(0.45), lineWidth: 1.5)
                )

                Button(action: onRetry) {
                    Text("REINTENTAR")
                        .font(.system(size: 12, weight: .bold))
                        .tracking(1.6)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(VeeexLight.rojo)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)

                VeeexContacts(
                    tint: VeeexLight.tinta,
                    edge: VeeexLight.linea,
                    surface: VeeexLight.caja,
                    label: VeeexLight.tinta
                )

                VeeexVersionTag()
                VeeexCopyright()
                Spacer(minLength: 20)
            }
            .padding(22)
        }
        .background(Color.white.ignoresSafeArea())
    }
}

// MARK: - Manual

struct VeeexManualView: View {
    @Environment(\.dismiss) private var dismiss

    private let hologramas: [(String, String)] = [
        ("Cierra el juego por completo", "Desde el multitarea, no nomás lo mandes a segundo plano."),
        ("Activa el holograma que quieras", "Este paso no necesita el 40%, pero sí el juego cerrado."),
        ("Abre el juego y llega al lobby", "Espera a ver el arma con el holograma puesto."),
        ("Si se ve, sal sin cerrar la pestaña", "No cierres la app, solo sal del juego."),
        ("Desactiva el holograma", "Ya con eso puedes jugar normal.")
    ]

    private let aimbot: [(String, String)] = [
        ("Abre el juego y espera la barra amarilla", "Deja que cargue hasta el 40%."),
        ("Sal sin cerrar la pestaña", "Otra vez, sin cerrar la app."),
        ("Activa el aimbot que quieras", "Solo uno de la lista."),
        ("Vuelve al juego", "Al entrar al lobby, sal de nuevo sin cerrar la pestaña."),
        ("Desactiva y juega", "Ya puedes jugar normalmente.")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("MANUAL")
                            .font(.system(size: 24, weight: .black))
                            .tracking(3)
                            .foregroundStyle(VeeexLight.tinta)
                        Capsule()
                            .fill(VeeexLight.rojo)
                            .frame(width: 40, height: 3)
                        Text("Léelo una vez. Es corto y es igual cada vez que vayas a jugar.")
                            .font(.system(size: 11))
                            .foregroundStyle(VeeexLight.suave)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    bloque(
                        titulo: "HOLOGRAMAS",
                        nota: "Si vas a usar holograma y aimbot, el holograma va primero.",
                        pasos: hologramas
                    )

                    bloque(
                        titulo: "AIMBOT 40%",
                        nota: "Se repite cada vez que entres a jugar.",
                        pasos: aimbot
                    )

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 7) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(VeeexLight.rojo)
                            Text("IMPORTANTE")
                                .font(.system(size: 11, weight: .black))
                                .tracking(1.6)
                                .foregroundStyle(VeeexLight.rojo)
                        }

                        Text("Si el parche se activa con el juego abierto, o en otro orden, puede no aplicarse o aplicar a medias. No nos hacemos responsables de ningún tipo de baneo.")
                            .font(.system(size: 11))
                            .foregroundStyle(VeeexLight.tinta)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("La instalación es igual con hologramas de armas que de personaje: mismos pasos y mismo orden. Solo cambia el apartado donde lo activas.")
                            .font(.system(size: 11))
                            .foregroundStyle(VeeexLight.tinta)
                            .fixedSize(horizontal: false, vertical: true)

                        Rectangle()
                            .fill(VeeexLight.rojo.opacity(0.35))
                            .frame(height: 1)

                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(VeeexLight.rojo)
                            Text("Si al abrir el juego te sale que hay un parche de carga, por ejemplo de 3.4 MB, espera a que termine de descargar y cargar, cierra la pestaña y vuelve a entrar.")
                                .font(.system(size: 11))
                                .foregroundStyle(VeeexLight.tinta)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(VeeexLight.rojoSuave)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(VeeexLight.rojo.opacity(0.45), lineWidth: 1)
                    )

                    Button {
                        dismiss()
                    } label: {
                        Text("ENTENDIDO")
                            .font(.system(size: 13, weight: .black))
                            .tracking(2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(VeeexLight.rojo)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)

                    VeeexCopyright()
                        .padding(.top, 4)
                }
                .padding(20)
            }
            .background(Color.white.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cerrar") { dismiss() }
                        .font(.footnote)
                        .foregroundStyle(VeeexLight.tinta)
                }
            }
        }
        .preferredColorScheme(.light)
    }

    private func bloque(titulo: String, nota: String, pasos: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Capsule()
                    .fill(VeeexLight.rojo)
                    .frame(width: 14, height: 4)
                Text(titulo)
                    .font(.system(size: 13, weight: .black))
                    .tracking(1.8)
                    .foregroundStyle(VeeexLight.tinta)
                Spacer()
            }

            Text(nota)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(VeeexLight.suave)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 10) {
                ForEach(Array(pasos.enumerated()), id: \.offset) { index, paso in
                    HStack(alignment: .top, spacing: 11) {
                        Text("\(index + 1)")
                            .font(.system(size: 12, weight: .black, design: .monospaced))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(VeeexLight.rojo)
                            .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(paso.0)
                                .font(.system(size: 13, weight: .black))
                                .foregroundStyle(VeeexLight.tinta)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(paso.1)
                                .font(.system(size: 10))
                                .foregroundStyle(VeeexLight.suave)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(VeeexLight.hueso)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(VeeexLight.linea, lineWidth: 1)
                    )
                }
            }
        }
    }
}

// MARK: - Raíz

struct VeeexRootView: View {
    @AppStorage("veeex.key") private var storedKey = ""
    @AppStorage("veeex.expiry") private var expiryStamp = 0.0
    @State private var showKeyScreen = true
    @State private var showSplash = true
    @State private var maintenance: String?
    @State private var outdated = false
    @State private var game: VeeexGame?
    @Environment(\.scenePhase) private var scenePhase

    private var appVersionNumber: Int {
        Int(VeeexAuth.appVersion) ?? 0
    }

    private var unlocked: Bool {
        !storedKey.isEmpty && VeeexKey.isActive(storedKey, expiry: expiryStamp)
    }

    var body: some View {
        ZStack {
            if showSplash {
                VeeexSplashView()
                    .transition(.opacity)
            } else if !VeeexSupport.isSupported {
                VeeexUnsupportedView()
            } else if let maintenance {
                VeeexMaintenanceView(
                    message: maintenance,
                    onRetry: { Task { await checkState() } }
                )
            } else if outdated {
                VeeexOutdatedView(onRetry: { Task { await checkState() } })
            } else if showKeyScreen || !unlocked {
                VeeexKeyView(
                    storedKey: storedKey,
                    expiry: expiryStamp,
                    onSave: save,
                    onDelete: delete,
                    onEnter: enter
                )
            } else if game == nil {
                VeeexGamePickerView(
                    onPick: { picked in
                        game = picked
                        VeeexSound.play("on")
                    },
                    onSignOut: signOut
                )
            } else {
                VeeexMenuView(
                    game: game ?? .normal,
                    onChangeGame: { game = nil },
                    onSettings: { showKeyScreen = true },
                    onSignOut: signOut
                )
            }
        }
        .tint(VeeexTheme.accent)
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
        guard !storedKey.isEmpty else { return }

        let outcome = await VeeexAuth.check(storedKey)
        if outcome.ok {
            if let expiry = outcome.expiresAt {
                await MainActor.run { expiryStamp = expiry }
            }
            _ = await VeeexGate.open(key: storedKey, tier: .premium)
            return
        }

        guard outcome.message != "Sin conexión", outcome.message != "Actualiza veex" else { return }
        await MainActor.run {
            delete()
            showKeyScreen = true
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
        VeeexSecret.clear()
        game = nil
        showKeyScreen = true
    }
}

// MARK: - Banner

struct VeeexBanner: UIViewRepresentable {
    func makeUIView(context: Context) -> VeeexPlayerView {
        let view = VeeexPlayerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspectFill

        if let local = VeeexBanner.cached() {
            VeeexBanner.play(local, view: view, coord: context.coordinator)
            return view
        }

        VeeexBanner.download { url in
            guard let url else { return }
            DispatchQueue.main.async {
                VeeexBanner.play(url, view: view, coord: context.coordinator)
            }
        }
        return view
    }

    func updateUIView(_ uiView: VeeexPlayerView, context: Context) {}

    static func dismantleUIView(_ uiView: VeeexPlayerView, coordinator: Coordinator) {
        coordinator.player?.pause()
        coordinator.player = nil
        coordinator.looper = nil
        uiView.player = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var player: AVQueuePlayer?
        var looper: AVPlayerLooper?
    }

    static func cached() -> URL? {
        guard let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        for name in ["banner.mov", "banner.mp4"] {
            let u = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    static func download(_ done: @escaping (URL?) -> Void) {
        guard let remote = URL(string: VeeexGate.base + "/video/banner.mp4.mov") else {
            done(nil)
            return
        }
        URLSession.shared.downloadTask(with: remote) { tmp, _, _ in
            guard let tmp,
                  let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
                done(nil)
                return
            }
            let dest = dir.appendingPathComponent("banner.mov")
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.moveItem(at: tmp, to: dest)
                done(dest)
            } catch {
                done(nil)
            }
        }.resume()
    }

    static func play(_ url: URL, view: VeeexPlayerView, coord: Coordinator) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let player = AVQueuePlayer()
        player.actionAtItemEnd = .none
        let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        coord.player = player
        coord.looper = looper
        view.player = player
        player.play()
    }
}

final class VeeexPlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    var player: AVPlayer? {
        get { playerLayer.player }
        set { playerLayer.player = newValue }
    }
}

// MARK: - Keys

struct VeeexKeyView: View {
    var storedKey: String
    var expiry: Double
    var onSave: (String, Double) -> Void
    var onDelete: () -> Void
    var onEnter: () -> Void

    @State private var key = ""
    @State private var error: String?
    @State private var busy = false

    private let tinta = Color.white
    private let suave = Color(white: 0.70)
    private let caja = Color.white.opacity(0.10)
    private let rojo = VeeexLight.rojo

    private var hasStored: Bool { !storedKey.isEmpty }

    private var storedActive: Bool {
        hasStored && VeeexKey.isActive(storedKey, expiry: expiry)
    }

    var body: some View {
        ZStack {
            VeeexBanner()
                .ignoresSafeArea()
                .offset(y: -60)

            LinearGradient(
                colors: [
                    Color.black.opacity(0.30),
                    Color.black.opacity(0.70),
                    Color.black.opacity(0.94)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("VEEX")
                                .font(.system(size: 30, weight: .black))
                                .tracking(7)
                                .foregroundStyle(tinta)
                            Text("versión \(VeeexVersion.marketing)")
                                .font(.system(size: 9, weight: .bold))
                                .tracking(2)
                                .foregroundStyle(suave)
                        }
                        Spacer()
                        Text("Levi")
                            .font(.system(size: 11, weight: .heavy))
                            .tracking(2)
                            .foregroundStyle(.white.opacity(0.85))
                            .shadow(color: .black.opacity(0.85), radius: 4, y: 1)
                    }
                    .padding(.top, 18)

                    VStack(spacing: 7) {
                        Text("KEY")
                            .font(.system(size: 26, weight: .black))
                            .tracking(4)
                            .foregroundStyle(tinta)
                        Capsule()
                            .fill(rojo)
                            .frame(width: 34, height: 3)
                        Text("VEEX PREMIUM")
                            .font(.system(size: 11, weight: .black))
                            .tracking(3)
                            .foregroundStyle(rojo)
                    }

                    VeeexSupportBadge(
                        supported: VeeexSupport.isSupported,
                        detail: "\(VeeexSupport.currentText) · \(VeeexSupport.rangeText)"
                    )

                    if hasStored {
                        savedPanel
                    } else {
                        editor
                    }

                    Button {
                        if let url = URL(string: "https://t.me/Brouhsresellers_bot?start=gratis") {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "gift.fill")
                                .font(.system(size: 12))
                            Text("KEY GRATIS")
                                .font(.system(size: 12, weight: .black))
                                .tracking(1.6)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(rojo)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .frame(maxWidth: .infinity)
                        .background(caja)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(rojo.opacity(0.45), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 6) {
                        Circle().fill(rojo).frame(width: 5, height: 5)
                        Text("Saca tu key de 1 día en el bot.")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(suave)
                        Spacer()
                    }
                    .padding(.top, 2)

                    VeeexContacts(tint: tinta, edge: suave)
                    VeeexCopyright()
                    Spacer(minLength: 30)
                }
                .padding(.horizontal, 22)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear { key = storedKey }
    }

    private var savedPanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "person.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(rojo)
                VStack(alignment: .leading, spacing: 2) {
                    Text(storedKey)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(tinta)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("PERFIL")
                        .font(.system(size: 8, weight: .heavy))
                        .tracking(1.4)
                        .foregroundStyle(suave)
                }
                Spacer()
            }

            HStack(spacing: 6) {
                Text(expiry <= 0 ? "Permanente" : (storedActive ? "Vence en" : "Vencida"))
                    .font(.system(size: 10))
                    .foregroundStyle(suave)
                if expiry > 0 {
                    VeeexCountdown(expiry: expiry, tint: tinta)
                }
                Spacer()
            }

            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(VeeexLight.bad)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                if storedActive {
                    Button(action: openStored) {
                        HStack(spacing: 8) {
                            if busy { ProgressView().tint(.white) }
                            Text("ENTRAR")
                                .font(.system(size: 13, weight: .black))
                                .tracking(2)
                                .foregroundStyle(.white)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(rojo)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }

                Button(action: onDelete) {
                    Text("ELIMINAR KEY")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(caja)
                        .foregroundStyle(VeeexLight.bad)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(caja)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(rojo.opacity(0.30), lineWidth: 1)
        )
    }

    private var editor: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                TextField("", text: $key)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundStyle(tinta)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(rojo.opacity(0.55)).frame(height: 1.5)
                    }
                    .onChange(of: key) { newValue in
                        let normalized = VeeexKey.normalize(newValue)
                        if normalized != newValue { key = normalized }
                        error = nil
                    }

                Text(VeeexTier.premium.keyPlaceholder)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(suave)
            }

            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(VeeexLight.bad)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button(action: save) {
                HStack(spacing: 8) {
                    if busy { ProgressView().tint(.white) }
                    Text("GUARDAR KEY")
                        .font(.system(size: 13, weight: .black))
                        .tracking(1.6)
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(rojo)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(busy)
        }
    }

    private func openStored() {
        busy = true
        error = nil
        Task {
            let reply = await VeeexGate.open(key: storedKey, tier: .premium)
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

        busy = true
        error = nil
        Task {
            var stamp: Double = 0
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

            let reply = await VeeexGate.open(key: value, tier: .premium)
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
                        .foregroundStyle(VeeexLight.suave)
                    Spacer()
                    Text("VEEX PREMIUM")
                        .font(.system(size: 9, weight: .black))
                        .tracking(2.4)
                        .foregroundStyle(VeeexLight.rojo)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("ELIGE EL JUEGO")
                        .font(.system(size: 20, weight: .black))
                        .tracking(1.8)
                        .foregroundStyle(VeeexLight.tinta)
                    Capsule()
                        .fill(VeeexLight.rojo)
                        .frame(width: 30, height: 3)
                    Text("Los parches son distintos para cada versión.")
                        .font(.system(size: 10))
                        .foregroundStyle(VeeexLight.suave)
                }
                .padding(.top, 4)

                ForEach(VeeexGame.allCases) { option in
                    card(option)
                }

                VeeexContacts(
                    tint: VeeexLight.tinta,
                    edge: VeeexLight.linea,
                    surface: VeeexLight.caja,
                    label: VeeexLight.tinta
                )
                .padding(.top, 6)

                VeeexVersionTag()
                    .frame(maxWidth: .infinity, alignment: .center)
                VeeexCopyright()

                Spacer(minLength: 20)
            }
            .padding(20)
        }
        .background(Color.white.ignoresSafeArea())
        .preferredColorScheme(.light)
    }

    private func card(_ option: VeeexGame) -> some View {
        Button {
            guard option.available else { return }
            onPick(option)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13)
                        .fill(option.available ? VeeexLight.rojoSuave : Color(white: 0.97))
                        .frame(width: 52, height: 52)
                    if let icon = option.icon {
                        Image(uiImage: icon)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .opacity(option.available ? 1 : 0.45)
                    } else {
                        Image(systemName: "flame.fill")
                            .foregroundStyle(option.available ? VeeexLight.rojo : VeeexLight.tenue)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(option.title)
                        .font(.system(size: 14, weight: .black))
                        .tracking(0.8)
                        .foregroundStyle(option.available ? VeeexLight.tinta : VeeexLight.tenue)
                    Text(option.detail)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(VeeexLight.suave)
                }

                Spacer()

                if option.available {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(VeeexLight.rojo)
                } else {
                    Text("PRÓXIMAMENTE")
                        .font(.system(size: 8, weight: .heavy))
                        .tracking(1.2)
                        .foregroundStyle(VeeexLight.tenue)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .overlay(
                            Capsule().stroke(VeeexLight.linea, lineWidth: 1)
                        )
                }
            }
            .padding(14)
            .background(VeeexLight.caja)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(option.available ? VeeexLight.rojo.opacity(0.45) : VeeexLight.linea, lineWidth: 1)
            )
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
        case .armas: return "HOLOGRAMAS DE ARMAS"
        case .personaje: return "HOLOGRAMAS DE PERSONAJE"
        case .aim: return "AIMBOT"
        case .antena: return "AIMBOT CON ANTENA"
        }
    }

    var short: String {
        switch self {
        case .armas: return "Hologramas armas"
        case .personaje: return "Hologramas personaje"
        case .aim: return "Aimbot"
        case .antena: return "Aimbot antena"
        }
    }

    var detail: String {
        switch self {
        case .armas: return "Cambia el holograma del arma"
        case .personaje: return "Cambia el holograma del personaje"
        case .aim: return "Cabeza, cuello, pecho y drag"
        case .antena: return "Las mismas opciones con antena"
        }
    }

    var icon: String {
        switch self {
        case .armas: return "scope"
        case .personaje: return "person.fill"
        case .aim: return "dot.circle.and.cursorarrow"
        case .antena: return "dot.radiowaves.left.and.right"
        }
    }

    var isHolo: Bool { self == .armas || self == .personaje }
}

enum VeeexStage: Int, CaseIterable {
    case leyendo, restaurando, copiando

    var text: String {
        switch self {
        case .leyendo: return "Bajando paquete"
        case .restaurando: return "Restaurando anterior"
        case .copiando: return "Copiando archivos"
        }
    }
}

struct VeeexMenuView: View {
    let game: VeeexGame
    var onChangeGame: () -> Void
    var onSettings: () -> Void
    var onSignOut: () -> Void

    @AppStorage("veeex.key") private var storedKey = ""
    @AppStorage("veeex.expiry") private var expiryStamp = 0.0
    @AppStorage("veeex.aim") private var aimRaw = ""
    @AppStorage("veeex.holo") private var holoRaw = ""
    @AppStorage("veeex.onboarded") private var onboarded = false

    @State private var screen: VeeexTab?
    @State private var syncing = false
    @State private var queued = false
    @State private var errorText: String?
    @State private var applied = false
    @State private var showDone = false
    @State private var showSettings = false
    @State private var showManual = false
    @State private var syncTask: Task<Void, Never>?

    @State private var conflict: String?
    @State private var pendingAim: VeeexAim?
    @State private var pendingHolo: String?
    @State private var removing = false

    @State private var loading = true
    @State private var loadError: String?
    @State private var stage: VeeexStage?
    @State private var blobs: [String: Data] = [:]

    private var aim: VeeexAim? { VeeexAim(rawValue: aimRaw) }

    private var holos: Set<String> {
        Set(holoRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }

    private var hasSelection: Bool { aim != nil || !holos.isEmpty }

    private var weaponActive: String? { holos.first(where: VeeexCatalog.isWeapon) }
    private var pjActive: String? { holos.first(where: { !VeeexCatalog.isWeapon($0) }) }

    private func exists(_ name: String) -> Bool { VeeexCatalogStore.has(name) }

    private func holosFor(_ prefix: String) -> [String] {
        VeeexTier.premium.holoNames.filter { $0.hasPrefix(prefix) && exists($0) }
    }

    private var armasNames: [String] { holosFor(VeeexCatalog.weaponPrefix) }
    private var pjNames: [String] { holosFor(VeeexCatalog.pjPrefix) }

    private func aims(antena: Bool) -> [VeeexAim] {
        let todos: [VeeexAim] = antena
            ? [.headAntena, .cuelloAntena, .pechoAntena, .dragAntena]
            : [.head, .cuello, .pecho, .drag]
        return todos.filter { exists($0.packageName) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let screen {
                    sectionScreen(screen)
                } else {
                    hub
                }
            }
            .background(Color.white.ignoresSafeArea())
            .overlay(alignment: .top) {
                if showDone { doneBadge }
            }
            .overlay {
                if let stage { stageCover(stage) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { dock }
            .onAppear {
                Task { await loadCatalog() }
                if !onboarded {
                    showManual = true
                    onboarded = true
                }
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
                    if screen != nil {
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) { screen = nil }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11, weight: .bold))
                                Text("Menú")
                                    .font(.footnote)
                            }
                            .foregroundStyle(VeeexLight.tinta)
                        }
                    } else {
                        Button("Cambiar", action: onChangeGame)
                            .font(.footnote)
                            .foregroundStyle(VeeexLight.tinta)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .foregroundStyle(VeeexLight.rojo)
                    }
                }
            }
            .toolbarBackground(Color.white, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                VeeexSettingsView(onSignOut: {
                    showSettings = false
                    onSignOut()
                })
            }
            .sheet(isPresented: $showManual) { VeeexManualView() }
        }
        .preferredColorScheme(.light)
    }

    // MARK: Hub

    private var hub: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ZStack(alignment: .bottomLeading) {
                    Image("veeex_logo")
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)

                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.62)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                    .frame(height: 90)
                    .frame(maxHeight: .infinity, alignment: .bottom)

                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9))
                        Text("VEEX PREMIUM")
                            .font(.system(size: 10, weight: .black))
                            .tracking(2)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(VeeexLight.rojo))
                    .padding(12)
                }
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(VeeexLight.rojo.opacity(0.40), lineWidth: 1)
                )
                .shadow(color: VeeexLight.rojo.opacity(0.26), radius: 20, y: 8)

                header
                profileCard
                statusBar

                if hasSelection || applied {
                    Button(action: clearAll) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 12, weight: .black))
                            Text("QUITAR TODO")
                                .font(.system(size: 12, weight: .black))
                                .tracking(1.6)
                            Spacer()
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(
                                    LinearGradient(
                                        colors: [VeeexLight.rojo, VeeexLight.rojo.opacity(0.72)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                        .shadow(color: VeeexLight.rojo.opacity(0.32), radius: 12, y: 4)
                    }
                    .buttonStyle(.plain)
                }

                if let loadError {
                    errorCard(loadError)
                }

                if loading {
                    VeeexSkeleton()
                } else {
                    VStack(spacing: 10) {
                        ForEach(VeeexTab.allCases) { item in
                            hubCard(item)
                        }
                    }
                }

                VeeexContacts(
                    tint: VeeexLight.tinta,
                    edge: VeeexLight.linea,
                    surface: VeeexLight.caja,
                    label: VeeexLight.tinta
                )

                Button {
                    showManual = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "book")
                            .font(.system(size: 10))
                        Text("VER MANUAL")
                            .font(.system(size: 9, weight: .black))
                            .tracking(1.2)
                    }
                    .foregroundStyle(VeeexLight.suave)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)

                VeeexVersionTag()
                    .frame(maxWidth: .infinity, alignment: .center)

                VeeexCopyright()
            }
            .padding(20)
            .padding(.bottom, 6)
        }
    }

    private func hubCard(_ item: VeeexTab) -> some View {
        let activos = item == .armas ? armasNames.count : (item == .personaje ? pjNames.count : 0)
        let elegido = item == .armas
            ? weaponActive != nil
            : (item == .personaje ? pjActive != nil : (aim?.hasAntenna == (item == .antena)))

        return Button {
            withAnimation(.easeOut(duration: 0.18)) { screen = item }
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(spacing: 13) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13)
                        .fill(
                            LinearGradient(
                                colors: [VeeexLight.rojo, VeeexLight.rojo.opacity(0.62)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 46, height: 46)
                    Image(systemName: item.icon)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white)
                }
                .shadow(color: VeeexLight.rojo.opacity(0.30), radius: 8, y: 3)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.short)
                        .font(.system(size: 14, weight: .black))
                        .foregroundStyle(VeeexLight.tinta)
                    Text(item.detail)
                        .font(.system(size: 10))
                        .foregroundStyle(VeeexLight.suave)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                if item.isHolo {
                    Text(activos == 0 ? "PRONTO" : "\(activos)")
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .foregroundStyle(activos == 0 ? VeeexLight.tenue : .white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(activos == 0 ? VeeexLight.cajaAlta : VeeexLight.rojo)
                        )
                } else if elegido {
                    Circle()
                        .fill(VeeexLight.rojo)
                        .frame(width: 8, height: 8)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(VeeexLight.tenue)
            }
            .padding(13)
            .background(VeeexLight.hueso)
            .clipShape(RoundedRectangle(cornerRadius: 15))
            .overlay(
                RoundedRectangle(cornerRadius: 15)
                    .stroke(elegido ? VeeexLight.rojo.opacity(0.5) : VeeexLight.linea, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: Pantallas

    @ViewBuilder
    private func sectionScreen(_ item: VeeexTab) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 13)
                            .fill(
                                LinearGradient(
                                    colors: [VeeexLight.rojo, VeeexLight.rojo.opacity(0.58)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 44, height: 44)
                        Image(systemName: item.icon)
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .shadow(color: VeeexLight.rojo.opacity(0.32), radius: 10, y: 3)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.system(size: 15, weight: .black))
                            .foregroundStyle(VeeexLight.tinta)
                        Text(game.title)
                            .font(.system(size: 9, weight: .bold))
                            .tracking(1.4)
                            .foregroundStyle(VeeexLight.suave)
                    }
                    Spacer()
                }

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [VeeexLight.rojo, VeeexLight.rojo.opacity(0.25)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 3)

                if hasSelection || applied {
                    Button(action: clearAll) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 12, weight: .black))
                            Text("QUITAR TODO")
                                .font(.system(size: 12, weight: .black))
                                .tracking(1.6)
                            Spacer()
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(
                                    LinearGradient(
                                        colors: [VeeexLight.rojo, VeeexLight.rojo.opacity(0.72)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                        .shadow(color: VeeexLight.rojo.opacity(0.32), radius: 12, y: 4)
                    }
                    .buttonStyle(.plain)
                }

                switch item {
                case .armas:
                    holoList(weapon: true)
                case .personaje:
                    holoList(weapon: false)
                case .aim:
                    aimList(antena: false)
                case .antena:
                    aimList(antena: true)
                }

                VeeexContacts(
                    tint: VeeexLight.tinta,
                    edge: VeeexLight.linea,
                    surface: VeeexLight.caja,
                    label: VeeexLight.tinta
                )

                Text("Cierra el juego antes de tocar un parche.")
                    .font(.system(size: 10))
                    .foregroundStyle(VeeexLight.suave)
                    .frame(maxWidth: .infinity, alignment: .center)

                VeeexVersionTag()
                    .frame(maxWidth: .infinity, alignment: .center)
                VeeexCopyright()
            }
            .padding(20)
            .padding(.bottom, 6)
        }
    }

    private func holoNumbers(weapon: Bool) -> [Int] {
        let prefix = weapon ? VeeexCatalog.weaponPrefix : VeeexCatalog.pjPrefix
        let found = VeeexCatalogStore.names
            .filter { $0.hasPrefix(prefix) }
            .compactMap { Int($0.dropFirst(prefix.count)) }
            .sorted()
        if found.isEmpty {
            return Array(1...(weapon ? VeeexCatalog.holoCount : VeeexCatalog.pjCount))
        }
        return found
    }

    private func holoList(weapon: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Solo uno a la vez. Usa su botón para activarlo.")
                .font(.system(size: 10))
                .foregroundStyle(VeeexLight.suave)

            VStack(spacing: 10) {
                ForEach(holoNumbers(weapon: weapon), id: \.self) { number in
                    let name = VeeexCatalog.name(
                        weapon ? VeeexCatalog.weaponPrefix : VeeexCatalog.pjPrefix,
                        number
                    )
                    VeeexHoloTile(
                        number: number,
                        asset: VeeexCatalog.asset(weapon: weapon, number),
                        weapon: weapon,
                        active: holos.contains(name),
                        missing: !exists(name)
                    ) {
                        requestHolo(name, weapon: weapon)
                    }
                }
            }
        }
    }

    private func aimList(antena: Bool) -> some View {
        let lista = aims(antena: antena)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(VeeexLight.rojo)
                Text(antena
                     ? "Reemplaza al aimbot normal, no se pueden los dos."
                     : "Solo uno a la vez. Si eliges otro, el anterior se quita.")
                    .font(.system(size: 10))
                    .foregroundStyle(VeeexLight.suave)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if lista.isEmpty {
                Text("Todavía no hay parches en este apartado.")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(VeeexLight.suave)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 22)
                    .background(VeeexLight.hueso)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(VeeexLight.linea, lineWidth: 1)
                    )
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(lista.enumerated()), id: \.element) { index, option in
                        aimRow(option, number: index + 1)
                    }
                }
            }
        }
    }

    private func aimRow(_ option: VeeexAim, number: Int) -> some View {
        let active = aim == option
        let missing = !exists(option.packageName)
        return Button {
            requestAim(option)
        } label: {
            HStack(spacing: 11) {
                Text(String(format: "%02d", number))
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(active ? .white : VeeexLight.tenue)
                    .frame(width: 24, height: 24)
                    .background(active ? VeeexLight.rojo : VeeexLight.cajaAlta)
                    .clipShape(RoundedRectangle(cornerRadius: 7))

                VStack(alignment: .leading, spacing: 2) {
                    Text(option.menuLabel)
                        .font(.system(size: 14, weight: active ? .bold : .medium))
                        .foregroundStyle(VeeexLight.tinta)
                    Text(option.detail)
                        .font(.system(size: 9))
                        .foregroundStyle(VeeexLight.suave)
                }

                Spacer(minLength: 4)

                if missing {
                    Text("PRONTO")
                        .font(.system(size: 8, weight: .heavy))
                        .tracking(1)
                        .foregroundStyle(VeeexLight.tenue)
                } else {
                    Image(systemName: active ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17))
                        .foregroundStyle(active ? VeeexLight.rojo : VeeexLight.tenue)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(active ? VeeexLight.rojoSuave : VeeexLight.hueso)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(active ? VeeexLight.rojo.opacity(0.55) : VeeexLight.linea, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(missing ? 0.5 : 1)
        .disabled(missing)
    }

    // MARK: Piezas del menú

    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                if let icon = game.icon {
                    Image(uiImage: icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(game.title)
                        .font(.system(size: 15, weight: .black))
                        .foregroundStyle(VeeexLight.tinta)
                    Text("VEEX PREMIUM")
                        .font(.system(size: 9, weight: .black))
                        .tracking(2.4)
                        .foregroundStyle(VeeexLight.rojo)
                }
                Spacer()
                Text(VeeexVersion.marketing)
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .foregroundStyle(VeeexLight.rojo)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(VeeexLight.rojoSuave))
            }

            Capsule()
                .fill(
                    LinearGradient(
                        colors: [VeeexLight.rojo, VeeexLight.rojo.opacity(0.20)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 3)

            Text("MÉTODO 40%")
                .font(.system(size: 9, weight: .bold))
                .tracking(2.0)
                .foregroundStyle(VeeexLight.suave)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(
                    LinearGradient(
                        colors: [VeeexLight.caja, VeeexLight.hueso],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(VeeexLight.rojo.opacity(0.30), lineWidth: 1)
        )
    }

    private var profileCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.fill")
                .font(.system(size: 12))
                .foregroundStyle(VeeexLight.rojo)
            Text(storedKey)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(VeeexLight.suave)
                .lineLimit(1)
            Spacer()
            if expiryStamp <= 0 {
                Text("PERMANENTE")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(VeeexLight.tinta)
            } else {
                VeeexCountdown(expiry: expiryStamp)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(VeeexLight.caja)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var statusBar: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(applied ? VeeexLight.rojo : VeeexLight.tenue)
                .frame(width: 6, height: 6)
            Text(syncing ? "APLICANDO…" : (applied ? "ACTIVADO" : "ORIGINALES"))
                .font(.system(size: 9, weight: .black))
                .tracking(1.4)
                .foregroundStyle(applied ? VeeexLight.rojo : VeeexLight.tinta)
            Spacer()
        }
        .padding(.horizontal, 2)
    }

    private var dock: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(applied ? VeeexLight.rojo : VeeexLight.tenue)
                    .frame(width: 7, height: 7)
                Text(syncing ? "APLICANDO" : (applied ? "ACTIVO" : "ORIGINAL"))
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(1.1)
                    .foregroundStyle(applied ? VeeexLight.rojo : VeeexLight.tinta)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(VeeexLight.cajaAlta)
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
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(
                    Capsule().fill(
                        LinearGradient(
                            colors: [VeeexLight.rojo, VeeexLight.rojo.opacity(0.72)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .shadow(color: VeeexLight.rojo.opacity(0.35), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color.white)
        .overlay(alignment: .top) {
            Rectangle().fill(VeeexLight.linea).frame(height: 1)
        }
    }

    private var doneBadge: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(VeeexLight.rojo)
            Text("LISTO")
                .font(.system(size: 22, weight: .black))
                .tracking(4)
                .foregroundStyle(VeeexLight.tinta)
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 20)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(VeeexLight.rojo, lineWidth: 2)
        )
        .shadow(color: VeeexLight.rojo.opacity(0.35), radius: 24, y: 8)
        .padding(.top, 8)
        .transition(.scale(scale: 0.85).combined(with: .opacity))
    }

    private func stageCover(_ current: VeeexStage) -> some View {
        ZStack {
            Color.white.opacity(0.80).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 11) {
                ForEach(VeeexStage.allCases, id: \.rawValue) { item in
                    HStack(spacing: 8) {
                        Image(systemName: item.rawValue < current.rawValue
                              ? "checkmark.circle.fill"
                              : (item == current ? "circle.dotted" : "circle"))
                            .font(.system(size: 13))
                            .foregroundStyle(item.rawValue <= current.rawValue ? VeeexLight.rojo : VeeexLight.tenue)
                        Text(item.text)
                            .font(.system(size: 11, weight: item == current ? .bold : .medium))
                            .foregroundStyle(item.rawValue <= current.rawValue ? VeeexLight.tinta : VeeexLight.tenue)
                        Spacer()
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .frame(width: 250)
            .background(VeeexLight.caja)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(VeeexLight.rojo.opacity(0.35), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.10), radius: 20, y: 6)
        }
    }

    private func errorCard(_ message: String) -> some View {
        VStack(spacing: 10) {
            Text(message)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(VeeexLight.bad)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Button {
                    Task { await loadCatalog() }
                } label: {
                    Text("REINTENTAR")
                        .font(.system(size: 11, weight: .black))
                        .tracking(1.2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(VeeexLight.cajaAlta)
                        .foregroundStyle(VeeexLight.tinta)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)

                Button(action: onSettings) {
                    Text("VOLVER A ENTRAR")
                        .font(.system(size: 11, weight: .black))
                        .tracking(1.2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(VeeexLight.rojo)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(VeeexLight.caja)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(VeeexLight.bad.opacity(0.35), lineWidth: 1)
        )
    }

    private func loadCatalog() async {
        loading = true
        loadError = nil
        do {
            try await VeeexCatalogStore.load(free: VeeexKey.isFree(storedKey))
        } catch {
            loadError = error.localizedDescription
        }
        loading = false
        applied = VeeexRunner.activeReceipt() != nil
    }

    // MARK: Selección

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
            conflict = "Ya tienes \(current.menuLabel) activo. Solo se puede uno a la vez."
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
            conflict = "Ya tienes un holograma de \(weapon ? "armas" : "personaje") activo. Solo uno a la vez."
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
            let reply = await VeeexGate.open(key: storedKey, tier: .premium)
            if !reply.ok, reply.message != "Sin conexión" {
                blobs = [:]
                applied = false
                errorText = reply.message
                syncing = false
                return
            }
        }

        var needed: [String] = []
        if let aim { needed.append(aim.packageName) }
        needed.append(contentsOf: holos.sorted())
        blobs = blobs.filter { needed.contains($0.key) }

        do {
            stage = .leyendo
            for name in needed where blobs[name] == nil {
                blobs[name] = try await VeeexPackages.fetch(name)
            }

            stage = .restaurando
            if hasSelection {
                let a = aim
                let h = holos
                let g = game
                let snapshot = blobs
                try await Task.detached(priority: .userInitiated) {
                    try VeeexRunner.apply(aim: a, holos: h, game: g, blobs: snapshot)
                }.value
                stage = .copiando
                try? await Task.sleep(nanoseconds: 260_000_000)
                stage = nil
                applied = true
                VeeexSound.play(removing ? "voz_desactivado" : "voz_activado", fallback: false)
                flashDone()
            } else {
                try await Task.detached(priority: .userInitiated) {
                    try VeeexRunner.restoreActive()
                }.value
                stage = nil
                applied = VeeexRunner.activeReceipt() != nil
                VeeexSound.play("voz_desactivado", fallback: false)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            stage = nil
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
    var onSignOut: () -> Void

    @AppStorage("veeex.key") private var storedKey = ""
    @AppStorage("veeex.expiry") private var expiryStamp = 0.0
    @Environment(\.dismiss) private var dismiss

    @State private var paused = false
    @State private var showManual = false
    @State private var showLogs = false
    @State private var copiedKey = false
    @State private var copiedReport = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Capsule()
                            .fill(VeeexLight.rojo)
                            .frame(width: 14, height: 4)
                        Text("VEEX PREMIUM")
                            .font(.system(size: 10, weight: .black))
                            .tracking(2.6)
                            .foregroundStyle(VeeexLight.rojo)
                        Spacer()
                    }
                    .padding(.horizontal, 2)
                    .padding(.bottom, 2)

                    row(icon: "key.fill", title: "KEY") {
                        Button {
                            UIPasteboard.general.string = storedKey
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            copiedKey = true
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 1_400_000_000)
                                copiedKey = false
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(storedKey)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(VeeexLight.tinta)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.6)
                                Image(systemName: copiedKey ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10))
                                    .foregroundStyle(VeeexLight.rojo)
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    row(icon: "clock.fill", title: "TIEMPO RESTANTE") {
                        if expiryStamp <= 0 {
                            Text("Permanente")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(VeeexLight.tinta)
                        } else {
                            VeeexCountdown(expiry: expiryStamp, size: 12)
                        }
                    }

                    row(icon: "iphone", title: "iOS") {
                        Text(VeeexSupport.currentText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(VeeexLight.tinta)
                    }

                    row(icon: "cpu", title: "MOTOR") {
                        Text(SandboxAccess.backend.displayName)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(VeeexLight.tinta)
                    }

                    Button {
                        UIPasteboard.general.string = VeeexReport.text(
                            lastError: nil,
                            paquetes: VeeexCatalogStore.names.count
                        )
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        copiedReport = true
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_400_000_000)
                            copiedReport = false
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: copiedReport ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 12))
                            Text(copiedReport ? "REPORTE COPIADO" : "COPIAR REPORTE")
                                .font(.system(size: 11, weight: .black))
                                .tracking(1.2)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .background(VeeexLight.cajaAlta)
                        .foregroundStyle(VeeexLight.tinta)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)

                    row(icon: "checkmark.seal.fill", title: "SOPORTADO") {
                        Text(VeeexSupport.rangeText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(VeeexLight.tinta)
                    }

                    row(icon: paused ? "pause.circle.fill" : "play.circle.fill", title: "APP") {
                        Text(paused ? "PAUSADA" : "ABIERTA")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(VeeexLight.tinta)
                    }

                    row(icon: "tag.fill", title: "VERSIÓN") {
                        Text("veex \(VeeexVersion.marketing)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(VeeexLight.tinta)
                    }

                    Button {
                        showManual = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "book")
                                .font(.system(size: 12))
                            Text("VER MANUAL")
                                .font(.system(size: 11, weight: .black))
                                .tracking(1.2)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .background(VeeexLight.caja)
                        .foregroundStyle(VeeexLight.tinta)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(VeeexLight.tinta.opacity(0.25), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        showLogs = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "apple.terminal")
                                .font(.system(size: 12))
                            Text("REGISTROS")
                                .font(.system(size: 11, weight: .black))
                                .tracking(1.2)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .background(VeeexLight.caja)
                        .foregroundStyle(VeeexLight.tinta)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(VeeexLight.tinta.opacity(0.25), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        onSignOut()
                    } label: {
                        Text("CERRAR SESIÓN")
                            .font(.system(size: 12, weight: .black))
                            .tracking(1.6)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(VeeexLight.caja)
                            .foregroundStyle(VeeexLight.bad)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(VeeexLight.bad.opacity(0.5), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)

                    VeeexContacts(
                        tint: VeeexLight.tinta,
                        edge: VeeexLight.linea,
                        surface: VeeexLight.caja,
                        label: VeeexLight.tinta
                    )
                    .padding(.top, 6)

                    VeeexCopyright()
                        .padding(.top, 4)
                }
                .padding(20)
            }
            .background(Color.white.ignoresSafeArea())
            .navigationTitle("AJUSTES")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cerrar") { dismiss() }
                        .font(.footnote)
                        .foregroundStyle(VeeexLight.tinta)
                }
            }
            .toolbarBackground(Color.white, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $showManual) { VeeexManualView() }
            .sheet(isPresented: $showLogs) { LogView() }
        }
        .preferredColorScheme(.light)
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
                .foregroundStyle(VeeexLight.tinta)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(VeeexLight.suave)
            Spacer(minLength: 10)
            content()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(VeeexLight.caja)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
