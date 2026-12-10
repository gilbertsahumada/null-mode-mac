import SwiftUI
import AppKit
import UniformTypeIdentifiers
import NullModeCore

/// "Apps" pane, built like "Sitios": installed apps in three columns of
/// 36-pt rows with switches, a filter field, and a button to pick an app
/// that lives somewhere else. Finder, Null Mode and system apps are never
/// listed (see `AppBlockPolicy`).
struct AppsPane: View {
    @EnvironmentObject var viewModel: BlockViewModel
    @State private var query = ""

    private var filtered: [BlockedApp] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return viewModel.installedApps }
        return viewModel.installedApps.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.bundleID.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PaneTitle("Apps") {
                    MetaLabel("xmark.app", "Se cierran al abrirse", color: Theme.textTertiary)
                        .help("Durante la sesión, las apps elegidas se cierran al instante, también las que ya estén abiertas.")
                    if viewModel.isBlocking {
                        MetaLabel("clock", "Cambios para la próxima sesión", color: Theme.textTertiary)
                    }
                }

                toolbar

                if let err = viewModel.appPickError {
                    Text(err)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.danger)
                }

                if viewModel.isScanningApps && viewModel.installedApps.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Buscando apps…")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                    }
                } else if filtered.isEmpty {
                    Text(query.isEmpty ? "No se encontraron apps." : "Ninguna app coincide.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(filtered) { app in
                            appRow(app)
                        }
                    }
                }

                MetaLabel("lock.shield", "Finder, Null Mode y las apps del sistema no se pueden bloquear.",
                          color: Theme.textTertiary)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { viewModel.loadInstalledAppsIfNeeded() }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                TextField("", text: $query,
                          prompt: Text("Buscar app").foregroundColor(Theme.textTertiary))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(Theme.foreground)
                    .tint(Theme.silver)
                    .accessibilityLabel(Text("Buscar app"))
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(Theme.surface))
            .overlay(Capsule().stroke(Theme.borderStrong))

            Button("Elegir otra…") { pickApp() }
                .buttonStyle(TitaniumButtonStyle(height: 30))
                .fixedSize()
                .help("Elige una app que no esté en la lista")
        }
        .frame(maxWidth: 460)
    }

    private func appRow(_ app: BlockedApp) -> some View {
        let binding = Binding<Bool>(
            get: { viewModel.isAppSelected(app) },
            set: { viewModel.setApp(app, selected: $0); viewModel.appPickError = nil }
        )
        return Toggle(isOn: binding) {
            HStack(spacing: 10) {
                IconSlot {
                    Image(nsImage: AppIconCache.icon(for: app.path))
                        .resizable()
                        .frame(width: 22, height: 22)
                }
                Text(app.name)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .toggleStyle(MetalToggleStyle())
        .accessibilityLabel(Text("Bloquear \(app.name)"))
        .help(app.bundleID)
        .padding(.leading, 5)
        .padding(.trailing, 10)
        .frame(height: 36)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.containerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.containerRadius, style: .continuous).stroke(Theme.border))
    }

    private func pickApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Bloquear"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            viewModel.addApp(at: url)
        }
    }
}

/// App pill for the active session view: small icon and name.
struct AppPill: View {
    let app: BlockedApp

    var body: some View {
        HStack(spacing: 5) {
            Image(nsImage: AppIconCache.icon(for: app.path))
                .resizable()
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
            Text(app.name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.foreground)
                .lineLimit(1)
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(height: 24)
        .background(Capsule().fill(Theme.silver.opacity(0.08)))
        .overlay(Capsule().stroke(Theme.silver.opacity(0.4)))
    }
}
