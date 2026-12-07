<div align="center">

<img src="./assets/docery-logo.png" alt="DoceryKit logo" height="130">

[![CI](https://github.com/enjelhutasoit/DoceryKit/actions/workflows/verify.yml/badge.svg?branch=main)](https://github.com/enjelhutasoit/DoceryKit/actions/workflows/verify.yml)

Select, upload, manage, and reopen documents from your iPhone app.

</div>


[Simulator walkthrough (1.0.0 release asset)](https://github.com/enjelhutasoit/DoceryKit/releases/download/1.0.0/walkthrough.mp4) · [Verification](Evidence/README.md) · Independent iPhone sample with fictional documents.

## Try the demo

1. From the repository root run `python3 Server/service.py`. Open `Example/DoceryDemo.xcodeproj`, select **DoceryDemo** and an installed iOS 17+ simulator, then Run.
2. Tap **Upload document**. The app places [Harbor-Survey.pdf](Example/Fixtures/Harbor-Survey.pdf) in **Files → Browse → On My iPhone → Docery Demo** at launch. Select it, check the name and size, then tap **Submit**.
3. Reopen the app and tap the submitted row for Quick Look. Use **Manage** (•••) to rename or confirm deletion. To try recovery, stop the service after choosing the PDF, submit, restart the same service and tap **Retry**.

## Add to your app

Use the following dependency with the published release: `.package(url: "https://github.com/enjelhutasoit/DoceryKit.git", from: "1.0.0")`. Link **DoceryKit** for headless use. Optionally link **DoceryUI** and `import DoceryUI` for `DocumentsView(client:)`.

```swift
import Foundation
import DoceryKit

func submit(_ pickedFile: URL, with client: DocumentClient) async throws -> Document {
    let draft = try await client.stage(pickedFile)
    return try await client.submit(draft.id)
}
```

Create one client per customer and endpoint using `DocumentClient(serverURL:storage:credentials:)` with an app-private directory and an async bearer-token provider. The [standalone consumer](Example/Consumer/Sources/AdoptionProbe/Probe.swift) shows setup and uses only the public API.

## Stack and scope

Swift 6, iOS 17+, Foundation/URLSession, SwiftUI and Quick Look. Zero third-party packages. The actor shares two transfer slots between uploads and downloads. A third request receives a busy error. Pages default to 25 documents (maximum 100). PDF, JPEG and PNG default to 20 MiB per file.

Foreground transfers report bytes sent. A validated receipt wins a cancellation race. After cancellation, lost acknowledgement or relaunch, submit the staged copy with its original request ID. The SDK keeps drafts until acknowledgement or discard. It removes preview copies on dismissal or next client initialization. The host owns sign-out cleanup. [Service contract](Server/README.md) · [Tested environment](Evidence/README.md).
