import Foundation
import Security

@main
enum UpdaterTrustCheck {
    static func main() {
        let team = "ABCDE12345"
        let accepted = [
            "https://github.com/heytulsiprasad/better-shot/releases/download/v0.3.7/BetterShot-0.3.7_arm64.dmg",
            "https://github.com/heytulsiprasad/better-shot/releases/download/v0.4.0/BetterShot-0.4.0_x86_64.dmg",
        ]
        for raw in accepted {
            precondition(AppUpdater.isTrustedAssetURL(URL(string: raw)!), "a genuine release asset must be trusted: \(raw)")
        }

        let rejected = [
            "http://github.com/heytulsiprasad/better-shot/releases/download/v1/x.dmg",
            "https://githubb.com/heytulsiprasad/better-shot/releases/download/v1/x.dmg",
            "https://github.com.evil.tld/heytulsiprasad/better-shot/releases/download/v1/x.dmg",
            "https://evil.example/heytulsiprasad/better-shot/releases/download/v1/x.dmg",
            "https://github.com/attacker/better-shot/releases/download/v1/x.dmg",
            "https://github.com/heytulsiprasad/other-repo/releases/download/v1/x.dmg",
            "https://github.com/heytulsiprasad/better-shot/issues/1/x.dmg",
            "file:///tmp/x.dmg",
        ]
        for raw in rejected {
            precondition(!AppUpdater.isTrustedAssetURL(URL(string: raw)!), "untrusted asset URL slipped through: \(raw)")
        }

        precondition(
            AppUpdater.signatureRejection(for: URL(fileURLWithPath: "/nonexistent/Nope.app"), team: team) != nil,
            "a missing bundle must be rejected, not installed"
        )

        let systemApp = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        if FileManager.default.fileExists(atPath: systemApp.path) {
            precondition(
                AppUpdater.signatureRejection(for: systemApp, team: team) != nil,
                "a validly signed app from another team must be rejected: the Team ID pin is what stops a swapped bundle"
            )
            precondition(
                AppUpdater.signatureRejection(for: systemApp, team: nil) != nil,
                "a build without a team of its own has nothing to compare with, so it must reject every update"
            )
            precondition(satisfies(systemApp, "anchor apple"), "plumbing check: the same API must be able to say yes, or the rejection above proves nothing")
        }

        // A real Developer ID app proves the lookup and the accepting side, where one is installed.
        precondition(AppUpdater.teamID(of: systemApp) == nil && AppUpdater.teamID(of: Bundle.main.bundleURL) == nil, "Neither has a team")
        let chrome = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        if FileManager.default.fileExists(atPath: chrome.path) {
            precondition(AppUpdater.teamID(of: chrome) == "EQHXZ8M8AV", "The signing team must be read from the app")
            precondition(AppUpdater.signatureRejection(for: chrome, team: "EQHXZ8M8AV") == nil, "The same team's app must be accepted")
        }

        print("UpdaterTrustCheck: release URLs pinned to this repo, and only this team's signature installs")
    }

    private static func satisfies(_ bundle: URL, _ requirement: String) -> Bool {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &staticCode) == errSecSuccess,
              let code = staticCode else { return false }
        var req: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &req) == errSecSuccess,
              let req else { return false }
        return SecStaticCodeCheckValidity(code, [], req) == errSecSuccess
    }
}
