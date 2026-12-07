#if os(iOS)
import DoceryKit
import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A single-customer workspace. Hosts own the client and its credential provider.
@MainActor
public struct DocumentsView: View {
    private let client: DocumentClient
    private let pickerDirectory: URL?
    private let logo: Image?
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .largeTitle) private var logoSize: CGFloat = 52
    @State private var uploads: [Upload] = []
    @State private var documents: [Document] = []
    @State private var next: Int?
    @State private var revision = UUID()
    @State private var loaded = false
    @State private var loading = false
    @State private var picking = false
    @State private var staging = false
    @State private var preview: URL?
    @State private var opening: DocumentID?
    @State private var editing: Document?
    @State private var deleting: Document?
    @State private var name = ""
    @State private var message: String?

    public init(client: DocumentClient, pickerDirectory: URL? = nil) {
        self.init(client: client, pickerDirectory: pickerDirectory, logo: nil)
    }

    public init(client: DocumentClient, pickerDirectory: URL? = nil, logo: Image?) {
        self.client = client
        self.pickerDirectory = pickerDirectory
        self.logo = logo
    }

    private let metallicGold = Color(red: 212/255, green: 160/255, blue: 23/255)
    private let brightGold = Color(red: 1, green: 215/255, blue: 0)
    private let chromeSilver = Color(white: 229/255)
    private var workspaceBackground: Color { scheme == .dark ? .black : chromeSilver }

    private var active: [Upload] {
        uploads.filter { if case .submitted = $0.state { return false }; return true }
    }

    public var body: some View {
        NavigationStack {
            List {
                if let message {
                    Section {
                        Label(message, systemImage: "exclamationmark.circle")
                            .listRowBackground(Color.clear)
                        if loaded {
                            Button("Dismiss message") { self.message = nil }
                                .listRowBackground(Color.clear)
                        } else {
                            Button("Try again") { Task { await load() } }
                                .disabled(loading)
                                .listRowBackground(Color.clear)
                        }
                    }
                }
                if !active.isEmpty {
                    Section("Active uploads") {
                        ForEach(active) { upload in
                            uploadRow(upload).listRowBackground(Color.clear)
                        }
                    }
                }
                if !loaded && loading {
                    ProgressView("Loading documents")
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else if loaded && documents.isEmpty && active.isEmpty {
                    ContentUnavailableView {
                        Label("No documents yet", systemImage: "doc.badge.plus")
                    } description: {
                        Text("Tap Upload document below to add your first PDF, JPEG, or PNG.")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else if !documents.isEmpty {
                    Section("Submitted documents") {
                        ForEach(documents) { doc in
                            documentRow(doc).listRowBackground(Color.clear)
                        }
                        if let next {
                            Button("Load more documents") { Task { await load(after: next) } }
                                .disabled(loading)
                                .listRowBackground(Color.clear)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(workspaceBackground)
            .tint(scheme == .dark ? brightGold : .black)
            .refreshable { await load() }
            .safeAreaInset(edge: .top, spacing: 0) {
                brandHeader
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                uploadButton
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(workspaceBackground)
            }
            .toolbar(.hidden, for: .navigationBar)
            .task {
                let stream = await client.changes()
                for await values in stream { uploads = values }
            }
            .task { await load() }
            .sheet(isPresented: $picking) {
                FilePicker(directory: pickerDirectory) { result in
                    picking = false
                    guard let url = result else { return }
                    staging = true
                    Task {
                        defer { staging = false }
                        do { _ = try await client.stage(url) }
                        catch { report(error) }
                    }
                }
            }
            .quickLookPreview($preview)
            .onChange(of: preview) { old, new in
                if let old, old != new { Task { try? await client.releasePreview(old) } }
            }
            .alert("Rename document", isPresented: presented($editing), presenting: editing) { doc in
                TextField("Document name", text: $name)
                Button("Save") {
                    Task {
                        do { _ = try await client.rename(doc.id, to: name); await load() }
                        catch { report(error) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete this document?", isPresented: presented($deleting),
                                titleVisibility: .visible, presenting: deleting) { doc in
                Button("Delete document", role: .destructive) {
                    Task {
                        do { try await client.delete(doc.id); await load() }
                        catch { report(error) }
                    }
                }
            } message: { doc in Text("“\(doc.name)” will be removed from your documents.") }
        }
    }

    private var uploadButton: some View {
        Button {
            picking = true
        } label: {
            Label(staging ? "Preparing file…" : "Upload document", systemImage: "doc.badge.plus")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .padding(.vertical, 4)
                .foregroundStyle(.black)
                .background(metallicGold, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(staging)
        .opacity(staging ? 0.65 : 1)
    }

    private var brandHeader: some View {
        HStack(spacing: 12) {
            (logo ?? Image(systemName: "doc.on.doc"))
                .resizable()
                .scaledToFit()
                .frame(width: min(logoSize, 80), height: min(logoSize, 80))
                .accessibilityHidden(true)
            Text("Docery")
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { Task { await load() } } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Refresh documents")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(workspaceBackground)
    }

    private func presented(_ value: Binding<Document?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private func uploadRow(_ upload: Upload) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(upload.draft.name).font(.headline)
            Text(size(upload.draft.size)).font(.subheadline)
            switch upload.state {
            case .pending:
                Label("Pending", systemImage: "clock")
                actions(upload, title: "Submit")
            case .uploading(let sent, let total):
                ProgressView(value: Double(sent), total: Double(max(1, total)))
                Text(sent == total ? "Waiting for acknowledgement" : "Uploading · \(size(sent)) of \(size(total))")
                Button("Cancel transfer") { Task { await client.cancel(upload.id) } }
                    .frame(minHeight: 44)
            case .failed(let problem):
                Label("Failed", systemImage: "exclamationmark.circle")
                Text(problem.localizedDescription)
                actions(upload, title: "Retry")
            case .submitted:
                Label("Submitted", systemImage: "checkmark.circle")
            }
        }
        .padding(.vertical, 6).buttonStyle(.borderless)
    }

    private func actions(_ upload: Upload, title: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { actionButtons(upload, title: title) }
            VStack(alignment: .leading) { actionButtons(upload, title: title) }
        }
    }

    @ViewBuilder private func actionButtons(_ upload: Upload, title: String) -> some View {
        Button(title) {
            Task {
                do { _ = try await client.submit(upload.id); await load() }
                catch { if error as? DocumentError == .busy { report(error) } }
            }
        }.frame(minWidth: 60, minHeight: 44)
        Button("Discard draft", role: .destructive) {
            Task { do { try await client.discard(upload.id) } catch { report(error) } }
        }.frame(minHeight: 44)
    }

    private func documentRow(_ doc: Document) -> some View {
        HStack {
            Button {
                opening = doc.id
                Task {
                    defer { opening = nil }
                    do { preview = try await client.download(doc) }
                    catch { report(error) }
                }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(doc.name).font(.headline)
                    Label(opening == doc.id ? "Downloading…" : "Submitted · \(size(doc.size))",
                          systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            }
            .disabled(opening != nil).accessibilityLabel("Preview \(doc.name)")
            .accessibilityValue("Submitted, \(size(doc.size))")
            Menu {
                Button("Rename") { name = doc.name; editing = doc }
                Button("Delete", role: .destructive) { deleting = doc }
            } label: {
                Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("Manage \(doc.name)")
        }.buttonStyle(.borderless)
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func load(after: Int? = nil) async {
        let token = UUID()
        revision = token
        loading = true
        defer { if revision == token { loading = false } }
        do {
            let page = try await client.list(after: after)
            guard token == revision else { return }
            documents = after == nil ? page.items : documents + page.items
            next = page.next
            loaded = true
            message = nil
        } catch { if revision == token { report(error) } }
    }

    private func report(_ error: Error) { message = error.localizedDescription }
}

private struct FilePicker: UIViewControllerRepresentable {
    let directory: URL?
    let finish: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf, .jpeg, .png], asCopy: true)
        picker.directoryURL = directory
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    @MainActor final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finish: (URL?) -> Void
        init(_ finish: @escaping (URL?) -> Void) { self.finish = finish }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }
    }
}
#endif
