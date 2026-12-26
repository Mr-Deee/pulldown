import AVFoundation
import Photos
import UIKit

/// Photos and file types. Joining and converting happen in the engine, with ffmpeg.
enum Media {
  struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }

  /// True when the Photos app can show this file (MP4/MOV with H.264 or HEVC).
  static func fitsPhotos(_ url: URL) -> Bool {
    UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(url.path)
  }

  /// Adds a copy to the Photos library. Returns false if the person said no, or it failed.
  static func saveToPhotos(_ url: URL) async -> Bool {
    // In the background (a shortcut running) iOS can't show the permission question.
    let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    let background = await MainActor.run { UIApplication.shared.applicationState == .background }
    let status = current == .notDetermined && !background
      ? await PHPhotoLibrary.requestAuthorization(for: .addOnly) : current
    guard status == .authorized || status == .limited else { return false }
    do {
      try await PHPhotoLibrary.shared().performChanges {
        PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
      }
      return true
    } catch {
      return false
    }
  }

  static func mime(for url: URL) -> String {
    switch url.pathExtension.lowercased() {
    case "mp4", "m4v": return "video/mp4"
    case "mov": return "video/quicktime"
    case "webm": return "video/webm"
    case "mkv": return "video/x-matroska"
    case "avi": return "video/x-msvideo"
    case "m4a": return "audio/mp4"
    case "mp3": return "audio/mpeg"
    case "opus", "ogg": return "audio/ogg"
    case "wav": return "audio/wav"
    case "flac": return "audio/flac"
    default: return "application/octet-stream"
    }
  }
}
