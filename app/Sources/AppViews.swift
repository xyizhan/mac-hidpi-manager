import AppKit
import Combine
import ServiceManagement
import SwiftUI

// MARK: - ViewModel

@MainActor
final class HiDPIStore: ObservableObject {
    @Published var displays: [DisplaySnapshot] = []
    @Published var selectedDisplayID: CGDirectDisplayID?
    @Published var showAllModes: Bool = false
    @Published var selectedAspect: String = "16:9"
    @Published var useSmoothRange: Bool = true
    @Published var customResolutionsText: String = ""
    @Published var launchAtLogin: Bool = false
    @Published var statusMessage: String = "就绪"
    @Published var statusIsError: Bool = false
    @Published var inspectInfo: DecodedOverrideInfo?
    @Published var showingInspectSheet: Bool = false
    @Published var alertTitle: String = ""
    @Published var alertMessage: String = ""
    @Published var showingAlert: Bool = false
    @Published var showingRemoveConfirm: Bool = false
    @Published private(set) var pinnedModes: [String: String] = [:]

    private let pinnedDefaultsKey = "io.github.mac-hidpi-manager.pinnedModes"
    private var screenObserver: Any?

    init() {
        if let saved = UserDefaults.standard.dictionary(forKey: pinnedDefaultsKey) as? [String: String] {
            pinnedModes = saved
        }
        syncLaunchAtLoginState()
        refresh()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh(silent: true)
            }
        }
    }

    var activeDisplay: DisplaySnapshot? {
        if let id = selectedDisplayID, let found = displays.first(where: { $0.id == id }) {
            return found
        }
        return displays.first
    }

    func pinnedKey(for display: DisplaySnapshot) -> String? {
        pinnedModes["\(display.vendorHex)-\(display.productHex)"]
    }

    func pinCurrentMode(for display: DisplaySnapshot) {
        guard let cur = display.currentMode else { return }
        let dKey = "\(display.vendorHex)-\(display.productHex)"
        pinnedModes[dKey] = cur.compactKey
        UserDefaults.standard.set(pinnedModes, forKey: pinnedDefaultsKey)
        setStatus("已将 \(cur.resolutionLabel) 收藏到 \(display.name) 的一键快捷档位", isError: false)
    }

    func clearPinnedMode(for display: DisplaySnapshot) {
        let dKey = "\(display.vendorHex)-\(display.productHex)"
        pinnedModes.removeValue(forKey: dKey)
        UserDefaults.standard.set(pinnedModes, forKey: pinnedDefaultsKey)
        setStatus("已清除 \(display.name) 的收藏快捷档位", isError: false)
    }

    func syncLaunchAtLoginState() {
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            syncLaunchAtLoginState()
            setStatus(enabled ? "已开启开机自动启动" : "已关闭开机自动启动", isError: false)
        } catch {
            syncLaunchAtLoginState()
            setStatus("设置开机自启失败：\(error.localizedDescription)（请确保 App 位于 /Applications）", isError: true)
        }
    }

    func refresh(silent: Bool = false) {
        do {
            let loaded = try DisplayEngine.loadDisplays()
            self.displays = loaded
            if let current = selectedDisplayID, loaded.contains(where: { $0.id == current }) {
                // keep current selection
            } else {
                self.selectedDisplayID = loaded.first?.id
            }
            if let d = activeDisplay {
                self.selectedAspect = d.inferredAspect
            }
            if !silent {
                setStatus("已刷新显示器状态（共检测到 \(loaded.count) 台显示器）", isError: false)
            }
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    func selectDisplay(_ id: CGDirectDisplayID) {
        selectedDisplayID = id
        if let d = activeDisplay {
            selectedAspect = d.inferredAspect
        }
    }

    func switchTo(mode: DisplayModeItem, on display: DisplaySnapshot) {
        do {
            try DisplayEngine.applyMode(mode, to: display.id)
            refresh(silent: true)
            let tag = mode.isHiDPI ? "HiDPI" : "LoDPI"
            setStatus("已切换 \(display.name) → \(mode.resolutionLabel) \(mode.hzLabel) [\(tag)]", isError: false)
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    func backupOverrides() {
        do {
            let res = try DisplayEngine.backupCurrentOverrides()
            setStatus("已备份 \(res.count) 个配置文件到 \(res.backupDir.lastPathComponent)", isError: false)
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    func generateAndInstallForActiveDisplay() {
        guard let display = activeDisplay else { return }
        do {
            let generated = try DisplayEngine.generatePlist(
                for: display,
                aspect: selectedAspect,
                smooth: useSmoothRange,
                customText: customResolutionsText
            )
            let dst = DisplayEngine.overrideURL(vendorID: display.vendorID, productID: display.productID)
            try DisplayEngine.installPlistWithAdminPrompt(source: generated.url, destination: dst)
            refresh(silent: true)
            setStatus("已为 \(display.name) 安装原生 HiDPI 配置（共 \(generated.count) 档）", isError: false)
            alertTitle = "原生 HiDPI 配置已安装"
            alertMessage = "已写入 \(generated.count) 组 HiDPI 分辨率至：\n\(dst.path)\n\n请重新插拔显示器或重启 Mac，系统将立即加载新的 HiDPI 缩放档位。"
            showingAlert = true
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    func restoreLatestForActiveDisplay() {
        guard let display = activeDisplay else { return }
        do {
            let dst = try DisplayEngine.restoreLatestBackupForDisplay(display)
            refresh(silent: true)
            setStatus("已从最新备份恢复 \(display.name) 的系统配置", isError: false)
            alertTitle = "已从备份恢复配置"
            alertMessage = "已恢复至：\n\(dst.path)\n\n重新插拔显示器或重启 Mac 后生效。"
            showingAlert = true
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    func removeActiveOverride() {
        guard let display = activeDisplay else { return }
        do {
            try DisplayEngine.removeOverrideWithAdminPrompt(for: display)
            refresh(silent: true)
            setStatus("已移除 \(display.name) 的系统 Override 配置", isError: false)
            alertTitle = "已移除系统 Override 配置"
            alertMessage = "重新插拔显示器或重启 Mac 后，该显示器将恢复 macOS 出厂默认分辨率列表。"
            showingAlert = true
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    func inspectActiveOverride() {
        guard let display = activeDisplay else { return }
        do {
            inspectInfo = try DisplayEngine.inspectOverridePlist(at: display.overridePath)
            showingInspectSheet = true
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    func openBackupFolder() {
        let dir = DisplayEngine.backupRoot
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func openSystemDisplaySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func setStatus(_ msg: String, isError: Bool) {
        statusMessage = msg
        statusIsError = isError
    }
}

// MARK: - Main SwiftUI Window

struct MainDashboardView: View {
    @ObservedObject var store: HiDPIStore
    @State private var sliderIndex: Double = 0
    @State private var isDraggingSlider: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if let display = store.activeDisplay {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        displaySummaryCard(display)
                        quickPresetSection(display)
                        sliderSection(display)
                        overrideManagementSection(display)
                        allModesSection(display)
                    }
                    .padding(18)
                }
            } else {
                Spacer()
                Text("未检测到活动显示器")
                    .foregroundStyle(.secondary)
                Spacer()
            }

            Divider()
            statusFooter
        }
        .frame(minWidth: 580, idealWidth: 620, minHeight: 660, idealHeight: 720)
        .sheet(isPresented: $store.showingInspectSheet) {
            if let info = store.inspectInfo {
                InspectOverrideSheet(info: info)
            }
        }
        .alert(store.alertTitle, isPresented: $store.showingAlert) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(store.alertMessage)
        }
        .confirmationDialog(
            "移除当前显示器的系统 Override 配置？",
            isPresented: $store.showingRemoveConfirm,
            titleVisibility: .visible
        ) {
            Button("确认移除（恢复 macOS 默认）", role: .destructive) {
                store.removeActiveOverride()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("建议先点击「备份当前配置」。移除后重连显示器或重启 Mac 将恢复系统默认分辨率。")
        }
        .onAppear { syncSlider() }
        .onChange(of: store.selectedDisplayID) { _, _ in syncSlider() }
        .onChange(of: store.activeDisplay?.currentMode) { _, _ in
            if !isDraggingSlider { syncSlider() }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "display")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("HiDPI Manager")
                    .font(.headline)
                Text("Open Source · 零依赖 macOS 原生外接屏缩放管理")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if store.displays.count > 1 {
                Picker("显示器", selection: Binding(
                    get: { store.selectedDisplayID ?? store.displays.first?.id ?? 0 },
                    set: { store.selectDisplay($0) }
                )) {
                    ForEach(store.displays) { d in
                        Text("\(d.name)\(d.isMain ? " (主屏)" : "")").tag(d.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 190)
            }

            Button {
                store.refresh()
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.regularMaterial)
    }

    private func displaySummaryCard(_ d: DisplaySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(d.name)
                            .font(.title3.weight(.semibold))
                        if d.isMain {
                            badge("主屏", color: .blue)
                        }
                        badge(d.isBuiltin ? "内置屏" : "外接屏", color: .secondary)
                    }
                    Text(summarySubtitle(d))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let cm = d.currentMode {
                    VStack(alignment: .trailing, spacing: 4) {
                        badge(
                            cm.isHiDPI ? "HiDPI \(String(format: "%g", cm.scaleFactor))x 已开启" : "LoDPI 1x",
                            color: cm.isHiDPI ? .green : .orange
                        )
                        Text("UI \(cm.resolutionLabel) · \(cm.hzLabel)")
                            .font(.callout.monospacedDigit().weight(.medium))
                        Text("渲染画布 \(cm.pixelLabel)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Divider()

            HStack(spacing: 12) {
                Label(
                    d.overrideExists ? "系统原生 Override 已就绪" : "系统原生 Override 未配置",
                    systemImage: d.overrideExists ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(d.overrideExists ? .green : .orange)

                Spacer()

                if d.overrideExists {
                    Button("查看配置详情") {
                        store.inspectActiveOverride()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }

                Button("系统显示器设置") {
                    store.openSystemDisplaySettings()
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func summarySubtitle(_ d: DisplaySnapshot) -> String {
        var parts = ["ID: 0x\(d.vendorHex) / 0x\(d.productHex)"]
        if d.diagonalInches > 0 {
            parts.append(String(format: "约 %.1f 英寸 (%.0f×%.0fmm)", d.diagonalInches, d.widthMM, d.heightMM))
        }
        parts.append("可用 HiDPI: \(d.sliderHiDPIModes.count) 档")
        return parts.joined(separator: "  ·  ")
    }

    private func quickPresetSection(_ d: DisplaySnapshot) -> some View {
        let pinnedKey = store.pinnedKey(for: d)
        let presets = d.quickPresets(pinnedKey: pinnedKey)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("一键快捷档位")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if d.currentMode != nil {
                    Button {
                        store.pinCurrentMode(for: d)
                    } label: {
                        Label("收藏当前档位", systemImage: "star")
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                if pinnedKey != nil {
                    Button("清除收藏") {
                        store.clearPinnedMode(for: d)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            if presets.isEmpty {
                Text("当前显示器暂无可用 HiDPI 档位，请先点击下方「生成并安装配置」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(Array(presets.enumerated()), id: \.offset) { _, item in
                        let isCurrent = isSameResolution(d.currentMode, item.mode)
                        Button {
                            store.switchTo(mode: item.mode, on: d)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 4) {
                                        if item.isPinned {
                                            Image(systemName: "star.fill")
                                                .font(.caption2)
                                                .foregroundStyle(isCurrent ? Color.yellow : Color.orange)
                                        }
                                        Text(item.title)
                                            .font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                                    }
                                    Text(item.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(isCurrent ? Color.white.opacity(0.88) : .secondary)
                                }
                                Spacer()
                                if isCurrent {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.title3)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isCurrent ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
                            )
                            .foregroundStyle(isCurrent ? .white : .primary)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(
                                        isCurrent ? Color.accentColor : Color.primary.opacity(0.1),
                                        lineWidth: 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func sliderSection(_ d: DisplaySnapshot) -> some View {
        let hiModes = d.sliderHiDPIModes
        if hiModes.count >= 2 {
            let clampedIdx = min(max(Int(sliderIndex.rounded()), 0), hiModes.count - 1)
            let previewMode = hiModes[clampedIdx]

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("HiDPI 精细调节滑块")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(previewMode.resolutionLabel)  (画布 \(previewMode.pixelLabel))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Text("字更大")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Slider(
                        value: $sliderIndex,
                        in: 0...Double(hiModes.count - 1),
                        step: 1
                    ) { editing in
                        isDraggingSlider = editing
                        if !editing {
                            let idx = min(max(Int(sliderIndex.rounded()), 0), hiModes.count - 1)
                            store.switchTo(mode: hiModes[idx], on: d)
                        }
                    }
                    Text("内容更多")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
            }
        }
    }

    private func overrideManagementSection(_ d: DisplaySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("系统原生 HiDPI 配置（写入系统后脱离软件永久生效）")
                .font(.subheadline.weight(.semibold))

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("屏幕比例")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $store.selectedAspect) {
                        Text("16:9（2K / 4K 常见）").tag("16:9")
                        Text("16:10").tag("16:10")
                        Text("21:9（带鱼屏）").tag("21:9")
                        Text("32:9（超宽屏）").tag("32:9")
                    }
                    .labelsHidden()
                    .frame(width: 175)

                    Toggle("精细多档", isOn: $store.useSmoothRange)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .help("按步进生成几十个连续 HiDPI 档位，便于滑块微调")

                    Spacer()

                    Button {
                        store.generateAndInstallForActiveDisplay()
                    } label: {
                        Label("生成并安装", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Text("自定义（可选）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("留空按上方比例生成；或填如 1712x963, 1920x1080, 2048x1152", text: $store.customResolutionsText)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                }

                Divider()

                HStack(spacing: 8) {
                    Button {
                        store.backupOverrides()
                    } label: {
                        Label("备份当前配置", systemImage: "externaldrive.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        store.restoreLatestForActiveDisplay()
                    } label: {
                        Label("从备份恢复", systemImage: "arrow.uturn.backward.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if d.overrideExists {
                        Button(role: .destructive) {
                            store.showingRemoveConfirm = true
                        } label: {
                            Label("恢复系统默认", systemImage: "trash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Spacer()

                    Button {
                        store.openBackupFolder()
                    } label: {
                        Label("备份目录", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private func allModesSection(_ d: DisplaySnapshot) -> some View {
        let list = store.showAllModes
            ? d.modes.filter { $0.usableForDesktop }
            : d.sliderHiDPIModes.reversed()

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("全部可用分辨率（\(list.count)）")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Toggle("包含 LoDPI", isOn: $store.showAllModes)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)
            }

            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { idx, mode in
                    let isCurrent = isSameResolution(d.currentMode, mode)
                    Button {
                        store.switchTo(mode: mode, on: d)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary.opacity(0.35))
                                .font(.caption)
                            Text(mode.resolutionLabel)
                                .font(.callout.monospacedDigit().weight(isCurrent ? .semibold : .regular))
                                .frame(width: 110, alignment: .leading)
                            badge(mode.isHiDPI ? "HiDPI" : "LoDPI", color: mode.isHiDPI ? .green : .secondary)
                            Text(mode.hzLabel)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("画布 \(mode.pixelLabel)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(isCurrent ? Color.accentColor.opacity(0.1) : Color.clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if idx < list.count - 1 {
                        Divider().padding(.leading, 32)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private var statusFooter: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(store.statusIsError ? Color.red : Color.green)
                .frame(width: 7, height: 7)
            Text(store.statusMessage)
                .font(.caption)
                .foregroundStyle(store.statusIsError ? .red : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Toggle("开机自启", isOn: Binding(
                get: { store.launchAtLogin },
                set: { store.setLaunchAtLogin($0) }
            ))
            .toggleStyle(.checkbox)
            .font(.caption)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private func isSameResolution(_ a: DisplayModeItem?, _ b: DisplayModeItem) -> Bool {
        guard let a else { return false }
        return a.width == b.width && a.height == b.height && a.isHiDPI == b.isHiDPI
    }

    private func syncSlider() {
        guard let d = store.activeDisplay else { return }
        let hiModes = d.sliderHiDPIModes
        guard !hiModes.isEmpty else { return }
        if let cur = d.currentMode,
           let idx = hiModes.firstIndex(where: { $0.width == cur.width && $0.height == cur.height }) {
            sliderIndex = Double(idx)
        } else if let cur = d.currentMode {
            let nearest = hiModes.enumerated().min(by: { abs($0.element.width - cur.width) < abs($1.element.width - cur.width) })?.offset ?? 0
            sliderIndex = Double(nearest)
        }
    }
}

struct InspectOverrideSheet: View {
    let info: DecodedOverrideInfo
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("系统原生 Display Override 详情")
                    .font(.headline)
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Text(info.path)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            if let v = info.vendorID, let p = info.productID {
                Text("VendorID: 0x\(String(v, radix: 16)) (\(v))  ·  ProductID: 0x\(String(p, radix: 16)) (\(p))")
                    .font(.caption)
            }

            Divider()

            Text("包含的 HiDPI 逻辑分辨率（共 \(info.hiDPIResolutions.count) 档）")
                .font(.subheadline.weight(.semibold))

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))], spacing: 6) {
                    ForEach(Array(info.hiDPIResolutions.enumerated()), id: \.offset) { _, pair in
                        Text("\(pair.0) × \(pair.1)")
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            .frame(minHeight: 180)
        }
        .padding(18)
        .frame(width: 480, height: 360)
    }
}

// MARK: - AppDelegate (Main Window + Menu Bar Status Item)

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = HiDPIStore()
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupStatusBar()
        showMainWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = item.button {
            let img = NSImage(systemSymbolName: "display", accessibilityDescription: "HiDPI Manager")
            img?.isTemplate = true
            btn.image = img
            btn.toolTip = "HiDPI Manager"
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        store.refresh(silent: true)

        if let d = store.activeDisplay {
            let headerText: String
            if let cm = d.currentMode {
                headerText = "\(d.name) · \(cm.resolutionLabel) (\(cm.isHiDPI ? "HiDPI" : "LoDPI"))"
            } else {
                headerText = d.name
            }
            let header = NSMenuItem(title: headerText, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(.separator())

            for preset in d.quickPresets(pinnedKey: store.pinnedKey(for: d)) {
                let prefix = preset.isPinned ? "★ " : ""
                let title = "\(prefix)\(preset.title)  —  \(preset.subtitle)"
                let mi = NSMenuItem(title: title, action: #selector(handleQuickSwitch(_:)), keyEquivalent: "")
                mi.target = self
                mi.representedObject = (d, preset.mode)
                if let cur = d.currentMode,
                   cur.width == preset.mode.width && cur.height == preset.mode.height && cur.isHiDPI == preset.mode.isHiDPI {
                    mi.state = .on
                }
                menu.addItem(mi)
            }
            menu.addItem(.separator())
        }

        let openItem = NSMenuItem(title: "打开 HiDPI Manager 主界面…", action: #selector(showMainWindow), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)

        let backupItem = NSMenuItem(title: "立即备份系统 HiDPI 配置", action: #selector(handleBackup), keyEquivalent: "")
        backupItem.target = self
        menu.addItem(backupItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 HiDPI Manager", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func handleQuickSwitch(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? (DisplaySnapshot, DisplayModeItem) else { return }
        store.switchTo(mode: pair.1, on: pair.0)
    }

    @objc private func handleBackup() {
        store.backupOverrides()
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }

    @objc func showMainWindow() {
        if let win = mainWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = MainDashboardView(store: store)
        let hosting = NSHostingController(rootView: contentView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "HiDPI Manager"
        window.contentViewController = hosting
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        mainWindow = window
    }
}

// MARK: - Entry Point

@main
struct HiDPIManagerMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
