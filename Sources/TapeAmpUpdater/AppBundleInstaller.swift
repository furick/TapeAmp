import Foundation
import Darwin

public enum InstallLaunchOutcome: Equatable, Sendable {
    case launched
    case cancelledByUser
}

public struct AppBundleInstaller: Sendable {
    public init() {}

    /// Inspects whether the running binary can be atomically replaced in place.
    public static func inspectInstallCapability(
        bundleURL: URL,
        fileManager: FileManager = .default
    ) -> UpdateInstallCapability {
        let standardized = bundleURL.standardizedFileURL
        guard standardized.pathExtension.lowercased() == "app" else {
            return .unbundledExecutable(executableURL: standardized)
        }

        if standardized.path.contains("/AppTranslocation/") || isOnReadOnlyVolume(standardized) {
            return .translocated(appURL: standardized)
        }

        let parentDir = standardized.deletingLastPathComponent()
        if fileManager.isWritableFile(atPath: standardized.path)
            && fileManager.isWritableFile(atPath: parentDir.path) {
            return .directSwap(appURL: standardized)
        }

        return .requiresAdminAuthorization(appURL: standardized)
    }

    public static func isOnReadOnlyVolume(_ url: URL) -> Bool {
        var fs = statfs()
        let path = url.path
        if statfs(path, &fs) == 0 {
            return (fs.f_flags & UInt32(MNT_RDONLY)) != 0
        }
        return false
    }

    /// Generates a self-contained POSIX `/bin/sh` atomic swap script accepting positional args:
    /// `$1` = old PID, `$2` = target `.app`, `$3` = staged `.app`, `$4` = staging root to clean up.
    public static func makeSwapScriptContents() -> String {
        """
        #!/bin/sh
        set -eu

        OLD_PID="$1"
        TARGET_APP="$2"
        STAGED_APP="$3"
        STAGING_ROOT="$4"
        SCRIPT_PATH="$0"

        # 1. Wait up to 15s for the current TapeAmp process to flush state and exit.
        ATTEMPTS=0
        while [ "$ATTEMPTS" -lt 150 ]; do
            if ! kill -0 "$OLD_PID" 2>/dev/null; then
                break
            fi
            sleep 0.1
            ATTEMPTS=$((ATTEMPTS + 1))
        done

        if [ ! -d "$STAGED_APP" ]; then
            rm -f "$SCRIPT_PATH" 2>/dev/null || true
            exit 1
        fi

        TARGET_DIR="$(dirname "$TARGET_APP")"
        BASE_NAME="$(basename "$TARGET_APP")"
        TEMP_NEW="${TARGET_DIR}/.${BASE_NAME}.tapeamp-new.$$"
        BACKUP_APP="${TARGET_DIR}/.${BASE_NAME}.tapeamp-backup.$$"

        rm -rf "$TEMP_NEW" "$BACKUP_APP"

        # 2. Copy staged app into the same directory so final swaps are same-volume atomic renames.
        if ! /usr/bin/ditto "$STAGED_APP" "$TEMP_NEW"; then
            rm -rf "$TEMP_NEW"
            rm -f "$SCRIPT_PATH" 2>/dev/null || true
            exit 1
        fi

        # 3. Strip quarantine xattr on the SHA-256 verified bundle for clean ad-hoc relaunch.
        /usr/bin/xattr -dr com.apple.quarantine "$TEMP_NEW" 2>/dev/null || true

        # 4. Atomic swap with rollback if moving the new bundle into place fails.
        if [ -e "$TARGET_APP" ]; then
            if ! /bin/mv "$TARGET_APP" "$BACKUP_APP"; then
                rm -rf "$TEMP_NEW"
                rm -f "$SCRIPT_PATH" 2>/dev/null || true
                exit 1
            fi
        fi

        if /bin/mv "$TEMP_NEW" "$TARGET_APP"; then
            rm -rf "$BACKUP_APP" 2>/dev/null || true
        else
            if [ -e "$BACKUP_APP" ]; then
                /bin/mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
            fi
            rm -rf "$TEMP_NEW" 2>/dev/null || true
            rm -f "$SCRIPT_PATH" 2>/dev/null || true
            exit 1
        fi

        # 5. Clean staging root & temporary script.
        if [ -n "$STAGING_ROOT" ] && [ -d "$STAGING_ROOT" ]; then
            rm -rf "$STAGING_ROOT" 2>/dev/null || true
        fi

        # 6. Relaunch updated application (can be skipped in automated dry-run tests).
        if [ "${TAPEAMP_SKIP_RELAUNCH:-0}" != "1" ]; then
            /usr/bin/open -n "$TARGET_APP" >/dev/null 2>&1 || true
        fi

        rm -f "$SCRIPT_PATH" 2>/dev/null || true
        exit 0
        """
    }

    /// Writes the swap script and launches it either directly or via macOS administrator authorization.
    public func scheduleSwapAndRelaunch(
        stagedAppURL: URL,
        stagingRootURL: URL,
        capability: UpdateInstallCapability,
        currentPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        skipRelaunch: Bool = false
    ) throws -> InstallLaunchOutcome {
        let scriptParent = stagingRootURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: scriptParent, withIntermediateDirectories: true)
        let scriptURL = scriptParent.appendingPathComponent("apply_update_\(UUID().uuidString.prefix(8)).sh")

        let scriptData = Data(Self.makeSwapScriptContents().utf8)
        try scriptData.write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        switch capability {
        case .directSwap(let targetAppURL):
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = [
                "-c",
                "(\"$1\" \"$2\" \"$3\" \"$4\" \"$5\" >/dev/null 2>&1 </dev/null &)",
                "--",
                scriptURL.path,
                String(currentPID),
                targetAppURL.path,
                stagedAppURL.path,
                stagingRootURL.path
            ]
            if skipRelaunch {
                var env = ProcessInfo.processInfo.environment
                env["TAPEAMP_SKIP_RELAUNCH"] = "1"
                proc.environment = env
            }
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else {
                try? FileManager.default.removeItem(at: scriptURL)
                throw UpdateError.installFailed("无法启动更新替换脚本（退出码 \(proc.terminationStatus)）")
            }
            return .launched

        case .requiresAdminAuthorization(let targetAppURL):
            let skipEnv = skipRelaunch ? "TAPEAMP_SKIP_RELAUNCH=1 " : ""
            let shellCmd = "\(skipEnv)\(Self.shellSingleQuote(scriptURL.path)) \(Self.shellSingleQuote(String(currentPID))) \(Self.shellSingleQuote(targetAppURL.path)) \(Self.shellSingleQuote(stagedAppURL.path)) \(Self.shellSingleQuote(stagingRootURL.path)) >/dev/null 2>&1 </dev/null &"
            let appleScript = "do shell script \"\(Self.appleScriptStringEscape(shellCmd))\" with administrator privileges"

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", appleScript]
            let errPipe = Pipe()
            proc.standardError = errPipe
            proc.standardOutput = Pipe()
            try proc.run()
            proc.waitUntilExit()

            if proc.terminationStatus == 0 {
                return .launched
            }

            try? FileManager.default.removeItem(at: scriptURL)
            let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if errStr.contains("-128") || errStr.localizedCaseInsensitiveContains("canceled") || errStr.localizedCaseInsensitiveContains("cancelled") {
                return .cancelledByUser
            }
            let detail = errStr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw UpdateError.installFailed(detail.isEmpty ? "管理员授权失败" : detail)

        case .translocated:
            try? FileManager.default.removeItem(at: scriptURL)
            throw UpdateError.installFailed("当前处于系统隔离或只读卷中运行，请先将 TapeAmp 拖入「应用程序」文件夹，或在 Finder 中手动解压安装包。")

        case .unbundledExecutable:
            try? FileManager.default.removeItem(at: scriptURL)
            throw UpdateError.installFailed("当前为命令行开发运行模式，请在 Finder 中打开下载的安装包。")
        }
    }

    public static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func appleScriptStringEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
