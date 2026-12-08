import Foundation

@main struct VertexImportTests {
    @MainActor static func main() async throws {
        var passed = 0
        func check(_ condition: @autoclosure () -> Bool) { precondition(condition()); passed += 1 }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("winter-import-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("account.txt")
        let text = "{\"type\":\"service_account\",\"test\":\"临时测试\"}"
        try Data(text.utf8).write(to: file)
        let readText = try WinterVertexFileImport.readFile(file)
        check(readText == text)
        for bytes in [Data(), Data(repeating: 65, count: 64001), Data([0xff, 0xfe, 0xff])] {
            try bytes.write(to: file)
            do { _ = try WinterVertexFileImport.readFile(file); preconditionFailure("Invalid file accepted") } catch { passed += 1 }
        }
        for url in [folder, URL(string: "https://example.invalid/secret.json")!] {
            do { _ = try WinterVertexFileImport.readFile(url); preconditionFailure("Invalid URL accepted") } catch { passed += 1 }
        }
        try Data(text.utf8).write(to: file)
        let state = WinterVertexFileImport()
        var received = ""
        state.read(file, reader: { url in
            precondition(!Thread.isMainThread, "File I/O must not block the UI thread")
            return try WinterVertexFileImport.readFile(url)
        }) { received = $0 }
        for _ in 0..<100 { if !state.isReading { break }; try await Task.sleep(nanoseconds: 10000000) }
        check(received == text && state.error.isEmpty && !state.isReading)
        received = ""
        let releaseTimeout = DispatchSemaphore(value: 0)
        state.read(file, timeoutAfter: 0.02, reader: { _ in releaseTimeout.wait(); return "LATE_SECRET" }) { received = $0 }
        try await Task.sleep(nanoseconds: 100000000)
        check(!state.isReading && !state.error.isEmpty && received.isEmpty)
        releaseTimeout.signal()
        try await Task.sleep(nanoseconds: 50000000)
        check(received.isEmpty)
        let releaseCancel = DispatchSemaphore(value: 0)
        state.read(file, reader: { _ in releaseCancel.wait(); return "CANCELLED_SECRET" }) { received = $0 }
        state.cancel(); releaseCancel.signal()
        try await Task.sleep(nanoseconds: 50000000)
        check(!state.isReading && state.error.isEmpty && received.isEmpty)
        let releaseOld = DispatchSemaphore(value: 0)
        state.read(file, reader: { _ in releaseOld.wait(); return "OLD_SECRET" }) { received = $0 }
        state.read(file, reader: { _ in "NEW_SECRET" }) { received = $0 }
        for _ in 0..<100 { if !state.isReading { break }; try await Task.sleep(nanoseconds: 10000000) }
        releaseOld.signal()
        try await Task.sleep(nanoseconds: 50000000)
        check(received == "NEW_SECRET")
        state.read(file, reader: { _ in throw NSError(domain: "PRIVATE_PATH_OR_SECRET", code: 1) }) { received = $0 }
        for _ in 0..<100 { if !state.isReading { break }; try await Task.sleep(nanoseconds: 10000000) }
        check(!state.error.isEmpty && !state.error.contains("PRIVATE_PATH_OR_SECRET") && received == "NEW_SECRET")
        print("Winter Vertex import: \(passed) checks passed")
    }
}
