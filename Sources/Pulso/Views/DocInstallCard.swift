import AppKit
import SwiftUI

/// Downloads, shows, switches and removes the Doc's model. Used in the Doc screen and in Settings.
struct DocInstallCard: View {
    var compact = false
    @State private var installer = DocInstaller.shared
    @State private var brain = TriBrain.shared
    @State private var chosen = DocModel.recommended()
    @State private var removing: DocModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if installer.isBusy {
                progress
            } else if let model = brain.installed {
                installed(model)
            } else {
                offer
            }
            if case .failed(let reason) = installer.phase {
                Label(reason, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog("Remover o \(removing?.title ?? "Doc") deste Mac?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remover", role: .destructive) { if let model = removing { Task { await installer.remove(model) } } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Libera \(Fmt.disk(removing?.downloadSize ?? 0)). Para usar de novo, é só baixar outra vez. O resto do app continua igual.")
        }
    }

    private var offer: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !compact {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 30)).foregroundStyle(Accent.overview.gradient)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Instalar o Doc").font(.title3.weight(.semibold))
                        Text("A inteligência do Doc é um arquivo que tu baixa uma vez, de graça. Depois ele responde sem internet, e nada do teu Mac é enviado.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            ForEach(DocModel.all) { model in
                Button { chosen = model } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: chosen == model ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(chosen == model ? Color.accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(model.title).font(.callout.weight(.semibold))
                                Text(Fmt.disk(model.downloadSize)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                if model == DocModel.recommended() { Pill(text: "indicado para este Mac", color: .green) }
                            }
                            Text(model.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen == model ? .isSelected : [])
            }
            HStack(spacing: 10) {
                let partial = installer.partialBytes(chosen)
                Button { installer.install(chosen) } label: {
                    Label(partial > 0 ? "Continuar o download (\(Fmt.disk(partial)) já baixados)" : "Baixar o \(chosen.title)", systemImage: "arrow.down.to.line")
                }
                .buttonStyle(.borderedProminent)
                if partial > 0 { Button("Descartar") { Task { await installer.remove(chosen) } } }
            }
            Text("Vem do Hugging Face, o site público onde os modelos são publicados. É o único momento em que o Doc usa a internet.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(installer.phase == .verifying ? "Conferindo os arquivos…" : "Baixando o \(installer.model?.title ?? "Doc")…")
                    .font(.callout.weight(.semibold))
                Spacer()
                Text(Fmt.percent(installer.fraction * 100)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            if installer.phase == .verifying { ProgressView().progressViewStyle(.linear) } else { ProgressView(value: installer.fraction) }
            HStack {
                Text(["\(Fmt.disk(installer.received)) de \(Fmt.disk(installer.model?.downloadSize ?? 0))",
                      installer.speed > 0 ? Fmt.rate(installer.speed) : nil, installer.remainingText].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Pausar") { installer.cancel() }.controlSize(.small)
            }
            Text("Pode continuar usando o app. Se fechar, o download continua de onde parou na próxima vez.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func installed(_ model: DocModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                Text("\(model.title) instalado").font(.callout.weight(.semibold))
                Text(Fmt.disk(model.downloadSize)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if DocLibrary.isManaged(model) {
                    Button("Remover…") { removing = model }.controlSize(.small)
                } else if let folder = DocLibrary.location(of: model) {
                    Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }.controlSize(.small)
                }
            }
            ForEach(DocModel.all.filter { $0 != model }) { other in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(other.title).font(.callout)
                        Text(other.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if DocLibrary.location(of: other) != nil {
                        Button("Usar este") { installer.use(other) }.controlSize(.small)
                    } else {
                        Button("Baixar (\(Fmt.disk(other.downloadSize)))") { installer.install(other) }.controlSize(.small)
                    }
                }
            }
        }
    }
}
