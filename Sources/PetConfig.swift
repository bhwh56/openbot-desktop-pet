import Foundation
import AppKit

enum HUDDisplayMode: String, Codable, CaseIterable {
    case autoExpand = "auto"      // 工作时自动展开详细步骤，待机收成迷你胶囊
    case alwaysExpanded = "full"  // 始终展开完整思考与速度卡片
    case compactPill = "pill"     // 仅显示迷你状态与速度胶囊
    case hidden = "hidden"        // 隐藏卡片，只留楪祈桌宠

    var title: String {
        switch self {
        case .autoExpand: return "仅工作时自动显示（待机隐藏）"
        case .alwaysExpanded: return "始终展开思考卡片"
        case .compactPill: return "始终显示迷你速度胶囊"
        case .hidden: return "完全隐藏信息卡片"
        }
    }
}

enum PetSizePreset: String, Codable, CaseIterable {
    case small = "small"
    case medium = "medium"
    case large = "large"

    var points: CGFloat {
        switch self {
        case .small: return 132
        case .medium: return 168
        case .large: return 210
        }
    }

    var title: String {
        switch self {
        case .small: return "小巧 (132px)"
        case .medium: return "标准 (168px)"
        case .large: return "大号 (210px)"
        }
    }
}

struct PetConfig: Codable {
    var posX: Double? = nil
    var posY: Double? = nil
    var hudMode: HUDDisplayMode = .autoExpand
    var sizePreset: PetSizePreset = .medium
    var alwaysOnTop: Bool = true
    var hideInFullscreen: Bool = true
    /// nil = 自动跟随当前最活跃智能体；非空 = 锁定指定 agentId
    var pinnedAgentId: String? = nil
    var preferCharsPerSec: Bool = false

    enum CodingKeys: String, CodingKey {
        case posX, posY, hudMode, sizePreset, alwaysOnTop, hideInFullscreen, pinnedAgentId, preferCharsPerSec
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        posX = try c.decodeIfPresent(Double.self, forKey: .posX)
        posY = try c.decodeIfPresent(Double.self, forKey: .posY)
        hudMode = try c.decodeIfPresent(HUDDisplayMode.self, forKey: .hudMode) ?? .autoExpand
        sizePreset = try c.decodeIfPresent(PetSizePreset.self, forKey: .sizePreset) ?? .medium
        alwaysOnTop = try c.decodeIfPresent(Bool.self, forKey: .alwaysOnTop) ?? true
        hideInFullscreen = try c.decodeIfPresent(Bool.self, forKey: .hideInFullscreen) ?? true
        pinnedAgentId = try c.decodeIfPresent(String.self, forKey: .pinnedAgentId)
        preferCharsPerSec = try c.decodeIfPresent(Bool.self, forKey: .preferCharsPerSec) ?? false
    }

    static var supportDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("InoriPet", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var configURL: URL {
        supportDir.appendingPathComponent("config.json")
    }

    static var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.openbotpet.app.plist")
    }

    static func load() -> PetConfig {
        guard let data = try? Data(contentsOf: configURL),
              let cfg = try? JSONDecoder().decode(PetConfig.self, from: data) else {
            return PetConfig()
        }
        return cfg
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            try? data.write(to: Self.configURL, options: .atomic)
        }
    }

    static var isLaunchAtLoginEnabled: Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    static func toggleLaunchAtLogin() {
        let fm = FileManager.default
        if fm.fileExists(atPath: launchAgentURL.path) {
            try? fm.removeItem(at: launchAgentURL)
            return
        }
        let exe = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let plist: [String: Any] = [
            "Label": "com.openbotpet.app",
            "ProgramArguments": [exe],
            "RunAtLoad": true,
            "KeepAlive": false
        ]
        try? fm.createDirectory(at: launchAgentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: launchAgentURL)
        }
    }
}
