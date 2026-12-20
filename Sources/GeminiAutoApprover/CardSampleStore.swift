import CryptoKit
import Foundation

struct CardSample: Codable, Hashable {
    enum Controls: String, Codable {
        case allowCancel, allowReject, allowOnce, continueStop, missing, ambiguous, unreadable
    }

    let controls: Controls
    let headingPresent: Bool?
    let textFields: Int?
    let detailsLabelPresent: Bool?
    let networkNoticePresent: Bool?
    let category: PermissionCategory?
    let evidence: PermissionCard.Evidence
    let parameters: PermissionCard.Parameters
    let providerLabelRecognized: Bool

    init(controls: Controls, heading: Bool? = nil, textFields: Int? = nil, details: Bool? = nil,
         networkNotice: Bool? = nil, permission: PermissionCard? = nil) {
        self.controls = controls
        headingPresent = heading
        self.textFields = textFields.map { min($0, 32) }
        detailsLabelPresent = details
        networkNoticePresent = networkNotice
        category = permission?.category
        evidence = permission?.evidence ?? .unresolved
        parameters = permission?.parameters ?? .unavailable
        providerLabelRecognized = permission?.provider != nil
    }
}

final class CardSampleStore {
    let directory: URL
    private let limit: Int
    private let report: (String) -> Void
    private let queue = DispatchQueue(label: "GeminiAutoApprover.card-samples", qos: .utility)
    private var seen = Set<CardSample>()
    private var full = false
    private var reportedError = false

    init(directory: URL, limit: Int = 128, report: @escaping (String) -> Void = { _ in }) {
        self.directory = directory
        self.limit = limit
        self.report = report
    }

    func record(_ sample: CardSample) {
        queue.async {
            guard !self.full, !self.seen.contains(sample) else { return }
            do {
                if try self.save(sample) {
                    self.seen.insert(sample)
                } else {
                    self.full = true
                    self.report("卡片样本已达保存上限（\(self.limit) 种）")
                }
                self.reportedError = false
            } catch {
                guard !self.reportedError else { return }
                self.reportedError = true
                self.report("卡片样本暂不可写")
            }
        }
    }

    func flush() { queue.sync {} }

    private func save(_ sample: CardSample) throws -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(sample)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let url = directory.appendingPathComponent("card-v1-\(digest).json")
        return try withPrivateDirectoryLock(directory) {
            let files = FileManager.default
            if files.fileExists(atPath: url.path) { return true }
            let names = try files.contentsOfDirectory(atPath: directory.path)
            let sampleCount = names.filter { $0.hasPrefix("card-v1-") && $0.hasSuffix(".json") }.count
            guard sampleCount < limit else { return false }
            try bytes.write(to: url, options: .atomic)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        }
    }
}
