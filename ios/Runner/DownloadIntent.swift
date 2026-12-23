import AppIntents
import UIKit

/// "Download with Pulldown" in the Shortcuts app, Siri and Spotlight. Put it in a shortcut with
/// "Show in Share Sheet" turned on to download straight from any app's share menu.

@available(iOS 16.0, *)
struct FormatEntity: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Format"
  static let defaultQuery = FormatQuery()

  /// "shortcut:<id>" for one of the person's shortcuts, or "video:720", "audio:0" and so on.
  let id: String
  let title: String
  let spec: Spec

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

  static func all() -> [FormatEntity] {
    Shared.shortcuts.map { FormatEntity(id: "shortcut:\($0.id)", title: $0.name, spec: $0.spec) }
      + Spec.choices.map { FormatEntity(id: "\($0.kind):\($0.height)", title: $0.label, spec: $0) }
  }
}

@available(iOS 16.0, *)
struct FormatQuery: EntityQuery {
  func entities(for identifiers: [String]) async throws -> [FormatEntity] {
    FormatEntity.all().filter { identifiers.contains($0.id) }
  }

  func suggestedEntities() async throws -> [FormatEntity] { FormatEntity.all() }
}

@available(iOS 16.0, *)
struct DownloadIntent: AppIntent {
  static let title: LocalizedStringResource = "Download with Pulldown"
  static let description = IntentDescription(
    "Downloads the video at a link. Leave the link empty to use the one you copied.")
  // yt-dlp runs inside the app, so the app has to be running for the download.
  static let openAppWhenRun = true

  @Parameter(title: "Link", description: "A link, or text with a link in it, such as from the share sheet.")
  var link: String?

  @Parameter(title: "Format", description: "One of your shortcuts, or a standard format. Empty uses your default.")
  var format: FormatEntity?

  static var parameterSummary: some ParameterSummary {
    Summary("Download \(\.$link) as \(\.$format)")
  }

  init() {}

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    guard let url = Shared.findUrl(link ?? UIPasteboard.general.string) else {
      throw Failure(link == nil ? "Copy a video link first." : "There's no link in that.")
    }
    let spec = format?.spec ?? Shared.defaultSpec ?? Spec(kind: Spec.video, height: 0)
    let added = PulldownCore.shared.enqueue(url: url, spec: spec)
    return .result(dialog: IntentDialog(stringLiteral: added ? "Downloading: \(spec.label)" : "Already downloading"))
  }

  struct Failure: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
  }
}

@available(iOS 16.0, *)
struct PulldownAppShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: DownloadIntent(),
      phrases: ["Download with \(.applicationName)", "Download the copied link with \(.applicationName)"]
    )
  }
}
