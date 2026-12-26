import CryptoKit
import FanCore
import Foundation
import Security

/// Only entered after an explicit speed or energy mode selection, off the main thread.
/// The system service is installed once per signed build. Viewing RPM and
/// returning to automatic never go through administrator authorization.
enum FanInstaller {
    enum Failure: LocalizedError {
        case signature, denied, installation
        var errorDescription: String? {
            switch self {
            case .signature: "请使用完整签名的糯米监视器应用"
            case .denied: "授权已取消"
            case .installation: "风扇与电源助手未就绪，请检查系统后台项目"
            }
        }
    }

    private static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func signature(_ code: SecStaticCode) throws -> String {
        var info: CFDictionary?
        guard SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, [], &info) == errSecSuccess,
              let raw = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data,
              raw.count == 20 else { throw Failure.signature }
        return hex(raw)
    }

    static func daemon(client: String, uid: uid_t) throws -> Data {
        guard FanService.requirement(hash: client) != nil, uid != 0 else { throw Failure.signature }
        let job: [String: Any] = [
            "Label": FanService.id,
            "ProgramArguments": [FanService.executable, String(uid), client],
            "AssociatedBundleIdentifiers": ["local.nuomi.OatMonitor"],
            "MachServices": [FanService.id: true],
            "KeepAlive": ["Crashed": true, "PathState": [FanService.marker: true]] as [String: Any],
            "ThrottleInterval": 2,
            "ExitTimeOut": 10,
            "ProcessType": "Adaptive"
        ]
        return try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
    }

    struct Package {
        let source: URL
        let digest: String
        let requirement: String
        let plist: Data

        func matchesInstallation() -> Bool {
            let service = URL(fileURLWithPath: FanService.executable)
            let job = URL(fileURLWithPath: FanService.plist)
            for url in [service, job] {
                var meta = stat()
                guard lstat(url.path, &meta) == 0, meta.st_uid == 0,
                      meta.st_mode & S_IFMT == S_IFREG, meta.st_mode & 0o022 == 0 else { return false }
            }
            guard (try? Data(contentsOf: job)) == plist, let installed = try? Data(contentsOf: service) else { return false }
            return hex(SHA256.hash(data: installed)) == digest
        }
    }

    static func package() throws -> Package {
        let source = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/NuomiFanService")
        var me: SecCode?
        var appCode: SecStaticCode?
        var helper: SecStaticCode?
        guard Bundle.main.bundleIdentifier == "local.nuomi.OatMonitor",
              SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCheckValidity(me, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(me, [], &appCode) == errSecSuccess, let appCode,
              SecStaticCodeCreateWithPath(source as CFURL, [], &helper) == errSecSuccess, let helper,
              let req = FanService.requirement(hash: try signature(helper)),
              let digest = Bundle.main.object(forInfoDictionaryKey: "NuomiFanSHA256") as? String,
              digest == hex(SHA256.hash(data: try Data(contentsOf: source))) else { throw Failure.signature }
        return try Package(source: source, digest: digest,
                           requirement: req, plist: daemon(client: signature(appCode), uid: getuid()))
    }

    private static let installLock = NSLock()

    static func prepare() throws -> String {
        installLock.lock()
        defer { installLock.unlock() }
        let package = try package()
        if !package.matchesInstallation() {
            try install(package)
            guard package.matchesInstallation() else { throw Failure.installation }
        }
        return package.requirement
    }

    /// Privileged code is a fixed one-time installer, not part of the XPC
    /// protocol. Stage into a root-only directory, then verify the exact
    /// signed helper bytes before installing. No password is read or stored.
    static func command(_ package: Package) -> String {
        let path = "'" + package.source.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        set -eu
        umask 077
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        label=\(FanService.id)
        dest=\(FanService.executable)
        job=\(FanService.plist)
        active=\(FanService.marker)
        test ! -e "$active"
        dir=$(/usr/bin/mktemp -d /private/var/tmp/nuomi.XXXXXXXX)
        trap '/bin/rm -f "$dir/helper" "$dir/service.plist"; /bin/rmdir "$dir"' EXIT
        /usr/bin/install -m 0555 -o root -g wheel \(path) "$dir/helper"
        actual=$(/usr/bin/openssl dgst -sha256 -r "$dir/helper" | /usr/bin/cut -d ' ' -f 1)
        test "$actual" = '\(package.digest)'
        /usr/bin/codesign --verify --strict "$dir/helper"
        /bin/echo '\(package.plist.base64EncodedString())' | /usr/bin/base64 -D > "$dir/service.plist"
        /usr/bin/plutil -lint "$dir/service.plist"
        /bin/chmod 0644 "$dir/service.plist"
        if [ ! -d /Library/PrivilegedHelperTools ]; then /bin/mkdir -m 0755 /Library/PrivilegedHelperTools; fi
        if /bin/launchctl print "system/$label" >/dev/null 2>&1; then
            /bin/launchctl bootout "system/$label"
        fi
        test ! -e "$active"
        /bin/mv -f "$dir/helper" "$dest"
        /bin/mv -f "$dir/service.plist" "$job"
        if ! /bin/launchctl bootstrap system "$job"; then
            /bin/rm -f "$job" "$dest"
            exit 1
        fi
        """
    }

    private static func install(_ package: Package) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", """
            on run argv
                do shell script (item 1 of argv) with administrator privileges with prompt "糯米监视器需要安装本地助手，用于风扇调速、异常恢复与电源模式切换。"
            end run
            """, command(package)]
        let err = Pipe()
        task.standardOutput = FileHandle.nullDevice
        task.standardError = err
        try task.run()
        let report = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw report.contains("(-128)") ? Failure.denied : Failure.installation
        }
    }
}
