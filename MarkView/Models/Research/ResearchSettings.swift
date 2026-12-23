import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Settings of New Research: the job timeout (global) and the per-repository web search
/// opt-out (DEC-011, DEC-012).
enum ResearchSettings {
    static let defaultTimeoutMinutes = Setting.researchTimeoutMinutes.defaultValue

    static var timeoutMinutes: Int {
        let stored = Settings.standard.value(Setting.researchTimeoutMinutes)
        return stored > 0 ? stored : defaultTimeoutMinutes
    }

    static func webDisabledKey(_ root: URL) -> SettingsKey<Bool> {
        RepositoryWebPolicy.webDisabledKey(root)
    }

    static func isWebDisabled(_ root: URL) -> Bool {
        RepositoryWebPolicy.isWebDisabled(root)
    }
}
