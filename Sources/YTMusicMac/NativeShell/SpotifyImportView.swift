import SwiftUI

/// The Spotify import sheet.
///
/// It opens by explaining why there is no "Connect to Spotify" button: the Web
/// API only hands over playlists you created, and the quota mode that would lift
/// that needs a registered business with 250k monthly users. Spotify's own data
/// export has no such limit, so that is the only route offered — saying so
/// plainly is better than a connect button that half-works.
struct SpotifyImportView: View {
    @ObservedObject var vm: NativeShellViewModel
    @ObservedObject private var prefs = Preferences.shared
    @ObservedObject var importer: SpotifyImporter

    private let privacyURL = URL(string: "https://www.spotify.com/account/privacy/")!

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().background(Color.white.opacity(0.08))
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider().background(Color.white.opacity(0.08))
            footer
        }
        .frame(width: 540, height: 560)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(red: 0.10, green: 0.10, blue: 0.12)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Color.white.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.6), radius: 40, y: 16)
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(prefs.theme.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("spotify.title"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                Text(L10n.t("spotify.subtitle"))
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
            }
            Spacer()
            Button(action: { vm.hideSpotifyImport() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.5))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch importer.stage {
        case .idle:
            instructions
        case .picking:
            picker
        case .importing(let playlist, let done, let total):
            VStack(spacing: 10) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .frame(width: 260)
                Text(playlist)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                Text("\(done) / \(total)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .finished(let report):
            reportView(report)
        }
    }

    /// Why the export, and the three steps to get one.
    private var instructions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.t("spotify.why.title"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                Text(L10n.t("spotify.why.body"))
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)

                Divider().background(Color.white.opacity(0.08))

                Text(L10n.t("spotify.steps.title"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                step(1, L10n.t("spotify.step1"))
                step(2, L10n.t("spotify.step2"))
                step(3, L10n.t("spotify.step3"))

                Link(destination: privacyURL) {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 11))
                        Text(L10n.t("spotify.openPrivacyPage"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundColor(prefs.theme.accentColor)
                }

                if let error = importer.error {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(18)
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(number)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(.white.opacity(0.6))
                .frame(width: 16, height: 16)
                .background(Circle().fill(Color.white.opacity(0.09)))
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var picker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(importer.playlists) { playlist in
                    playlistRow(playlist)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func playlistRow(_ playlist: SpotifyExportPlaylist) -> some View {
        let isOn = importer.selected.contains(playlist.id)
        return Button(action: { importer.toggle(playlist) }) {
            HStack(spacing: 10) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13))
                    .foregroundColor(isOn ? prefs.theme.accentColor : .white.opacity(0.35))
                VStack(alignment: .leading, spacing: 1) {
                    Text(playlist.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(L10n.plural("spotify.trackCount", playlist.tracks.count))
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.45))
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func reportView(_ report: SpotifyImporter.Report) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.t("spotify.done", report.matched, report.total))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)

                ForEach(report.entries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(entry.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white)
                            Spacer()
                            Text("\(entry.matched)/\(entry.total)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(entry.matched == entry.total
                                                 ? .green.opacity(0.8) : .orange.opacity(0.9))
                        }
                        // The whole point of the report: name what was lost.
                        ForEach(entry.missed, id: \.self) { miss in
                            Text("· \(miss)")
                                .font(.system(size: 10))
                                .foregroundColor(.white.opacity(0.45))
                                .lineLimit(1)
                        }
                    }
                }

                if !report.missed.isEmpty {
                    Button(action: { copyMisses(report) }) {
                        Label(L10n.t("spotify.copyMissed"), systemImage: "doc.on.doc")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(prefs.theme.accentColor)
                }
            }
            .padding(18)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            if case .picking = importer.stage {
                Button(L10n.t("spotify.selectAll")) { importer.toggleAll() }
                    .buttonStyle(.plain)
                    .foregroundColor(.white.opacity(0.6))
                    .font(.system(size: 11))
            }
            Spacer()
            switch importer.stage {
            case .idle:
                primary(L10n.t("spotify.export.choose")) { importer.chooseFiles() }
            case .picking:
                Text(L10n.plural("spotify.trackCount", importer.selectedTrackCount))
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.45))
                primary(L10n.t("spotify.startImport")) { importer.startImport() }
                    .disabled(importer.selected.isEmpty)
            case .importing:
                Button(L10n.t("common.cancel")) { importer.cancel() }
                    .buttonStyle(.plain).foregroundColor(.white.opacity(0.7))
            case .finished:
                primary(L10n.t("common.ok")) { vm.hideSpotifyImport() }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func primary(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 16).padding(.vertical, 7)
                .background(Capsule().fill(prefs.theme.accentColor))
        }
        .buttonStyle(.plain)
    }

    private func copyMisses(_ report: SpotifyImporter.Report) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report.missed.joined(separator: "\n"), forType: .string)
    }
}
