import Foundation

/// MFi-v3 凭据管理。
///
/// Reloc 需要 Apple 签发的 `certificate.p7b` 与 `identity.pk8` 才能通过系统外设鉴权。
/// 凭据不会随插件源码分发；可以从以下位置加载：
/// 1. 插件 Framework 内 `MFi/certificate.p7b`、`MFi/identity.pk8`（自行放入后重新构建）
/// 2. 宿主沙盒 `Documents/Reloc/MFi/`
/// 3. 插件数据目录 `Application Support/GnoixPlugins/Reloc/MFi/`
public final class RelocCredentialStore {
    public static let shared = RelocCredentialStore()

    public enum CredentialKind: String {
        case certificate = "certificate.p7b"
        case identity = "identity.pk8"
    }

    private let fileManager = FileManager.default

    private init() {}

    public var credentialDirectory: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let dir = base
            .appendingPathComponent("GnoixPlugins", isDirectory: true)
            .appendingPathComponent("Reloc", isDirectory: true)
            .appendingPathComponent("MFi", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public var documentDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return docs
            .appendingPathComponent("Reloc", isDirectory: true)
            .appendingPathComponent("MFi", isDirectory: true)
    }

    public var certificateURL: URL? { locate(.certificate) }
    public var identityURL: URL? { locate(.identity) }
    public var hasCredentials: Bool { certificateURL != nil && identityURL != nil }

    public var statusText: String {
        if hasCredentials { return "MFi 凭据已就绪" }
        if certificateURL != nil || identityURL != nil { return "MFi 凭据不完整：需要 certificate.p7b 与 identity.pk8" }
        return "未导入 MFi 凭据"
    }

    public func locate(_ kind: CredentialKind) -> URL? {
        let candidates: [URL?] = [
            Bundle(for: RelocCredentialStore.self).url(forResource: kind == .certificate ? "certificate" : "identity", withExtension: kind == .certificate ? "p7b" : "pk8", subdirectory: "MFi"),
            Bundle(for: RelocCredentialStore.self).url(forResource: kind.rawValue, withExtension: nil),
            documentDirectory.appendingPathComponent(kind.rawValue),
            credentialDirectory.appendingPathComponent(kind.rawValue)
        ]
        for candidate in candidates.compactMap({ $0 }) where fileManager.fileExists(atPath: candidate.path) {
            return candidate
        }
        return nil
    }

    public func loadSigner() -> RLMFiSigner? {
        try? loadSignerOrThrow()
    }

    public func loadSignerOrThrow() throws -> RLMFiSigner {
        guard let certURL = certificateURL else {
            throw NSError(domain: "RelocCredentialStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "缺少 certificate.p7b"])
        }
        guard let keyURL = identityURL else {
            throw NSError(domain: "RelocCredentialStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "缺少 identity.pk8"])
        }
        let certData = try Data(contentsOf: certURL)
        let keyData = try Data(contentsOf: keyURL)
        return try RLMFiSigner(certificateData: certData, privateKeyData: keyData)
    }

    @discardableResult
    public func importFile(from source: URL, kind: CredentialKind) throws -> URL {
        let dir = credentialDirectory
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let destination = dir.appendingPathComponent(kind.rawValue)

        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }

        // 使用 Data 读取 + 原子写入，兼容 iCloud Drive / 第三方文件提供者 URL，避免 copyItem 权限失败
        var readData: Data?
        var readError: Error?
        let coordinator = NSFileCoordinator()
        var coordinatorError: NSError?
        coordinator.coordinate(readingItemAt: source, options: [], error: &coordinatorError) { coordinatedURL in
            do {
                readData = try Data(contentsOf: coordinatedURL)
            } catch {
                readError = error
            }
        }
        if let data = readData, !data.isEmpty {
            try data.write(to: destination, options: .atomic)
            return destination
        }
        // 回退直接读取
        if let directData = try? Data(contentsOf: source), !directData.isEmpty {
            try directData.write(to: destination, options: .atomic)
            return destination
        }
        throw readError ?? coordinatorError ?? NSError(
            domain: "RelocCredentialStore",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "无法读取所选文件：\(source.lastPathComponent)"]
        )
    }
}
