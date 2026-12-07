import DoceryKit
import DoceryUI
import SwiftUI
import UIKit

@main
struct DoceryDemo: App {
    private let setup: Result<DocumentClient, Error>
    private let files = URL.documentsDirectory

    init() {
        let fm = FileManager.default
        let files = URL.documentsDirectory
        setup = Result {
            let fixture = files.appendingPathComponent("Harbor-Survey.pdf")
            if !fm.fileExists(atPath: fixture.path),
               let bundled = Bundle.main.url(forResource: "Harbor-Survey", withExtension: "pdf") {
                try fm.copyItem(at: bundled, to: fixture)
            }
            let storage = URL.applicationSupportDirectory.appendingPathComponent("Docery/harbor")
            guard let endpoint = URL(string: "http://localhost:8765") else { throw DocumentError.invalidResponse }
            return try DocumentClient(serverURL: endpoint, storage: storage,
                                      session: URLSession(configuration: .ephemeral)) { "local-harbor-only" }
        }
    }

    var body: some Scene {
        WindowGroup {
            switch setup {
            case .success(let client):
                DocumentsView(client: client, pickerDirectory: files,
                              logo: UIImage(named: "docery-logo").map { Image(uiImage: $0) })
            case .failure(let error):
                ContentUnavailableView("Documents unavailable", systemImage: "folder.badge.questionmark",
                                       description: Text(error.localizedDescription))
            }
        }
    }
}
