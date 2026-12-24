import SwiftUI

/// The small capitals above a section of the inspector.
struct StudioSectionTitle: View {
    @Environment(\.palette) private var palette
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased()).uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim).padding(.top, 4)
    }
}
