import AppKit
import Foundation

struct OpenAppAction: MacAction {
    let name = "open_app"
    let description = "Open or activate a macOS application by Chinese or English name (e.g. 微信 / WeChat, Safari, 飞书, 日历, 提醒事项, Terminal)."
    let parametersSchema: [String: String] = [
        "app": "Application name (Chinese or English, without .app), e.g. \"WeChat\", \"微信\", \"Safari\", \"Calendar\""
    ]

    /// High-frequency Chinese & shorthand aliases mapped to canonical English bundle names
    /// and bundle identifiers so localized apps (whose `.app` filename is English) always resolve.
    static let aliasMap: [String: (names: [String], bundleIDs: [String])] = [
        "微信": (["WeChat", "微信"], ["com.tencent.xinWeChat"]),
        "wechat": (["WeChat", "微信"], ["com.tencent.xinWeChat"]),
        "企业微信": (["WeCom", "企业微信", "WXWork"], ["com.tencent.WeWorkMac"]),
        "飞书": (["Lark", "Feishu", "飞书"], ["com.electron.lark", "com.bytedance.feishu"]),
        "钉钉": (["DingTalk", "钉钉"], ["com.alibaba.DingTalkMac"]),
        "qq": (["QQ"], ["com.tencent.qq"]),
        "腾讯会议": (["TencentMeeting", "VooV Meeting", "腾讯会议"], ["com.tencent.meeting"]),
        "网易云音乐": (["NeteaseMusic", "网易云音乐"], ["com.netease.163music"]),
        "qq音乐": (["QQMusic", "QQ音乐"], ["com.tencent.QQMusicMac"]),
        "剪映": (["JianyingPro", "CapCut", "剪映专业版"], ["com.lemon.lvpro"]),
        "备忘录": (["Notes", "备忘录"], ["com.apple.Notes"]),
        "日历": (["Calendar", "日历"], ["com.apple.iCal"]),
        "提醒事项": (["Reminders", "提醒事项"], ["com.apple.reminders"]),
        "提醒": (["Reminders", "提醒事项"], ["com.apple.reminders"]),
        "终端": (["Terminal", "终端"], ["com.apple.Terminal"]),
        "访达": (["Finder", "访达"], ["com.apple.finder"]),
        "设置": (["System Settings", "System Preferences", "系统设置"], ["com.apple.systempreferences"]),
        "系统设置": (["System Settings", "System Preferences", "系统设置"], ["com.apple.systempreferences"]),
        "邮件": (["Mail", "邮件"], ["com.apple.mail"]),
        "信息": (["Messages", "信息"], ["com.apple.MobileSMS"]),
        "短信": (["Messages", "信息"], ["com.apple.MobileSMS"]),
        "音乐": (["Music", "音乐"], ["com.apple.Music"]),
        "照片": (["Photos", "照片"], ["com.apple.Photos"]),
        "计算器": (["Calculator", "计算器"], ["com.apple.calculator"]),
        "天气": (["Weather", "天气"], ["com.apple.weather"]),
        "地图": (["Maps", "地图"], ["com.apple.Maps"]),
        "时钟": (["Clock", "时钟"], ["com.apple.clock"]),
        "浏览器": (["Safari", "Google Chrome", "Arc"], ["com.apple.Safari", "com.google.Chrome"]),
        "谷歌浏览器": (["Google Chrome", "Chrome"], ["com.google.Chrome"]),
        "chrome": (["Google Chrome", "Chrome"], ["com.google.Chrome"]),
        "vscode": (["Visual Studio Code"], ["com.microsoft.VSCode"]),
        "vs code": (["Visual Studio Code"], ["com.microsoft.VSCode"]),
        "cursor": (["Cursor"], ["com.todesktop.230313mzl4w4u92"]),
        "rex": (["Rex"], ["com.superlogical.rex"]),
        "t3": (["T3 Code", "T3"], ["com.t3tools.t3code"]),
        "t3 code": (["T3 Code"], ["com.t3tools.t3code"]),
        "notion": (["Notion"], ["notion.id"]),
        "obsidian": (["Obsidian"], ["md.obsidian"]),
        "飞书文档": (["Lark", "Feishu"], ["com.electron.lark"]),
    ]

    func execute(args: [String: Any]) async -> MacActionResult {
        guard let rawName = (args["app"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawName.isEmpty
        else {
            return .failure(L("缺少应用名称", "Missing app name"))
        }

        let workspace = NSWorkspace.shared
        guard let url = Self.applicationURL(named: rawName, workspace: workspace) else {
            return .failure(L("找不到应用：\(rawName)", "App not found: \(rawName)"))
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        return await withCheckedContinuation { continuation in
            workspace.openApplication(at: url, configuration: config) { _, error in
                if let error {
                    continuation.resume(returning: .failure(error.localizedDescription))
                } else {
                    let display = FileManager.default.displayName(atPath: url.path)
                        .replacingOccurrences(of: ".app", with: "")
                    continuation.resume(returning: .ok(L("已打开 \(display)", "Opened \(display)")))
                }
            }
        }
    }

    static func candidateLookup(for appName: String) -> (names: Set<String>, bundleIDs: [String]) {
        let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let stripped = lower.hasSuffix(".app") ? String(lower.dropLast(4)) : lower

        var names: Set<String> = [stripped, "\(stripped).app"]
        var bundleIDs: [String] = []
        if trimmed.contains(".") && !lower.hasSuffix(".app") {
            bundleIDs.append(trimmed)
        }
        if let alias = aliasMap[stripped] {
            for n in alias.names {
                let nl = n.lowercased()
                names.insert(nl)
                names.insert("\(nl).app")
            }
            bundleIDs.append(contentsOf: alias.bundleIDs)
        }
        return (names, bundleIDs)
    }

    static func applicationURL(named appName: String, workspace: NSWorkspace = .shared) -> URL? {
        let lookup = candidateLookup(for: appName)

        // 1. Direct bundle identifier lookup (fastest & locale-independent, e.g. WeChat -> com.tencent.xinWeChat).
        for bid in lookup.bundleIDs {
            if let url = workspace.urlForApplication(withBundleIdentifier: bid) {
                return url
            }
        }

        // 2. Check already-running applications (matches localizedName, e.g. "微信").
        for running in workspace.runningApplications {
            if let localized = running.localizedName?.lowercased(),
               lookup.names.contains(localized),
               let url = running.bundleURL {
                return url
            }
        }

        let fm = FileManager.default
        let searchRoots = [
            URL(fileURLWithPath: "/Applications"),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            URL(fileURLWithPath: "/System/Library/CoreServices"),
        ]

        var fuzzyMatch: URL?

        for root in searchRoots {
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isApplicationKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let url as URL in enumerator {
                guard url.pathExtension == "app" else { continue }

                let fileBase = url.deletingPathExtension().lastPathComponent.lowercased()
                let localizedDiskName = fm.displayName(atPath: url.path)
                    .replacingOccurrences(of: ".app", with: "", options: .caseInsensitive)
                    .lowercased()

                var candidates: Set<String> = [fileBase, localizedDiskName]
                if let bundle = Bundle(url: url) {
                    if let locDict = bundle.localizedInfoDictionary {
                        if let dn = locDict["CFBundleDisplayName"] as? String { candidates.insert(dn.lowercased()) }
                        if let bn = locDict["CFBundleName"] as? String { candidates.insert(bn.lowercased()) }
                    }
                    if let dn = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String {
                        candidates.insert(dn.lowercased())
                    }
                    if let bn = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String {
                        candidates.insert(bn.lowercased())
                    }
                }

                if !candidates.isDisjoint(with: lookup.names) {
                    return url
                }

                if fuzzyMatch == nil {
                    for want in lookup.names where want.count >= 2 && !want.hasSuffix(".app") {
                        if candidates.contains(where: { $0.contains(want) }) {
                            fuzzyMatch = url
                            break
                        }
                    }
                }
            }
        }

        if let fuzzyMatch {
            return fuzzyMatch
        }

        // 3. Fallback to Spotlight index (`mdfind`) for apps in custom folders.
        let safeQuery = appName.replacingOccurrences(of: "\"", with: "")
        if !safeQuery.isEmpty, let spotlightURL = spotlightApplicationURL(named: safeQuery) {
            return spotlightURL
        }

        return nil
    }

    private static func spotlightApplicationURL(named name: String) -> URL? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        proc.arguments = [
            "kMDItemContentTypeTree == 'com.apple.application-bundle' && (kMDItemDisplayName == '*\(name)*'cd || kMDItemFSName == '*\(name)*'cd)"
        ]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0,
                  let text = String(data: data, encoding: .utf8) else { return nil }
            for line in text.split(whereSeparator: \.isNewline) {
                let path = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
                if path.hasSuffix(".app"), FileManager.default.fileExists(atPath: path) {
                    return URL(fileURLWithPath: path)
                }
            }
        } catch {
            return nil
        }
        return nil
    }
}
