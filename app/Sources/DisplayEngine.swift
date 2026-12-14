import AppKit
import CoreGraphics
import Foundation

// MARK: - Data Models

struct DisplayModeItem: Identifiable, Hashable, Sendable {
    let id: String
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Double
    let usableForDesktop: Bool
    let isHiDPI: Bool

    var scaleFactor: Double {
        width > 0 ? (Double(pixelWidth) / Double(width) * 100).rounded() / 100 : 1.0
    }

    var resolutionLabel: String { "\(width) × \(height)" }
    var compactKey: String { "\(width)x\(height)-\(isHiDPI ? "hi" : "lo")" }
    var pixelLabel: String { "\(pixelWidth) × \(pixelHeight)" }
    var hzLabel: String {
        if refreshRate <= 0 { return "默认" }
        return refreshRate.rounded() == refreshRate
            ? "\(Int(refreshRate))Hz"
            : String(format: "%.1fHz", refreshRate)
    }
}

struct DisplaySnapshot: Identifiable, Hashable, Sendable {
    let id: CGDirectDisplayID
    let name: String
    let vendorID: UInt32
    let productID: UInt32
    let serialNumber: UInt32
    let isBuiltin: Bool
    let isMain: Bool
    let widthMM: Double
    let heightMM: Double
    let currentMode: DisplayModeItem?
    let modes: [DisplayModeItem]
    let overridePath: String
    let overrideExists: Bool

    var vendorHex: String { String(vendorID, radix: 16) }
    var productHex: String { String(productID, radix: 16) }

    var diagonalInches: Double {
        guard widthMM > 0, heightMM > 0 else { return 0 }
        return hypot(widthMM, heightMM) / 25.4
    }

    var inferredAspect: String {
        let w = widthMM > 0 ? widthMM : Double(currentMode?.width ?? 16)
        let h = heightMM > 0 ? heightMM : Double(currentMode?.height ?? 9)
        guard w > 0, h > 0 else { return "16:9" }
        let ratio = w / h
        let candidates: [(String, Double)] = [
            ("16:9", 16.0 / 9.0),
            ("16:10", 16.0 / 10.0),
            ("21:9", 21.0 / 9.0),
            ("32:9", 32.0 / 9.0),
        ]
        return candidates.min(by: { abs($0.1 - ratio) < abs($1.1 - ratio) })?.0 ?? "16:9"
    }

    /// 桌面安全的 HiDPI 档位（按宽从小到大排序，适合滑块）
    var sliderHiDPIModes: [DisplayModeItem] {
        var bestBySize: [String: DisplayModeItem] = [:]
        for m in modes where m.isHiDPI && m.usableForDesktop && m.width >= 1280 {
            let key = "\(m.width)x\(m.height)"
            if let existing = bestBySize[key] {
                if m.refreshRate > existing.refreshRate {
                    bestBySize[key] = m
                }
            } else {
                bestBySize[key] = m
            }
        }
        return bestBySize.values.sorted {
            if $0.width != $1.width { return $0.width < $1.width }
            return $0.height < $1.height
        }
    }

    func quickPresets(pinnedKey: String? = nil) -> [(title: String, subtitle: String, mode: DisplayModeItem, isPinned: Bool)] {
        var result: [(String, String, DisplayModeItem, Bool)] = []
        var usedKeys = Set<String>()

        if let pinnedKey,
           let pinnedMode = modes.first(where: { $0.compactKey == pinnedKey }) {
            usedKeys.insert(pinnedMode.compactKey)
            result.append((
                pinnedMode.resolutionLabel,
                pinnedMode.isHiDPI ? "已收藏 HiDPI" : "已收藏 LoDPI",
                pinnedMode,
                true
            ))
        }

        let preferred: [(Int, Int, Bool, String, String)] = [
            (1920, 1080, true, "1920 × 1080", "大字省眼 HiDPI"),
            (2048, 1152, true, "2048 × 1152", "均衡推荐 HiDPI"),
            (2240, 1260, true, "2240 × 1260", "更多空间 HiDPI"),
            (2560, 1440, true, "2560 × 1440", "超高密 HiDPI"),
            (2560, 1440, false, "2560 × 1440", "原生 1x 点对点"),
        ]

        for (w, h, hi, title, sub) in preferred {
            if result.count >= 4 { break }
            if let match = bestModeMatching(width: w, height: h, hiDPI: hi) {
                if usedKeys.insert(match.compactKey).inserted {
                    result.append((title, sub, match, false))
                }
            }
        }

        if result.count < 2 {
            let sorted = sliderHiDPIModes
            let picks: [DisplayModeItem]
            if sorted.count <= 4 {
                picks = sorted
            } else {
                let indices = [
                    sorted.count / 4,
                    sorted.count / 2,
                    (sorted.count * 3) / 4,
                    sorted.count - 1,
                ]
                var seenIdx = Set<Int>()
                picks = indices.compactMap { idx in
                    seenIdx.insert(idx).inserted ? sorted[idx] : nil
                }
            }
            for m in picks where result.count < 4 {
                if usedKeys.insert(m.compactKey).inserted {
                    result.append((m.resolutionLabel, "HiDPI \(m.hzLabel)", m, false))
                }
            }
        }
        return result
    }

    func bestModeMatching(width: Int, height: Int, hiDPI: Bool) -> DisplayModeItem? {
        modes
            .filter { $0.width == width && $0.height == height && $0.isHiDPI == hiDPI }
            .sorted {
                if $0.usableForDesktop != $1.usableForDesktop {
                    return $0.usableForDesktop && !$1.usableForDesktop
                }
                return $0.refreshRate > $1.refreshRate
            }
            .first
    }
}

struct DecodedOverrideInfo: Sendable {
    let path: String
    let vendorID: Int?
    let productID: Int?
    let productName: String?
    let hiDPIResolutions: [(Int, Int)]
    let loDPIResolutions: [(Int, Int)]
}

enum EngineError: LocalizedError {
    case displayListFailed(CGError)
    case modeNotFound(String)
    case configurationFailed(String, CGError)
    case noOverrideFound(String)
    case appleScriptFailed(String)
    case invalidPlist(String)
    case invalidInput(String)

    var errorDescription: String? {
        switch self {
        case .displayListFailed(let err):
            return "无法获取活动显示器列表 (CGError \(err.rawValue))"
        case .modeNotFound(let desc):
            return "未找到匹配的显示模式：\(desc)"
        case .configurationFailed(let step, let err):
            return "切换分辨率失败（\(step), CGError \(err.rawValue)）"
        case .noOverrideFound(let path):
            return "未找到配置文件：\(path)"
        case .appleScriptFailed(let msg):
            return msg.contains("canceled") || msg.contains("取消")
                ? "已取消管理员授权"
                : "管理员授权执行失败：\(msg)"
        case .invalidPlist(let msg):
            return "配置文件解析失败：\(msg)"
        case .invalidInput(let msg):
            return msg
        }
    }
}

// MARK: - Native Display Engine

enum DisplayEngine {
    static let overridesRoot = URL(fileURLWithPath: "/Library/Displays/Contents/Resources/Overrides")

    /// 使用标准 macOS 应用支持目录，零个人路径硬编码
    static var appSupportRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("HiDPI Manager", isDirectory: true)
    }

    static var backupRoot: URL {
        appSupportRoot.appendingPathComponent("backups", isDirectory: true)
    }

    static var generatedRoot: URL {
        appSupportRoot.appendingPathComponent("generated", isDirectory: true)
    }

    static let hiDPIFlag1: UInt32 = 0x0000_0009
    static let hiDPIFlag2: UInt32 = 0x0020_0000

    static let aspectPresets: [String: [(Int, Int)]] = [
        "16:9": [
            (1280, 720), (1440, 810), (1600, 900), (1680, 945),
            (1712, 963), (1792, 1008), (1920, 1080), (2000, 1125),
            (2048, 1152), (2176, 1224), (2240, 1260), (2304, 1296), (2560, 1440),
        ],
        "16:10": [
            (1280, 800), (1440, 900), (1680, 1050), (1920, 1200),
            (2048, 1280), (2304, 1440), (2560, 1600),
        ],
        "21:9": [
            (1720, 720), (2048, 858), (2296, 960), (2560, 1080),
            (2580, 1080), (2752, 1152), (3008, 1260), (3440, 1440),
        ],
        "32:9": [
            (2560, 720), (3200, 900), (3840, 1080), (4096, 1152), (5120, 1440),
        ],
    ]

    /// 生成平滑多档位 HiDPI 分辨率（按宽度步进，兼顾精确常见比例档位）
    static func smoothResolutions(for aspect: String) -> [(Int, Int)] {
        let base = aspectPresets[aspect] ?? aspectPresets["16:9"]!
        let ratio: Double
        let minW: Int
        let maxW: Int
        let step: Int

        switch aspect {
        case "16:10":
            ratio = 16.0 / 10.0; minW = 1280; maxW = 2560; step = 32
        case "21:9":
            ratio = 21.0 / 9.0; minW = 1720; maxW = 3440; step = 64
        case "32:9":
            ratio = 32.0 / 9.0; minW = 2560; maxW = 5120; step = 128
        default:
            ratio = 16.0 / 9.0; minW = 1280; maxW = 2560; step = 16
        }

        var combined: [(Int, Int)] = base
        var seen = Set(base.map { "\($0.0)x\($0.1)" })
        var w = minW
        while w <= maxW {
            let h = Int((Double(w) / ratio).rounded())
            let key = "\(w)x\(h)"
            if seen.insert(key).inserted {
                combined.append((w, h))
            }
            w += step
        }
        combined.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        return combined
    }

    static func parseCustomResolutions(_ text: String) throws -> [(Int, Int)] {
        let tokens = text
            .replacingOccurrences(of: "，", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !tokens.isEmpty else {
            throw EngineError.invalidInput("请输入至少一个自定义分辨率，例如 1712x963, 1920x1080, 2048x1152")
        }

        var result: [(Int, Int)] = []
        for tok in tokens {
            let norm = tok.lowercased().replacingOccurrences(of: "×", with: "x").replacingOccurrences(of: "*", with: "x")
            let parts = norm.split(separator: "x")
            guard parts.count == 2,
                  let w = Int(parts[0]), let h = Int(parts[1]),
                  w >= 640, h >= 360, w <= 7680, h <= 4320 else {
                throw EngineError.invalidInput("无法解析分辨率「\(tok)」，正确格式如 2048x1152")
            }
            result.append((w, h))
        }
        return result
    }

    static func overrideURL(vendorID: UInt32, productID: UInt32, root: URL = overridesRoot) -> URL {
        let vendorDir = "DisplayVendorID-\(String(vendorID, radix: 16))"
        let productFile = "DisplayProductID-\(String(productID, radix: 16))"
        return root.appendingPathComponent(vendorDir, isDirectory: true)
            .appendingPathComponent(productFile, isDirectory: false)
    }

    @MainActor
    static func screenNameMap() -> [CGDirectDisplayID: String] {
        var map: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                map[CGDirectDisplayID(num.uint32Value)] = screen.localizedName
            }
        }
        return map
    }

    private static func makeModeItem(_ mode: CGDisplayMode) -> DisplayModeItem {
        let w = mode.width
        let h = mode.height
        let pw = mode.pixelWidth
        let ph = mode.pixelHeight
        let hz = (mode.refreshRate * 100).rounded() / 100
        let hiDPI = pw > w || ph > h
        let usable = mode.isUsableForDesktopGUI()
        return DisplayModeItem(
            id: "\(w)x\(h)-\(pw)x\(ph)-\(hz)-\(usable)",
            width: w,
            height: h,
            pixelWidth: pw,
            pixelHeight: ph,
            refreshRate: hz,
            usableForDesktop: usable,
            isHiDPI: hiDPI
        )
    }

    private static func allCGModes(for displayID: CGDirectDisplayID) -> [CGDisplayMode] {
        let options: CFDictionary = [
            kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue as Any
        ] as CFDictionary
        return (CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode]) ?? []
    }

    @MainActor
    static func loadDisplays() throws -> [DisplaySnapshot] {
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        let err = CGGetActiveDisplayList(UInt32(displayIDs.count), &displayIDs, &count)
        guard err == .success else {
            throw EngineError.displayListFailed(err)
        }

        let names = screenNameMap()
        var snapshots: [DisplaySnapshot] = []
        for idx in 0..<Int(count) {
            let did = displayIDs[idx]
            let vendor = CGDisplayVendorNumber(did)
            let product = CGDisplayModelNumber(did)
            let serial = CGDisplaySerialNumber(did)
            let size = CGDisplayScreenSize(did)
            let currentCG = CGDisplayCopyDisplayMode(did)
            let currentItem = currentCG.map(makeModeItem)

            var seen = Set<String>()
            var modeItems: [DisplayModeItem] = []
            for cgMode in allCGModes(for: did) {
                let item = makeModeItem(cgMode)
                if seen.insert(item.id).inserted {
                    modeItems.append(item)
                }
            }
            modeItems.sort {
                if $0.isHiDPI != $1.isHiDPI { return $0.isHiDPI && !$1.isHiDPI }
                if $0.width != $1.width { return $0.width > $1.width }
                if $0.height != $1.height { return $0.height > $1.height }
                return $0.refreshRate > $1.refreshRate
            }

            let ovURL = overrideURL(vendorID: vendor, productID: product)
            let exists = FileManager.default.fileExists(atPath: ovURL.path)

            snapshots.append(
                DisplaySnapshot(
                    id: did,
                    name: names[did] ?? "显示器 #\(did)",
                    vendorID: vendor,
                    productID: product,
                    serialNumber: serial,
                    isBuiltin: CGDisplayIsBuiltin(did) != 0,
                    isMain: CGDisplayIsMain(did) != 0,
                    widthMM: Double(size.width),
                    heightMM: Double(size.height),
                    currentMode: currentItem,
                    modes: modeItems,
                    overridePath: ovURL.path,
                    overrideExists: exists
                )
            )
        }

        snapshots.sort {
            if $0.isBuiltin != $1.isBuiltin { return !$0.isBuiltin && $1.isBuiltin }
            if $0.isMain != $1.isMain { return $0.isMain && !$1.isMain }
            return $0.id < $1.id
        }
        return snapshots
    }

    static func applyMode(_ target: DisplayModeItem, to displayID: CGDirectDisplayID) throws {
        let cgModes = allCGModes(for: displayID)
        let matches = cgModes.filter {
            $0.width == target.width &&
            $0.height == target.height &&
            ($0.pixelWidth > $0.width || $0.pixelHeight > $0.height) == target.isHiDPI
        }

        guard let chosen = matches.sorted(by: { a, b in
            let aExact = abs(a.refreshRate - target.refreshRate) < 0.6
            let bExact = abs(b.refreshRate - target.refreshRate) < 0.6
            if aExact != bExact { return aExact && !bExact }
            if a.isUsableForDesktopGUI() != b.isUsableForDesktopGUI() {
                return a.isUsableForDesktopGUI() && !b.isUsableForDesktopGUI()
            }
            return a.refreshRate > b.refreshRate
        }).first else {
            throw EngineError.modeNotFound("\(target.resolutionLabel) (\(target.isHiDPI ? "HiDPI" : "LoDPI"))")
        }

        var configRef: CGDisplayConfigRef?
        let beginErr = CGBeginDisplayConfiguration(&configRef)
        guard beginErr == .success, let cfg = configRef else {
            throw EngineError.configurationFailed("CGBeginDisplayConfiguration", beginErr)
        }

        let setErr = CGConfigureDisplayWithDisplayMode(cfg, displayID, chosen, nil)
        guard setErr == .success else {
            CGCancelDisplayConfiguration(cfg)
            throw EngineError.configurationFailed("CGConfigureDisplayWithDisplayMode", setErr)
        }

        let completeErr = CGCompleteDisplayConfiguration(cfg, .permanently)
        guard completeErr == .success else {
            throw EngineError.configurationFailed("CGCompleteDisplayConfiguration", completeErr)
        }
    }

    // MARK: - Override Plist Generation / Inspection / Backup / Restore / Remove

    static func encodeScaleResolutions(_ resolutions: [(Int, Int)]) -> [Data] {
        var result: [Data] = []
        var seen = Set<Data>()

        func appendUnique(_ data: Data) {
            if seen.insert(data).inserted {
                result.append(data)
            }
        }

        func pack2(_ a: UInt32, _ b: UInt32) -> Data {
            var values = [a.bigEndian, b.bigEndian]
            return Data(bytes: &values, count: 8)
        }

        func pack4(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) -> Data {
            var values = [a.bigEndian, b.bigEndian, c.bigEndian, d.bigEndian]
            return Data(bytes: &values, count: 16)
        }

        for (w, h) in resolutions where w > 0 && h > 0 {
            let uw = UInt32(w)
            let uh = UInt32(h)
            appendUnique(pack2(uw, uh))
            appendUnique(pack2(uw * 2, uh * 2))
            appendUnique(pack4(uw * 2, uh * 2, hiDPIFlag1, hiDPIFlag2))
        }
        return result
    }

    static func inspectOverridePlist(at path: String) throws -> DecodedOverrideInfo {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else {
            throw EngineError.noOverrideFound(path)
        }
        let data = try Data(contentsOf: url)
        guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw EngineError.invalidPlist("不是有效的字典 plist")
        }

        let vendor = plist["DisplayVendorID"] as? Int
        let product = plist["DisplayProductID"] as? Int
        let name = plist["DisplayProductName"] as? String
        let rawArray = plist["scale-resolutions"] as? [Data] ?? []

        var hiSet = Set<String>()
        var loSet = Set<String>()
        var hiList: [(Int, Int)] = []
        var loList: [(Int, Int)] = []

        for blob in rawArray {
            if blob.count == 16 {
                let vals: [UInt32] = blob.withUnsafeBytes { raw in
                    (0..<4).map { i in
                        raw.load(fromByteOffset: i * 4, as: UInt32.self).bigEndian
                    }
                }
                if vals[2] == hiDPIFlag1 && (vals[3] & 0x0020_0000) != 0 {
                    let ui = (Int(vals[0] / 2), Int(vals[1] / 2))
                    if hiSet.insert("\(ui.0)x\(ui.1)").inserted {
                        hiList.append(ui)
                    }
                }
            } else if blob.count == 8 {
                let vals: [UInt32] = blob.withUnsafeBytes { raw in
                    (0..<2).map { i in
                        raw.load(fromByteOffset: i * 4, as: UInt32.self).bigEndian
                    }
                }
                let sz = (Int(vals[0]), Int(vals[1]))
                if loSet.insert("\(sz.0)x\(sz.1)").inserted {
                    loList.append(sz)
                }
            }
        }

        hiList.sort { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 > $1.1 }
        loList.sort { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 > $1.1 }

        return DecodedOverrideInfo(
            path: path,
            vendorID: vendor,
            productID: product,
            productName: name,
            hiDPIResolutions: hiList,
            loDPIResolutions: loList
        )
    }

    static func generatePlist(
        for display: DisplaySnapshot,
        aspect: String,
        smooth: Bool,
        customText: String? = nil
    ) throws -> (url: URL, count: Int) {
        let resList: [(Int, Int)]
        if let customText, !customText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resList = try parseCustomResolutions(customText)
        } else if smooth {
            resList = smoothResolutions(for: aspect)
        } else {
            resList = aspectPresets[aspect] ?? aspectPresets["16:9"]!
        }

        let plistDict: [String: Any] = [
            "DisplayVendorID": Int(display.vendorID),
            "DisplayProductID": Int(display.productID),
            "DisplayProductName": display.name,
            "scale-resolutions": encodeScaleResolutions(resList),
        ]

        let xmlData = try PropertyListSerialization.data(
            fromPropertyList: plistDict,
            format: .xml,
            options: 0
        )

        let outURL = overrideURL(vendorID: display.vendorID, productID: display.productID, root: generatedRoot)
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try xmlData.write(to: outURL, options: .atomic)
        return (outURL, resList.count)
    }

    static func backupCurrentOverrides() throws -> (backupDir: URL, count: Int) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: overridesRoot.path) else {
            throw EngineError.noOverrideFound(overridesRoot.path)
        }
        let entries = try fm.contentsOfDirectory(at: overridesRoot, includingPropertiesForKeys: nil)
        let vendorDirs = entries.filter { $0.lastPathComponent.hasPrefix("DisplayVendorID-") }
        guard !vendorDirs.isEmpty else {
            throw EngineError.noOverrideFound("系统 Overrides 目录下暂无 DisplayVendorID-* 文件")
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let ts = formatter.string(from: Date())
        let destDir = backupRoot.appendingPathComponent(ts, isDirectory: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        var fileCount = 0
        for vdir in vendorDirs {
            let files = try fm.contentsOfDirectory(at: vdir, includingPropertiesForKeys: nil)
            let targetVDir = destDir.appendingPathComponent(vdir.lastPathComponent, isDirectory: true)
            try fm.createDirectory(at: targetVDir, withIntermediateDirectories: true)
            for file in files {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: file.path, isDirectory: &isDir), !isDir.boolValue {
                    try fm.copyItem(at: file, to: targetVDir.appendingPathComponent(file.lastPathComponent))
                    fileCount += 1
                }
            }
        }

        let latestLink = backupRoot.appendingPathComponent("latest")
        if fm.fileExists(atPath: latestLink.path) || (try? fm.destinationOfSymbolicLink(atPath: latestLink.path)) != nil {
            try? fm.removeItem(at: latestLink)
        }
        try fm.createSymbolicLink(atPath: latestLink.path, withDestinationPath: ts)
        return (destDir, fileCount)
    }

    private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func runAdminShell(_ shellCmd: String) throws {
        let escapedForAppleScript = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let scriptSource = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"

        guard let script = NSAppleScript(source: scriptSource) else {
            throw EngineError.appleScriptFailed("无法创建授权脚本")
        }
        var errInfo: NSDictionary?
        script.executeAndReturnError(&errInfo)
        if let errInfo {
            let msg = (errInfo[NSAppleScript.errorMessage] as? String) ?? "未知错误"
            throw EngineError.appleScriptFailed(msg)
        }
    }

    static func installPlistWithAdminPrompt(source: URL, destination: URL) throws {
        let dstDir = destination.deletingLastPathComponent().path
        let cmd =
            "mkdir -p \(shellQuote(dstDir)) && " +
            "cp \(shellQuote(source.path)) \(shellQuote(destination.path)) && " +
            "chown root:wheel \(shellQuote(destination.path)) && " +
            "chmod 644 \(shellQuote(destination.path))"
        try runAdminShell(cmd)
    }

    static func removeOverrideWithAdminPrompt(for display: DisplaySnapshot) throws {
        let target = overrideURL(vendorID: display.vendorID, productID: display.productID)
        guard FileManager.default.fileExists(atPath: target.path) else {
            throw EngineError.noOverrideFound("该显示器当前未安装系统 Override 配置")
        }
        let cmd = "rm -f \(shellQuote(target.path))"
        try runAdminShell(cmd)
    }

    static func restoreLatestBackupForDisplay(_ display: DisplaySnapshot) throws -> URL {
        let latest = backupRoot.appendingPathComponent("latest").resolvingSymlinksInPath()
        let src = overrideURL(vendorID: display.vendorID, productID: display.productID, root: latest)
        guard FileManager.default.fileExists(atPath: src.path) else {
            throw EngineError.noOverrideFound("最新备份中找不到 \(display.name) 的配置文件")
        }
        let dst = overrideURL(vendorID: display.vendorID, productID: display.productID, root: overridesRoot)
        try installPlistWithAdminPrompt(source: src, destination: dst)
        return dst
    }
}
