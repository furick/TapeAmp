import SwiftUI
import AppKit
import TapeAmpUpdater

// ============================================================================
// Dedicated Native Software Update Window View (Skin-Independent, ~520×420)
// ============================================================================

public struct SoftwareUpdateView: View {
    @ObservedObject var coordinator: UpdateCoordinator
    let onInstallAndRelaunch: () -> Void
    let onClose: () -> Void

    public init(
        coordinator: UpdateCoordinator,
        onInstallAndRelaunch: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.onInstallAndRelaunch = onInstallAndRelaunch
        self.onClose = onClose
    }

    private var currentReleaseForHeader: UpdateRelease? {
        switch coordinator.state {
        case .available(let r),
             .downloading(let r, _, _, _),
             .verifying(let r),
             .extracting(let r),
             .readyToInstall(let r, _, _, _, _),
             .installing(let r):
            return r
        default:
            return coordinator.availableRelease
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerSection
            Divider()
            contentSection
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footerSection
        }
        .frame(width: 520, height: 420)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(headerTitle)
                        .font(.system(size: 15, weight: .bold))
                    if let rel = currentReleaseForHeader, rel.isPrerelease {
                        Text("Pre-release")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14))
                            .cornerRadius(4)
                    }
                }
                Text(headerSubtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var headerTitle: String {
        switch coordinator.state {
        case .checking:
            return "正在检查更新…"
        case .upToDate(_, let noReleases):
            return noReleases ? "暂无已发布版本" : "TapeAmp 已是最新版本"
        case .available(let rel):
            return "发现新版本 v\(rel.version.normalizedString)"
        case .downloading(let rel, _, _, _):
            return "正在下载 v\(rel.version.normalizedString)"
        case .verifying(let rel):
            return "正在校验 v\(rel.version.normalizedString)"
        case .extracting(let rel):
            return "正在准备安装 v\(rel.version.normalizedString)"
        case .readyToInstall(let rel, _, _, _, _):
            return "v\(rel.version.normalizedString) 已就绪"
        case .installing(let rel):
            return "正在安装 v\(rel.version.normalizedString)…"
        case .failed:
            return "检查或更新失败"
        case .idle:
            return "TapeAmp 软件更新"
        }
    }

    private var headerSubtitle: String {
        let current = "当前版本：\(coordinator.currentVersionInfo.displayVersion)"
        if let rel = currentReleaseForHeader {
            let sizeStr = ByteCountFormatter.string(fromByteCount: rel.archiveAsset.size, countStyle: .file)
            return "\(current)  ·  安装包 \(sizeStr)"
        }
        if let checked = coordinator.preferences.lastCheckedAt {
            return "\(current)  ·  上次检查：\(Self.shortDateString(checked))"
        }
        return current
    }

    // MARK: - Main Content

    @ViewBuilder
    private var contentSection: some View {
        switch coordinator.state {
        case .idle:
            VStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath.circle")
                    .font(.system(size: 34))
                    .foregroundColor(.secondary)
                Text("点击下方「检查更新」获取 GitHub 最新版本。")
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .checking:
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                Text("正在从 GitHub Releases 获取版本信息…")
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .upToDate(let checkedAt, let noReleasesYet):
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 34))
                    .foregroundColor(.green)
                Text(noReleasesYet ? "当前通道暂无可下载的发布版本。" : "你已安装最新版本的 TapeAmp。")
                    .font(.system(size: 13, weight: .medium))
                Text("检查时间：\(Self.shortDateString(checkedAt))  ·  通道：\(coordinator.preferences.channel.shortName)")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .available(let release):
            releaseNotesView(release: release)

        case .downloading(let release, let received, let total, let progress):
            VStack(alignment: .leading, spacing: 14) {
                releaseNotesView(release: release)
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                    HStack {
                        let recStr = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
                        let totStr = total > 0 ? ByteCountFormatter.string(fromByteCount: total, countStyle: .file) : "未知"
                        Text("\(recStr) / \(totStr)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
            }

        case .verifying(let release):
            busyProgressStage(
                release: release,
                label: "正在进行 SHA-256 完整性校验…"
            )

        case .extracting(let release):
            busyProgressStage(
                release: release,
                label: "正在解压并验证应用包与架构签名…"
            )

        case .readyToInstall(let release, _, _, _, let capability):
            VStack(alignment: .leading, spacing: 12) {
                releaseNotesView(release: release)
                HStack(spacing: 10) {
                    Image(systemName: capability.canInstallInPlace ? "checkmark.shield.fill" : "folder.fill")
                        .foregroundColor(capability.canInstallInPlace ? .green : .orange)
                        .font(.system(size: 16))
                    Text(capabilityHint(capability))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.09))
                .cornerRadius(8)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }

        case .installing:
            VStack(spacing: 12) {
                ProgressView()
                Text("正在准备替换应用并重启 TapeAmp…")
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed(let message, _):
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 32))
                    .foregroundColor(.orange)
                Text(message)
                    .font(.system(size: 12.5))
                    .multilineTextAlignment(.center)
                    .foregroundColor(.primary)
                    .padding(.horizontal, 28)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func busyProgressStage(release: UpdateRelease, label: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            releaseNotesView(release: release)
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
        }
    }

    private func releaseNotesView(release: UpdateRelease) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("更新说明")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                if let published = release.publishedAt {
                    Text(Self.shortDateString(published))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)

            ScrollView {
                let rawNotes = release.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines)
                let bodyText = rawNotes.isEmpty ? "此版本未附带更新说明。" : rawNotes
                Group {
                    if let attributed = try? AttributedString(
                        markdown: bodyText,
                        options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                    ) {
                        Text(attributed)
                    } else {
                        Text(bodyText)
                    }
                }
                .font(.system(size: 12))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .background(Color.secondary.opacity(0.07))
            .cornerRadius(8)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
    }

    private func capabilityHint(_ capability: UpdateInstallCapability) -> String {
        switch capability {
        case .directSwap:
            return "已完成 SHA-256 与代码签名校验。点击「安装并重启」将保存播放队列、替换应用并自动重启。"
        case .requiresAdminAuthorization:
            return "安装包已校验通过。当前安装目录需要管理员权限，点击后将弹出系统授权确认。"
        case .translocated:
            return "当前 TapeAmp 正在系统隔离或只读卷中运行，无法直接原地替换。请先将应用移至「应用程序」文件夹，或打开安装包手动覆盖。"
        case .unbundledExecutable:
            return "当前为开发模式直接运行。安装包已校验完成，可在 Finder 中查看下载的 .zip 包。"
        }
    }

    // MARK: - Footer Controls

    private var footerSection: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                Toggle("自动检查更新", isOn: Binding(
                    get: { coordinator.preferences.automaticallyChecksForUpdates },
                    set: { coordinator.setAutomaticChecks($0) }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))

                Spacer()

                Picker("通道", selection: Binding(
                    get: { coordinator.preferences.channel },
                    set: { newChannel in
                        coordinator.setChannel(newChannel)
                        coordinator.checkForUpdates(userInitiated: true)
                    }
                )) {
                    ForEach(UpdateChannel.allCases) { ch in
                        Text(ch.shortName).tag(ch)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 136)
                .disabled(isBusy)
            }

            HStack(spacing: 8) {
                if case .available(let release) = coordinator.state {
                    Button("跳过此版本") {
                        coordinator.skipVersion(release.version)
                        onClose()
                    }
                    .controlSize(.small)
                }

                if let linkURL = externalLinkURL {
                    Button("在 GitHub 查看") {
                        NSWorkspace.shared.open(linkURL)
                    }
                    .controlSize(.small)
                }

                Spacer()

                actionButtons
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var actionButtons: some View {
        switch coordinator.state {
        case .idle, .upToDate:
            Button("关闭") { onClose() }
                .controlSize(.small)
            Button("检查更新") {
                coordinator.checkForUpdates(userInitiated: true)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

        case .checking, .verifying, .extracting, .installing:
            Button("关闭") { onClose() }
                .controlSize(.small)
                .disabled(coordinator.state.isInstalling)

        case .available(let release):
            Button("稍后") { onClose() }
                .controlSize(.small)
            Button("下载更新") {
                coordinator.downloadAndPrepareUpdate(release)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

        case .downloading:
            Button("取消下载") {
                coordinator.cancelDownload()
            }
            .controlSize(.small)

        case .readyToInstall(_, _, _, let archiveURL, let capability):
            Button("稍后") { onClose() }
                .controlSize(.small)
            switch capability {
            case .directSwap:
                Button("安装并重启") {
                    onInstallAndRelaunch()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            case .requiresAdminAuthorization:
                Button("授权并安装") {
                    onInstallAndRelaunch()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            case .translocated, .unbundledExecutable:
                Button("在 Finder 中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([archiveURL])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

        case .failed:
            Button("关闭") { onClose() }
                .controlSize(.small)
            Button("重试") {
                coordinator.checkForUpdates(userInitiated: true)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    private var externalLinkURL: URL? {
        if let rel = currentReleaseForHeader {
            return rel.htmlURL
        }
        if case .failed(_, let recoveryURL) = coordinator.state {
            return recoveryURL ?? coordinator.currentVersionInfo.releasesPageURL
        }
        return coordinator.currentVersionInfo.releasesPageURL
    }

    private var isBusy: Bool {
        switch coordinator.state {
        case .checking, .downloading, .verifying, .extracting, .installing:
            return true
        default:
            return false
        }
    }

    private static func shortDateString(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        return fmt.string(from: date)
    }
}

private extension UpdateState {
    var isInstalling: Bool {
        if case .installing = self { return true }
        return false
    }
}

// ============================================================================
// Compact Settings GroupBox for AudioSettingsAndSignalPathSheet (`⌘,`)
// ============================================================================

public struct SoftwareUpdateSettingsCard: View {
    @ObservedObject var coordinator: UpdateCoordinator
    let onOpenUpdateWindow: (_ triggerCheck: Bool) -> Void

    public init(
        coordinator: UpdateCoordinator,
        onOpenUpdateWindow: @escaping (_ triggerCheck: Bool) -> Void
    ) {
        self.coordinator = coordinator
        self.onOpenUpdateWindow = onOpenUpdateWindow
    }

    public var body: some View {
        GroupBox("软件更新") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("当前版本：\(coordinator.currentVersionInfo.displayVersion)")
                                .font(.system(size: 12, weight: .medium))
                            if let rel = coordinator.availableRelease {
                                Text("新版本 v\(rel.version.normalizedString)")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(.accentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.14))
                                    .cornerRadius(4)
                            }
                        }
                        if let checked = coordinator.preferences.lastCheckedAt {
                            Text("上次检查：\(Self.shortDate(checked))")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                    }

                    Spacer()

                    if coordinator.availableRelease != nil {
                        Button("查看更新…") {
                            onOpenUpdateWindow(false)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Button("检查更新…") {
                            onOpenUpdateWindow(true)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Divider().opacity(0.45)

                HStack(spacing: 12) {
                    Toggle("启动及每日自动检查更新", isOn: Binding(
                        get: { coordinator.preferences.automaticallyChecksForUpdates },
                        set: { coordinator.setAutomaticChecks($0) }
                    ))
                    .font(.system(size: 11.5))

                    Spacer()

                    Picker("更新通道", selection: Binding(
                        get: { coordinator.preferences.channel },
                        set: { coordinator.setChannel($0) }
                    )) {
                        ForEach(UpdateChannel.allCases) { ch in
                            Text(ch.displayName).tag(ch)
                        }
                    }
                    .frame(width: 220)
                }
            }
            .padding(6)
        }
    }

    private static func shortDate(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        return fmt.string(from: date)
    }
}
