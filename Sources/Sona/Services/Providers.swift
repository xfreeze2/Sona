import Foundation
import Security
import SonaCore

enum ProviderError: LocalizedError {
    case writingOff, missingKey, keychain, rejected, quota, unavailable

    var errorDescription: String? {
        switch self {
        case .writingOff: return "Choose Grok Build or the xAI API for writing in Sona Settings."
        case .missingKey: return "Add a key in Sona Settings to use the xAI API."
        case .keychain: return "Sona couldn't access its key in Keychain."
        case .rejected: return "xAI rejected this key. Check it in Sona Settings."
        case .quota: return "xAI is rate limited or out of credits. Try again later."
        case .unavailable: return "Couldn't reach xAI. Check your connection and try again."
        }
    }
}

/// A request has exactly one destination. Never bill the API when Build fails.
struct WritingService {
    let provider: WritingProvider
    let buildInstalled: Bool
    let hasKey: Bool

    var issue: Error? {
        switch provider {
        case .build: return buildInstalled ? nil : BuildFailure.missing
        case .api: return hasKey ? nil : ProviderError.missingKey
        case .local: return ProviderError.writingOff
        }
    }

    func run(_ task: ModelTask, text: String) async throws -> ModelTask.Output {
        try Task.checkCancellation()
        switch provider {
        case .build:
            if let issue { throw issue }
            return try await GrokBuild.run(task, text: text)
        case .api:
            if let issue { throw issue }
            return try await XAIAPI.shared.run(task, text: text)
        case .local:
            guard case .proofread = task else { throw ProviderError.writingOff }
            return .text(Dictation.localProofread(text))
        }
    }
}

enum KeyVault {
    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.sona.voice.xai",
        kSecAttrAccount as String: "owner",
        kSecAttrSynchronizable as String: false
    ]

    static func read() throws -> String {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { throw ProviderError.missingKey }
        guard status == errSecSuccess, let bytes = result as? Data,
              let key = String(data: bytes, encoding: .utf8), !key.isEmpty else { throw ProviderError.keychain }
        return key
    }

    static func save(_ input: String) throws {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (12...512).contains(key.utf8.count), key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw VoiceError.key
        }
        let values: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(item as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ProviderError.keychain }
    }

    static func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ProviderError.keychain }
    }
}

/// Requests go to the public endpoint only. No redirects, cookies, cached
/// transcripts, shared login sessions or credentials embedded in the binary.
private final class XAIAPI: NSObject, URLSessionTaskDelegate {
    static let shared = XAIAPI()
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func run(_ task: ModelTask, text: String) async throws -> ModelTask.Output {
        try Task.checkCancellation()
        var request = URLRequest(url: URL(string: "https://api.x.ai/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.httpBody = try task.requestBody(for: text)
        request.timeoutInterval = {
            if case .cleanup = task { return 2.5 }
            if case .brief = task { return 50 }
            return 15
        }()
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(try KeyVault.read())", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request, delegate: self)
        try Task.checkCancellation()
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try task.parse(data, original: text)
        case 401, 403: throw ProviderError.rejected
        case 402, 429: throw ProviderError.quota
        default: throw ProviderError.unavailable
        }
    }
}
