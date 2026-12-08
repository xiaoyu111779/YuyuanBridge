import Foundation
import Combine

// Read provider-backed files away from the UI thread; never copy credentials to disk.
@MainActor final class WinterVertexFileImport: ObservableObject {
    @Published private(set) var isReading = false
    @Published private(set) var error = ""
    private var operation: UUID?
    private var timeout: DispatchWorkItem?

    nonisolated static func readFile(_ url: URL) throws -> String {
        guard url.isFileURL else { throw WinterVertex.failure("请选择本地 JSON 文件。") }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<String, Error> = .failure(WinterVertex.failure("无法读取文件，请使用粘贴导入。"))
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readableURL in
            result = Result {
                let values = try readableURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values.isRegularFile == true, (values.fileSize ?? 0) <= 64000 else { throw WinterVertex.failure("服务账号 JSON 文件大小无效。") }
                let file = try FileHandle(forReadingFrom: readableURL)
                defer { try? file.close() }
                let data = try file.read(upToCount: 64001) ?? Data()
                guard !data.isEmpty, data.count <= 64000, let text = String(data: data, encoding: .utf8) else { throw WinterVertex.failure("服务账号文件需要是完整的 UTF-8 JSON。") }
                return text
            }
        }
        if coordinationError != nil { throw WinterVertex.failure("无法访问文件，请使用粘贴导入。") }
        return try result.get()
    }

    func cancel() {
        operation = nil; timeout?.cancel(); timeout = nil; isReading = false; error = ""
    }

    func pickerFailed() {
        cancel(); error = "无法选择文件，请重试或粘贴服务账号 JSON。"
    }

    func read(_ url: URL, timeoutAfter: TimeInterval = 12, reader: @escaping (URL) throws -> String = WinterVertexFileImport.readFile, completion: @escaping (String) -> Void) {
        cancel()
        let id = UUID(); operation = id; isReading = true
        let deadline = DispatchWorkItem { [weak self] in
            guard let self = self, self.operation == id else { return }
            self.operation = nil; self.timeout = nil; self.isReading = false
            self.error = "读取文件超时，请使用粘贴导入。"
        }
        timeout = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + timeoutAfter, execute: deadline)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try reader(url) }
            DispatchQueue.main.async {
                guard let self = self, self.operation == id else { return }
                self.operation = nil; self.timeout?.cancel(); self.timeout = nil; self.isReading = false
                switch result {
                case .success(let text): completion(text)
                case .failure: self.error = "读取文件失败，请重新选择或粘贴服务账号 JSON。"
                }
            }
        }
    }
}
