import Foundation
@testable import MarkView

extension CLICompletion.Request {
    /// The request's operation and what it is about within it, as one text ("explore:<slug>"): what a scripted assistant of a
    /// test tells the calls of a feature apart by.
    var label: String {
        let id = operation?.rawValue ?? ""
        return detail.isEmpty ? id : id + ":" + detail
    }
}
