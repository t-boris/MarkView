import SwiftUI

// MARK: - Diff

extension GitView {
    /// The path of the selected row, without the group that is part of its identity.
    private var selectedPath: String {
        selectedFile.map { String($0.drop(while: { $0 != ":" }).dropFirst()) } ?? ""
    }

    var diffView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(selectedPath)
                    .uiFont(size: 9, weight: .bold).foregroundColor(palette.blue)
                Spacer()
                Button(action: { diffText = ""; selectedFile = nil }) {
                    Image(systemName: "xmark").uiFont(size: 8).foregroundColor(palette.textDim)
                }.buttonStyle(.plain)
            }.padding(.horizontal, 10).padding(.vertical, 3)

            ScrollView([.horizontal, .vertical]) {
                Text(diffText)
                    .uiFont(size: 10, design: .monospaced)
                    .foregroundColor(palette.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.bg)
        }
    }

    // MARK: - Commit

    var commitBar: some View {
        VStack(spacing: 4) {
            TextField("Commit message...", text: $commitMessage)
                .textFieldStyle(.plain)
                .uiFont(size: 11)
                .foregroundColor(palette.text)
                .padding(.horizontal, 10).padding(.top, 6)

            commitButtons(staged: git.changedFiles.filter { $0.isStaged }.count)
        }
        .background(palette.bgInput)
    }

    private func commitButtons(staged: Int) -> some View {
        let blocked = commitMessage.isEmpty || staged == 0
        return HStack(spacing: 8) {
            Button(action: { git.startCommit(message: commitMessage) }) {
                commitButtonLabel("Commit (\(staged))", icon: "checkmark.circle", color: blocked ? palette.textDim : palette.green)
            }
            .buttonStyle(.plain)
            .disabled(blocked)

            Button(action: { git.startCommit(message: commitMessage, thenPush: true) }) {
                commitButtonLabel("Commit & Push", icon: "arrow.up.circle", color: blocked ? palette.textDim : palette.blue)
            }
            .buttonStyle(.plain)
            .disabled(blocked)

            Spacer()
        }
        .padding(.horizontal, 10).padding(.bottom, 6)
    }

    private func commitButtonLabel(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).uiFont(size: 10)
            Text(title).uiFont(size: 10)
        }.foregroundColor(color)
    }
}
