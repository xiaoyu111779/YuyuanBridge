import Foundation

struct WinterGroupContainer {
    let identifier: String
    let url: URL
}

enum WinterAppGroup {
    static let originalIdentifier = "group.com.yuyuan.bridge"
    private static let groupKey = "com.apple.security.application-groups"

    // Provisioning metadata supplies candidates only. iOS must grant access through
    // containerURL; a profile never grants authority by itself. If its representation
    // changes or is absent, only the original configured group is tried.
    static func profileGroups(_ data: Data) -> [String]? {
        guard data.count <= 2_000_000,
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let profile = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound), options: [], format: nil) as? [String: Any],
              let entitlements = profile["Entitlements"] as? [String: Any],
              let groups = entitlements[groupKey] as? [String], groups.count <= 128 else { return nil }
        return Array(Set(groups.filter { value in
            value.range(of: "^group\\.[A-Za-z0-9][A-Za-z0-9._-]{0,240}$", options: .regularExpression) == (value.startIndex..<value.endIndex)
        })).sorted()
    }

    static func appURL(for bundleURL: URL) -> URL? {
        if bundleURL.pathExtension == "app" { return bundleURL }
        let plugins = bundleURL.deletingLastPathComponent(), app = plugins.deletingLastPathComponent()
        guard bundleURL.pathExtension == "appex", plugins.lastPathComponent == "PlugIns", app.pathExtension == "app" else { return nil }
        return app
    }

    static func candidates(_ profiles: [[String]?]) -> [String] {
        guard profiles.count == 3, profiles.allSatisfy({ $0 != nil }) else { return [originalIdentifier] }
        let common = profiles.compactMap { $0 }.reduce(nil as Set<String>?) { result, groups in
            result.map { $0.intersection(groups) } ?? Set(groups)
        } ?? []
        return (common.contains(originalIdentifier) ? [originalIdentifier] : []) + common.filter { $0 != originalIdentifier }.sorted()
    }

    static func choose(_ profiles: [[String]?], access: (String) -> URL?) -> WinterGroupContainer? {
        for identifier in candidates(profiles) {
            if let url = access(identifier) { return WinterGroupContainer(identifier: identifier, url: url) }
        }
        return nil
    }

    static let container: WinterGroupContainer? = {
        guard let app = appURL(for: Bundle.main.bundleURL) else { return nil }
        let paths = ["embedded.mobileprovision", "PlugIns/WinterScreenBroadcast.appex/embedded.mobileprovision", "PlugIns/YuyuanBridgeWidget.appex/embedded.mobileprovision"]
        let profiles = paths.map { path -> [String]? in
            let url = app.appendingPathComponent(path)
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 2_000_000,
                  let data = try? Data(contentsOf: url) else { return nil }
            return profileGroups(data)
        }
        return choose(profiles) { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
    }()
}
