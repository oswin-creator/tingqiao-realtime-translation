import Foundation
import CryptoKit

struct LocalModel: Identifiable, Sendable {
    let engine: RecognitionEngine
    let repository: String
    let revision: String
    let downloadFile: String
    let installedFile: String
    let sha256: String
    let bytes: Int64
    let installedSize: String
    let summary: String
    let license: String
    var id: String { engine.rawValue }
    var title: String { engine.rawValue }
    var needsConversion: Bool { false }
    var downloadSize: String { String(format: "%.2f GB", Double(bytes) / 1_000_000_000) }
    var pageURL: URL { URL(string: "https://huggingface.co/\(repository)")! }
    var downloadURL: URL { URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(downloadFile)")! }
    var fileURL: URL { Self.directory.appendingPathComponent(installedFile) }
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TingQiao/Models", isDirectory: true)
    }
    static let all: [LocalModel] = [
        LocalModel(engine: .whisperTurbo, repository: "ggerganov/whisper.cpp", revision: "98aa99a0a9db05ae2342309f5096248665f7cba3",
            downloadFile: "ggml-large-v3-turbo.bin", installedFile: "ggml-large-v3-turbo.bin",
            sha256: "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69", bytes: 1_624_555_275,
            installedSize: "1.62 GB", summary: "多语言本机识别，兼顾速度与准确率。", license: "MIT"),
        LocalModel(engine: .qwenASR, repository: "handy-computer/Qwen3-ASR-1.7B-gguf", revision: "0e0a596e3959c3f3f2ab7d443a5b6f0f4a4bba6f",
            downloadFile: "Qwen3-ASR-1.7B-Q8_0.gguf", installedFile: "Qwen3-ASR-1.7B-Q8_0.gguf",
            sha256: "9a0d81792dfea2d5f278b8a63deb3ea6e02139ce42c2301f32ea19c4f77526b7", bytes: 2_185_030_624,
            installedSize: "2.19 GB", summary: "Qwen 多语言识别，使用适合 Apple 芯片的 Q8 本机版本。", license: "Apache-2.0"),
        LocalModel(engine: .whisperLarge, repository: "ggerganov/whisper.cpp", revision: "5359861c739e955e79d9a303bcbc70fb988958b1",
            downloadFile: "ggml-large-v3.bin", installedFile: "ggml-large-v3.bin",
            sha256: "64d182b440b98d5203c4f9bd541544d84c605196c4f7b845dfa11fb23594d1e2", bytes: 3_095_033_483,
            installedSize: "3.10 GB", summary: "完整版 Whisper Large V3，侧重准确率，识别耗时较长。", license: "MIT")
    ]
    static func find(_ engine: RecognitionEngine) -> LocalModel? { all.first { $0.engine == engine } }
}

enum LocalModelFiles {
    struct Receipt: Codable {
        let engine: RecognitionEngine
        let sourceSHA256: String
        let fileSHA256: String
        let bytes: Int64
    }
    static func receiptURL(_ target: URL) -> URL { target.appendingPathExtension("installed.json") }
    static func installed(_ model: LocalModel, at target: URL? = nil) -> Bool {
        let target = target ?? model.fileURL
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: target.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else { return false }
        if !model.needsConversion { return size == model.bytes }
        guard let data = try? Data(contentsOf: receiptURL(target)), let receipt = try? JSONDecoder().decode(Receipt.self, from: data) else { return false }
        return receipt.engine == model.engine && receipt.sourceSHA256 == model.sha256 && receipt.bytes == size && size > 1_000_000_000
    }
    static func hash(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file); defer { try? handle.close() }
        var digest = SHA256()
        while let block = try handle.read(upToCount: 4_194_304), !block.isEmpty {
            try Task.checkCancellation(); digest.update(data: block)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
    static func verify(_ source: URL, bytes: Int64, sha256: String) throws {
        let size = (try source.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
        guard Int64(size) == bytes else { throw BridgeError("模型文件不完整，请重新下载或选择对应的原始文件。", retryable: false) }
        guard try hash(source) == sha256 else { throw BridgeError("模型校验未通过，请重新下载。", retryable: false) }
    }
    static func publish(_ source: URL, to target: URL, moveSource: Bool = false) throws {
        if source.standardizedFileURL == target.standardizedFileURL { return }
        let fm = FileManager.default
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staged = target.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".part")
        defer { try? fm.removeItem(at: staged) }
        if moveSource { try fm.moveItem(at: source, to: staged) }
        else { try fm.copyItem(at: source, to: staged) }
        if fm.fileExists(atPath: target.path) { _ = try fm.replaceItemAt(target, withItemAt: staged) }
        else { try fm.moveItem(at: staged, to: target) }
    }
    static func install(_ source: URL, model: LocalModel, moveSource: Bool = false) throws {
        try verify(source, bytes: model.bytes, sha256: model.sha256)
        try publish(source, to: model.fileURL, moveSource: moveSource)
    }
    static func remove(_ model: LocalModel, at target: URL? = nil) throws {
        let target = target ?? model.fileURL
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        if FileManager.default.fileExists(atPath: receiptURL(target).path) { try FileManager.default.removeItem(at: receiptURL(target)) }
    }
}
