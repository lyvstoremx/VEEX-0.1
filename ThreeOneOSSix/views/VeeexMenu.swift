//
//  VeeexMenu.swift
//  VEEX
//

import SwiftUI
import UIKit
import ObjectiveC
import CryptoKit
import Security
import AVFoundation
import AudioToolbox

// MARK: - Tema

enum VeeexTheme {
    static let background = Color.black
    static let surface = Color(white: 0.075)
    static let surfaceHigh = Color(white: 0.14)
    static let accent = Color(white: 0.93)
    static let edge = Color(white: 0.55)
    static let silver = Color(white: 0.82)
    static let textSecondary = Color(white: 0.52)
    static let good = Color(white: 0.96)
    static let soportado = Color(red: 0.22, green: 0.85, blue: 0.48)
    static let bad = Color(red: 1.0, green: 0.30, blue: 0.30)
    static let holoRojo = Color(red: 0.92, green: 0.20, blue: 0.20)
    static let holoNegro = Color(white: 0.96)

    static let chrome = LinearGradient(
        stops: [
            .init(color: Color(white: 0.99), location: 0.0),
            .init(color: Color(white: 0.74), location: 0.30),
            .init(color: Color(white: 0.46), location: 0.50),
            .init(color: Color(white: 0.90), location: 0.72),
            .init(color: Color(white: 0.62), location: 1.0)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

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

// MARK: - Lanzador

enum VeeexLauncher {
    static let freeFireBundleID = "com.dts.freefireth"

    @discardableResult
    static func openFreeFire() -> Bool {
        if openWithWorkspace(bundleID: freeFireBundleID) { return true }
        if let url = URL(string: "freefire://") {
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
        let raw = [base, vendor, AppInfo.machineName, UIDevice.current.systemVersion]
            .joined(separator: "|")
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
    private static let base = "https://raw.githubusercontent.com/lyvstoremx/VEEX-0.1/main/estado.json"

    struct Info {
        let maintenance: Bool
        let message: String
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
            let flag = (body["mantenimiento"] as? Bool) ?? false
            let message = (body["mensaje"] as? String) ?? ""
            return Info(maintenance: flag, message: message)
        } catch {
            return nil
        }
    }
}

// MARK: - Admin

enum VeeexAdmin {
    private static let api = "https://api.github.com/repos/lyvstoremx/VEEX-0.1/contents/estado.json"
    private static let tokenKey = "veeex.token"
    static let defaultMessage = "Estamos actualizando VEEX. Vuelve en un rato."

    static var token: String {
        get { UserDefaults.standard.string(forKey: tokenKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: tokenKey) }
    }

    static var hasToken: Bool { !token.isEmpty }

    static func setMaintenance(_ enabled: Bool) async throws {
        guard let url = URL(string: api) else { throw VeeexError.adminFailed }
        let auth = token
        guard !auth.isEmpty else { throw VeeexError.adminFailed }

        var get = URLRequest(url: url)
        get.setValue("Bearer \(auth)", forHTTPHeaderField: "authorization")
        get.setValue("application/vnd.github+json", forHTTPHeaderField: "accept")
        let (data, response) = try await URLSession.shared.data(for: get)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sha = body["sha"] as? String else {
            throw VeeexError.adminFailed
        }

        let json: [String: Any] = ["mantenimiento": enabled, "mensaje": defaultMessage]
        let content = (try? JSONSerialization.data(
            withJSONObject: json,
            options: [.prettyPrinted, .sortedKeys]
        )) ?? Data()

        let payload: [String: Any] = [
            "message": enabled ? "Pausar VEEX" : "Reanudar VEEX",
            "content": content.base64EncodedString(),
            "sha": sha,
            "branch": "main"
        ]

        var put = URLRequest(url: url)
        put.httpMethod = "PUT"
        put.setValue("Bearer \(auth)", forHTTPHeaderField: "authorization")
        put.setValue("application/vnd.github+json", forHTTPHeaderField: "accept")
        put.setValue("application/json", forHTTPHeaderField: "content-type")
        put.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (_, putResponse) = try await URLSession.shared.data(for: put)
        guard let putHTTP = putResponse as? HTTPURLResponse,
              (200...299).contains(putHTTP.statusCode) else {
            throw VeeexError.adminFailed
        }
    }
}

// MARK: - Servidor

enum VeeexAuth {
    static let endpoint = URL(string: "https://nanofire-keys.lyvstoremxweb.workers.dev/validate")!
    static let appSecret = "NANO-8471-KQ2M"

    struct Outcome {
        let ok: Bool
        let expiresAt: Double?
        let message: String
    }

    static func check(_ key: String) async -> Outcome {
        let normalized = VeeexKey.normalize(key)
        if normalized == VeeexKey.master {
            return Outcome(ok: true, expiresAt: 0, message: "")
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(appSecret, forHTTPHeaderField: "x-app-secret")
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
        default: return "No se pudo validar"
        }
    }
}

// MARK: - Soporte

enum VeeexSupport {
    static let rangeText = "iOS 17.0 a 27.2.1"
    private static let minimumMajor = 17
    private static let maximumMajor = 27
    private static let maximumMinor = 2
    private static let maximumPatch = 1

    static var isSupported: Bool {
        let v = AppInfo.versionTuple
        if v.major < minimumMajor { return false }
        if v.major > maximumMajor { return false }
        if v.major == maximumMajor {
            if v.minor > maximumMinor { return false }
            if v.minor == maximumMinor && v.patch > maximumPatch { return false }
        }
        return true
    }

    static var currentText: String { "iOS \(AppInfo.osVersion)" }
}

// MARK: - Keys

enum VeeexKey {
    static let master = "LEVIADMIN2004"
    private static let veeexPattern = #"^VEEX-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$"#
    private static let legacyPattern = #"^NANO-[A-Z0-9]{4}-[A-Z0-9]{4}$"#

    static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func isValidFormat(_ key: String) -> Bool {
        let value = normalize(key)
        if value == master { return true }
        if value.range(of: veeexPattern, options: .regularExpression) != nil { return true }
        return value.range(of: legacyPattern, options: .regularExpression) != nil
    }

    static func isMaster(_ key: String) -> Bool {
        normalize(key) == master
    }

    static func isActive(_ key: String, expiry: Double) -> Bool {
        guard isValidFormat(key) else { return false }
        if isMaster(key) { return true }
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

    static var withoutAntenna: [VeeexAim] { [.head, .drag, .cuello, .pecho] }
    static var withAntenna: [VeeexAim] { [.headAntena, .dragAntena, .cuelloAntena, .pechoAntena] }
}

enum VeeexMagic: String, CaseIterable, Identifiable, Hashable {
    case normal, antena

    var id: String { rawValue }
    var packageName: String { self == .normal ? "balas_magicas" : "balas_magicas_antena" }
    var label: String { self == .normal ? "Balas mágicas" : "Balas mágicas con antena" }
}

enum VeeexHolo: String, CaseIterable, Identifiable, Hashable {
    case personajeRojo = "holo_personaje_rojo"
    case armasRojo = "holo_armas_rojo"
    case personajeNegro = "holo_personaje_negro"
    case armasNegro = "holo_armas_negro"

    var id: String { rawValue }
    var packageName: String { rawValue }
    var esRojo: Bool { rawValue.contains("rojo") }

    var label: String {
        switch self {
        case .armasNegro: return "Armas negro"
        case .armasRojo: return "Armas rojo"
        case .personajeNegro: return "Personaje negro"
        case .personajeRojo: return "Personaje rojo"
        }
    }

    static var rojos: [VeeexHolo] { [.personajeRojo, .armasRojo] }
    static var negros: [VeeexHolo] { [.personajeNegro, .armasNegro] }
}

enum VeeexError: LocalizedError {
    case missingPackage(String)
    case nothingSelected
    case adminFailed

    var errorDescription: String? {
        switch self {
        case .missingPackage(let name):
            return "Falta el parche \(name) dentro de la app."
        case .nothingSelected:
            return "Selecciona al menos una opción."
        case .adminFailed:
            return "No se pudo cambiar el estado. Revisa el token."
        }
    }
}

// MARK: - Composición

enum VeeexComposer {
    static let packagePassword = "9"
    static let projectID = UUID(uuidString: "5A9C41E7-2D63-4F10-9B84-7C1E2A3D4F60")!
    static let folder = "Patches"
    private static var prewarmed = false

    static var allPackageNames: [String] {
        VeeexAim.allCases.map(\.packageName)
            + VeeexMagic.allCases.map(\.packageName)
            + VeeexHolo.allCases.map(\.packageName)
    }

    static func packageURL(_ name: String) throws -> URL {
        guard let url = Bundle.main.url(
            forResource: name,
            withExtension: "3106",
            subdirectory: folder
        ) else {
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

    static func build(aim: VeeexAim?, magic: VeeexMagic?, holos: Set<VeeexHolo>) throws -> PatchProject {
        var names: [String] = []
        if let aim { names.append(aim.packageName) }
        if let magic { names.append(magic.packageName) }
        names.append(contentsOf: VeeexHolo.allCases
            .filter { holos.contains($0) }
            .map(\.packageName))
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
                let target = "D\0\(directory.bundleID)\0\(directory.relativePath)"
                guard seenTargets.insert(target).inserted else { continue }
                directories.append(PatchDirectory(
                    bundleID: directory.bundleID,
                    relativePath: directory.relativePath
                ))
            }

            for rule in decoded.project.rules {
                let target = "R\0\(rule.bundleID)\0\(rule.relativePath)"
                guard seenTargets.insert(target).inserted else { continue }
                rules.append(PatchRule(
                    bundleID: rule.bundleID,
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

    static func apply(aim: VeeexAim?, magic: VeeexMagic?, holos: Set<VeeexHolo>) throws {
        if let receipt = activeReceipt() { try restore(receipt) }
        let project = try VeeexComposer.build(aim: aim, magic: magic, holos: holos)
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

    var body: some View {
        VStack(spacing: compact ? 4 : 10) {
            Text("BY LEVI")
                .font(.system(size: 8, weight: .semibold))
                .tracking(3.5)
                .foregroundStyle(VeeexTheme.textSecondary)

            HStack(alignment: .center, spacing: 8) {
                Text("VEEX")
                    .font(.system(size: compact ? 26 : 42, weight: .black, design: .rounded))
                    .italic()
                    .foregroundStyle(VeeexTheme.chrome)
                    .shadow(color: .white.opacity(0.55), radius: compact ? 6 : 14)

                Text("0.1")
                    .font(.system(size: compact ? 9 : 12, weight: .heavy))
                    .tracking(1)
                    .foregroundStyle(VeeexTheme.edge)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .overlay(Capsule().stroke(VeeexTheme.edge.opacity(0.8), lineWidth: 1))
            }
        }
    }
}

struct VeeexContacts: View {
    var body: some View {
        VStack(spacing: 8) {
            contact(
                icon: "paperplane.fill",
                title: "Contacto",
                detail: "@levibrouh",
                url: "https://t.me/levibrouh"
            )
            contact(
                icon: "megaphone.fill",
                title: "Canal",
                detail: "@levibrouhs",
                url: "https://t.me/levibrouhs"
            )
        }
    }

    private func contact(icon: String, title: String, detail: String, url: String) -> some View {
        Button {
            if let target = URL(string: url) {
                UIApplication.shared.open(target)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(VeeexTheme.silver)
                Text(title)
                    .fontWeight(.semibold)
                    .foregroundStyle(VeeexTheme.silver)
                Spacer()
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(VeeexTheme.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(VeeexTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(VeeexTheme.edge.opacity(0.28), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

struct VeeexOpenButton: View {
    var body: some View {
        Button {
            VeeexLauncher.openFreeFire()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "play.fill")
                    .font(.system(size: 12))
                Text("ABRIR FREE FIRE")
                    .font(.system(size: 13, weight: .bold))
                    .tracking(1.5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(VeeexTheme.surface)
            .foregroundStyle(VeeexTheme.silver)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white.opacity(0.5), lineWidth: 1)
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
                .foregroundStyle(VeeexTheme.textSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(VeeexTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(tint.opacity(0.4), lineWidth: 1)
        )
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
                    .shadow(color: tint.opacity(0.8), radius: 5)
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(tint)
                Spacer()
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(VeeexTheme.textSecondary)
                }
            }
            VStack(alignment: .leading, spacing: 2) { content }
                .padding(14)
                .background(VeeexTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(tint.opacity(0.26), lineWidth: 1)
                )
        }
    }
}

struct VeeexCountdown: View {
    let expiry: Double
    var size: CGFloat = 11

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { _ in
            Text(VeeexKey.remainingText(expiry))
                .font(.system(size: size, weight: .bold, design: .monospaced))
                .foregroundStyle(expiry <= 0 ? VeeexTheme.good : VeeexTheme.silver)
        }
    }
}

struct VeeexSplashView: View {
    @State private var pulse = false

    var body: some View {
        ZStack {
            VeeexTheme.background.ignoresSafeArea()

            VStack(spacing: 24) {
                Spacer()

                VeeexLogo()
                    .scaleEffect(pulse ? 1.05 : 0.96)
                    .shadow(color: .white.opacity(pulse ? 0.5 : 0.12), radius: 26)
                    .animation(
                        .easeInOut(duration: 1.15).repeatForever(autoreverses: true),
                        value: pulse
                    )

                Text("CARGANDO…")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(3.5)
                    .foregroundStyle(VeeexTheme.textSecondary)

                ProgressView()
                    .tint(.white)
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
    }
}

struct VeeexMaintenanceView: View {
    let message: String
    let canEnterKey: Bool
    var onRetry: () -> Void
    var onKey: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 44)
                VeeexLogo()

                VStack(spacing: 10) {
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(VeeexTheme.silver)
                        .shadow(color: .white.opacity(0.5), radius: 16)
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
                        .stroke(Color.white.opacity(0.35), lineWidth: 1)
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
                    .background(VeeexTheme.surface)
                    .foregroundStyle(VeeexTheme.silver)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.white.opacity(0.5), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                if canEnterKey {
                    Button(action: onKey) {
                        Text("PONER KEY")
                            .font(.system(size: 12, weight: .black))
                            .tracking(1.6)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(VeeexTheme.chrome)
                            .foregroundStyle(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .shadow(color: .white.opacity(0.3), radius: 14)
                    }
                    .buttonStyle(.plain)
                }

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
    }
}

// MARK: - Raíz

struct VeeexRootView: View {
    @AppStorage("veeex.key") private var storedKey = ""
    @AppStorage("veeex.expiry") private var expiryStamp = 0.0
    @State private var showKeyScreen = false
    @State private var showSplash = true
    @State private var maintenance: String?
    @Environment(\.scenePhase) private var scenePhase

    private var isActive: Bool {
        VeeexKey.isActive(storedKey, expiry: expiryStamp)
    }

    private var isAdmin: Bool {
        VeeexKey.isMaster(storedKey)
    }

    var body: some View {
        ZStack {
            VeeexTheme.background.ignoresSafeArea()

            if showSplash {
                VeeexSplashView()
                    .transition(.opacity)
            } else if !VeeexSupport.isSupported {
                VeeexUnsupportedView()
            } else if let maintenance, !isAdmin, !showKeyScreen {
                VeeexMaintenanceView(
                    message: maintenance,
                    canEnterKey: storedKey.isEmpty,
                    onRetry: { Task { await checkState() } },
                    onKey: { showKeyScreen = true }
                )
            } else if isActive && !showKeyScreen {
                VeeexMenuView(
                    onSettings: { showKeyScreen = true },
                    onSignOut: signOut
                )
            } else {
                VeeexKeyView(
                    storedKey: storedKey,
                    expiry: expiryStamp,
                    onSave: save,
                    onDelete: delete,
                    onEnter: enter
                )
            }
        }
        .tint(VeeexTheme.accent)
        .preferredColorScheme(.dark)
        .task { await boot() }
        .onChange(of: scenePhase) { phase in
            guard phase == .active, !showSplash else { return }
            Task { await checkState() }
        }
    }

    private func boot() async {
        VeeexSound.play("voz_bienvenida", fallback: false)
        let info = await VeeexState.fetch()
        if VeeexSupport.isSupported {
            Task.detached(priority: .utility) { VeeexComposer.prewarm() }
        }
        try? await Task.sleep(nanoseconds: 2_200_000_000)
        withAnimation(.easeInOut(duration: 0.35)) { showSplash = false }
        if let info, info.maintenance {
            maintenance = info.message.isEmpty ? VeeexAdmin.defaultMessage : info.message
        }
        await revalidate()
    }

    private func checkState() async {
        guard let info = await VeeexState.fetch() else { return }
        await MainActor.run {
            maintenance = info.maintenance
                ? (info.message.isEmpty ? VeeexAdmin.defaultMessage : info.message)
                : nil
        }
    }

    private func revalidate() async {
        guard !storedKey.isEmpty else { return }
        let outcome = await VeeexAuth.check(storedKey)
        await MainActor.run {
            if outcome.ok {
                if let expiry = outcome.expiresAt { expiryStamp = expiry }
            } else if outcome.message != "Sin conexión" {
                delete()
                showKeyScreen = true
            }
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
    }

    private func enter() {
        showKeyScreen = false
    }

    private func signOut() {
        delete()
        showKeyScreen = true
    }
}

struct VeeexKeyView: View {
    var storedKey: String
    var expiry: Double
    var onSave: (String, Double) -> Void
    var onDelete: () -> Void
    var onEnter: () -> Void

    @State private var key = ""
    @State private var error: String?
    @State private var busy = false

    private var hasStored: Bool { !storedKey.isEmpty }
    private var storedActive: Bool { VeeexKey.isActive(storedKey, expiry: expiry) }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Spacer(minLength: 26)
                VeeexLogo()

                VeeexSupportBadge(
                    supported: VeeexSupport.isSupported,
                    detail: VeeexSupport.currentText
                )

                if hasStored {
                    savedPanel
                } else {
                    editor
                }

                VeeexOpenButton()

                VeeexContacts()
                Spacer(minLength: 20)
            }
            .padding(22)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { key = storedKey }
    }

    private var savedPanel: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: storedActive ? "key.fill" : "key.slash.fill")
                    .foregroundStyle(storedActive ? VeeexTheme.good : VeeexTheme.bad)
                Text(storedKey)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(VeeexTheme.silver)
                Spacer()
            }

            HStack(spacing: 6) {
                Text(storedActive ? "Vence en" : "Vencida")
                    .font(.system(size: 10))
                    .foregroundStyle(VeeexTheme.textSecondary)
                VeeexCountdown(expiry: expiry)
                Spacer()
            }

            if storedActive {
                Button(action: onEnter) {
                    Text("ENTRAR")
                        .font(.system(size: 14, weight: .black))
                        .tracking(2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(VeeexTheme.chrome)
                        .foregroundStyle(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .shadow(color: .white.opacity(0.35), radius: 12)
                }
                .buttonStyle(.plain)
            }

            Button(action: onDelete) {
                Text("ELIMINAR KEY")
                    .font(.system(size: 12, weight: .bold))
                    .tracking(1.5)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(VeeexTheme.surface)
                    .foregroundStyle(VeeexTheme.silver)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(VeeexTheme.bad.opacity(0.45), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(VeeexTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(VeeexTheme.edge.opacity(0.3), lineWidth: 1)
        )
    }

    private var editor: some View {
        VStack(spacing: 10) {
            TextField("VEEX-XXXX-XXXX-XXXX", text: $key)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(VeeexTheme.silver)
                .padding(14)
                .background(VeeexTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(VeeexTheme.edge.opacity(0.45), lineWidth: 1)
                )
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

            Button(action: save) {
                HStack(spacing: 8) {
                    if busy { ProgressView().tint(.black) }
                    Text("GUARDAR KEY")
                        .font(.system(size: 15, weight: .black))
                        .tracking(2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(VeeexTheme.chrome)
                .foregroundStyle(.black)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .shadow(color: .white.opacity(0.35), radius: 14)
            }
            .buttonStyle(.plain)
            .disabled(busy)
        }
    }

    private func save() {
        let value = VeeexKey.normalize(key)
        guard VeeexKey.isValidFormat(value) else {
            error = "Key inválida"
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        busy = true
        error = nil
        Task {
            let outcome = await VeeexAuth.check(value)
            await MainActor.run {
                busy = false
                if outcome.ok {
                    onSave(value, outcome.expiresAt ?? 0)
                } else {
                    error = outcome.message
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                }
            }
        }
    }
}

// MARK: - Menú

struct VeeexMenuView: View {
    var onSettings: () -> Void
    var onSignOut: () -> Void

    @AppStorage("veeex.key") private var storedKey = ""
    @AppStorage("veeex.expiry") private var expiryStamp = 0.0
    @AppStorage("veeex.aim") private var aimRaw = ""
    @AppStorage("veeex.magic") private var magicRaw = ""
    @AppStorage("veeex.holo.armasNegro") private var holoArmasNegro = false
    @AppStorage("veeex.holo.armasRojo") private var holoArmasRojo = false
    @AppStorage("veeex.holo.personajeNegro") private var holoPersonajeNegro = false
    @AppStorage("veeex.holo.personajeRojo") private var holoPersonajeRojo = false

    @State private var syncing = false
    @State private var queued = false
    @State private var errorText: String?
    @State private var applied = false
    @State private var showDone = false
    @State private var showSettings = false
    @State private var syncTask: Task<Void, Never>?
    @State private var proxy: ScrollViewProxy?

    private var aim: VeeexAim? { VeeexAim(rawValue: aimRaw) }
    private var magic: VeeexMagic? { VeeexMagic(rawValue: magicRaw) }

    private var holos: Set<VeeexHolo> {
        var set = Set<VeeexHolo>()
        if holoArmasNegro { set.insert(.armasNegro) }
        if holoArmasRojo { set.insert(.armasRojo) }
        if holoPersonajeNegro { set.insert(.personajeNegro) }
        if holoPersonajeRojo { set.insert(.personajeRojo) }
        return set
    }

    private var hasSelection: Bool { aim != nil || magic != nil || !holos.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        metodoHeader

                        VeeexLogo(compact: true)
                            .frame(maxWidth: .infinity)

                        licenseBar
                        statusBar

                        VeeexSection(
                            title: "HOLOGRAMAS ROJOS",
                            subtitle: "se pueden mezclar",
                            tint: VeeexTheme.holoRojo
                        ) {
                            holoRow(.personajeRojo)
                            holoRow(.armasRojo)
                        }

                        VeeexSection(
                            title: "HOLOGRAMAS NEGROS",
                            subtitle: "se pueden mezclar",
                            tint: VeeexTheme.holoNegro
                        ) {
                            holoRow(.personajeNegro)
                            holoRow(.armasNegro)
                        }

                        VeeexSection(title: "AIMBOT", subtitle: "solo uno a la vez") {
                            ForEach(VeeexAim.withoutAntenna) { aimRow($0) }
                        }

                        VeeexSection(title: "AIMBOT CON ANTENA", subtitle: "reemplaza al anterior") {
                            ForEach(VeeexAim.withAntenna) { aimRow($0) }
                        }

                        VeeexSection(title: "BALAS MÁGICAS", subtitle: "solo una a la vez") {
                            ForEach(VeeexMagic.allCases) { magicRow($0) }
                        }

                        if hasSelection {
                            Button(action: clearAll) {
                                Text("QUITAR TODO")
                                    .font(.system(size: 12, weight: .bold))
                                    .tracking(1.6)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(VeeexTheme.surface)
                                    .foregroundStyle(VeeexTheme.silver)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(VeeexTheme.edge.opacity(0.4), lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }

                        VeeexOpenButton()
                            .id("bottom")

                        VeeexContacts()
                            .padding(.top, 4)

                        Text("Cierra Free Fire antes de tocar un parche.")
                            .font(.system(size: 10))
                            .foregroundStyle(VeeexTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .padding(20)
                }
                .background(VeeexTheme.background.ignoresSafeArea())
                .overlay {
                    if showDone {
                        doneBadge
                    }
                }
                .onAppear {
                    proxy = reader
                    applied = VeeexRunner.activeReceipt() != nil
                }
                .alert("Error", isPresented: Binding(
                    get: { errorText != nil },
                    set: { if !$0 { errorText = nil } }
                )) {
                    Button("Cerrar", role: .cancel) { errorText = nil }
                } message: {
                    Text(errorText ?? "")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Salir", action: onSignOut)
                        .font(.footnote)
                        .foregroundStyle(VeeexTheme.textSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .foregroundStyle(VeeexTheme.silver)
                    }
                }
            }
            .toolbarBackground(VeeexTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                VeeexSettingsView(onSignOut: {
                    showSettings = false
                    onSignOut()
                })
            }
        }
    }

    private var metodoHeader: some View {
        VStack(spacing: 12) {
            Text("USAR MÉTODO 40%")
                .font(.system(size: 21, weight: .black))
                .tracking(2.2)
                .foregroundStyle(VeeexTheme.chrome)
                .shadow(color: .white.opacity(0.55), radius: 10)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [Color(white: 0.20), VeeexTheme.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.white.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: .white.opacity(0.18), radius: 16)
    }

    private var doneBadge: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(VeeexTheme.chrome)
                .shadow(color: .white.opacity(0.95), radius: 24)
            Text("LISTO")
                .font(.system(size: 28, weight: .black))
                .tracking(5)
                .foregroundStyle(VeeexTheme.chrome)
                .shadow(color: .white.opacity(0.6), radius: 10)
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 26)
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(VeeexTheme.surface.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24)
                .stroke(Color.white.opacity(0.85), lineWidth: 2)
        )
        .shadow(color: .white.opacity(0.45), radius: 30)
        .transition(.scale(scale: 0.85).combined(with: .opacity))
    }

    private var licenseBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "key.fill")
                .font(.system(size: 10))
                .foregroundStyle(VeeexTheme.silver)
            Text(storedKey)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(VeeexTheme.textSecondary)
                .lineLimit(1)
            Spacer()
            VeeexCountdown(expiry: expiryStamp, size: 10)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(VeeexTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(VeeexTheme.edge.opacity(0.25), lineWidth: 1)
        )
    }

    private var statusBar: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(syncing || applied ? Color.white : VeeexTheme.edge)
                .frame(width: 7, height: 7)
                .shadow(color: .white.opacity(syncing || applied ? 0.9 : 0.35), radius: 6)
            Text(syncing ? "APLICANDO…" : (applied ? "ACTIVADO" : "ORIGINALES"))
                .font(.system(size: 10, weight: .bold))
                .tracking(1.5)
                .foregroundStyle(applied || syncing ? Color.white : VeeexTheme.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 2)
    }

    private func aimRow(_ option: VeeexAim) -> some View {
        Toggle(isOn: Binding(
            get: { aim == option },
            set: { isOn in
                if isOn {
                    aimRaw = option.rawValue
                } else if aim == option {
                    aimRaw = ""
                }
                UISelectionFeedbackGenerator().selectionChanged()
                scheduleSync()
            }
        )) {
            HStack(spacing: 8) {
                Text(option.label)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(VeeexTheme.silver)
                if option.hasAntenna {
                    Text("ANTENA")
                        .font(.system(size: 8, weight: .heavy))
                        .tracking(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .overlay(Capsule().stroke(Color.white.opacity(0.55), lineWidth: 1))
                }
            }
        }
        .tint(Color(white: 0.92))
        .padding(.vertical, 5)
    }

    private func magicRow(_ option: VeeexMagic) -> some View {
        Toggle(isOn: Binding(
            get: { magic == option },
            set: { isOn in
                if isOn {
                    magicRaw = option.rawValue
                } else if magic == option {
                    magicRaw = ""
                }
                UISelectionFeedbackGenerator().selectionChanged()
                scheduleSync()
            }
        )) {
            HStack(spacing: 8) {
                Text(option.label)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(VeeexTheme.silver)
                if option == .antena {
                    Text("ANTENA")
                        .font(.system(size: 8, weight: .heavy))
                        .tracking(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .overlay(Capsule().stroke(Color.white.opacity(0.55), lineWidth: 1))
                }
            }
        }
        .tint(Color(white: 0.92))
        .padding(.vertical, 5)
    }

    private func holoRow(_ option: VeeexHolo) -> some View {
        Toggle(isOn: Binding(
            get: { holos.contains(option) },
            set: { isOn in
                switch option {
                case .personajeRojo: holoPersonajeRojo = isOn
                case .armasRojo: holoArmasRojo = isOn
                case .personajeNegro: holoPersonajeNegro = isOn
                case .armasNegro: holoArmasNegro = isOn
                }
                UISelectionFeedbackGenerator().selectionChanged()
                scheduleSync()
            }
        )) {
            HStack(spacing: 8) {
                Circle()
                    .fill(option.esRojo ? VeeexTheme.holoRojo : VeeexTheme.holoNegro)
                    .frame(width: 7, height: 7)
                    .shadow(
                        color: (option.esRojo ? VeeexTheme.holoRojo : Color.white).opacity(0.7),
                        radius: 4
                    )
                Text(option.label)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(VeeexTheme.silver)
            }
        }
        .tint(option.esRojo ? VeeexTheme.holoRojo : Color(white: 0.92))
        .padding(.vertical, 5)
    }

    private func clearAll() {
        aimRaw = ""
        magicRaw = ""
        holoPersonajeRojo = false
        holoArmasRojo = false
        holoPersonajeNegro = false
        holoArmasNegro = false
        scheduleSync()
    }

    private func scheduleSync() {
        syncTask?.cancel()
        syncTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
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
        do {
            if hasSelection {
                let a = aim
                let m = magic
                let h = holos
                try await Task.detached(priority: .userInitiated) {
                    try VeeexRunner.apply(aim: a, magic: m, holos: h)
                }.value
                applied = true
                VeeexSound.play("voz_activado", fallback: false)
                flashDone()
                withAnimation(.easeOut(duration: 0.3)) {
                    proxy?.scrollTo("bottom", anchor: .bottom)
                }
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
    var onSignOut: () -> Void

    @AppStorage("veeex.key") private var storedKey = ""
    @AppStorage("veeex.expiry") private var expiryStamp = 0.0
    @Environment(\.dismiss) private var dismiss

    @State private var paused = false
    @State private var adminBusy = false
    @State private var adminError: String?
    @State private var tokenInput = ""
    @State private var hasToken = VeeexAdmin.hasToken
    @State private var editingToken = false

    private var isAdmin: Bool { VeeexKey.isMaster(storedKey) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    row(icon: "key.fill", title: "KEY") {
                        Text(storedKey.isEmpty ? "—" : storedKey)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(VeeexTheme.silver)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }

                    row(icon: "clock.fill", title: "TIEMPO RESTANTE") {
                        VeeexCountdown(expiry: expiryStamp, size: 12)
                    }

                    row(icon: "iphone", title: "iOS") {
                        Text(VeeexSupport.currentText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(VeeexTheme.silver)
                    }

                    row(icon: "checkmark.seal.fill", title: "SOPORTADO") {
                        Text(VeeexSupport.rangeText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(VeeexTheme.silver)
                    }

                    if isAdmin {
                        adminSection
                    }

                    Button {
                        onSignOut()
                    } label: {
                        Text("CERRAR SESIÓN")
                            .font(.system(size: 12, weight: .bold))
                            .tracking(1.6)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(VeeexTheme.surface)
                            .foregroundStyle(VeeexTheme.bad)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(VeeexTheme.bad.opacity(0.45), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)

                    VeeexContacts()
                        .padding(.top, 6)
                }
                .padding(20)
            }
            .background(VeeexTheme.background.ignoresSafeArea())
            .navigationTitle("AJUSTES")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cerrar") { dismiss() }
                        .font(.footnote)
                        .foregroundStyle(VeeexTheme.textSecondary)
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

    private var adminSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ADMIN")
                .font(.system(size: 10, weight: .bold))
                .tracking(1.4)
                .foregroundStyle(VeeexTheme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Image(systemName: paused ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(paused ? VeeexTheme.bad : VeeexTheme.soportado)
                Text(paused ? "APP PAUSADA" : "APP ABIERTA")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(VeeexTheme.silver)
                Spacer()
                if adminBusy {
                    ProgressView().tint(.white).scaleEffect(0.8)
                }
                Toggle("", isOn: Binding(
                    get: { paused },
                    set: { toggleMaintenance($0) }
                ))
                .labelsHidden()
                .tint(VeeexTheme.soportado)
                .disabled(adminBusy || !hasToken)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(VeeexTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(VeeexTheme.edge.opacity(0.22), lineWidth: 1)
            )

            if !hasToken || editingToken {
                SecureField("github_pat_…", text: $tokenInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(VeeexTheme.silver)
                    .padding(12)
                    .background(VeeexTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(VeeexTheme.edge.opacity(0.4), lineWidth: 1)
                    )

                Button(action: saveToken) {
                    Text("GUARDAR TOKEN")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Color.white.opacity(0.08))
                        .foregroundStyle(VeeexTheme.silver)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(tokenInput.trimmingCharacters(in: .whitespaces).isEmpty)
            } else {
                Button {
                    editingToken = true
                    tokenInput = ""
                } label: {
                    Text("CAMBIAR TOKEN")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(VeeexTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }

            if let adminError {
                Text(adminError)
                    .font(.system(size: 10))
                    .foregroundStyle(VeeexTheme.bad)
            }
        }
    }

    private func toggleMaintenance(_ on: Bool) {
        guard hasToken else { return }
        adminBusy = true
        adminError = nil
        Task {
            do {
                try await VeeexAdmin.setMaintenance(on)
                await MainActor.run {
                    paused = on
                    adminBusy = false
                }
            } catch {
                await MainActor.run {
                    adminBusy = false
                    adminError = "No se pudo cambiar. Revisa el token."
                }
            }
        }
    }

    private func saveToken() {
        let value = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        VeeexAdmin.token = value
        hasToken = true
        editingToken = false
        tokenInput = ""
        adminError = nil
    }

    private func row<Content: View>(
        icon: String,
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(VeeexTheme.edge)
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
                .stroke(VeeexTheme.edge.opacity(0.22), lineWidth: 1)
        )
    }
}
