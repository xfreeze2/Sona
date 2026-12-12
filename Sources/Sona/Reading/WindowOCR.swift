import CoreGraphics
import Foundation
import ScreenCaptureKit
import SonaCore
import Vision

enum WindowOCR {
    static func blocks(in focus: ReadingFocus) async throws -> [ReadingBlock] {
        guard CGPreflightScreenCaptureAccess(), ReadingFocus.current(focus.app) == focus,
              let id = frontWindow(focus), let image = try await capture(id, focus: focus),
              !Task.isCancelled, frontWindow(focus) == id,
              ReadingFocus.current(focus.app) == focus else { return [] }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.minimumTextHeight = Float(min(0.03, 7 / focus.frame.height))
        if #available(macOS 13, *) {
            request.automaticallyDetectsLanguage = true
        } else {
            request.recognitionLanguages = try request.supportedRecognitionLanguages()
        }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let window = focus.frame
        return (request.results ?? []).prefix(200).compactMap { observation in
            let box = observation.boundingBox
            let frame = CGRect(x: window.minX + box.minX * window.width,
                               y: window.minY + (1 - box.maxY) * window.height,
                               width: box.width * window.width, height: box.height * window.height)
            guard ReadingBody.includes(frame, in: window, surface: focus.surface, primary: false),
                  let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.75
            else { return nil }
            return ReadingBlock(candidate.string, frame: frame, isOCRLine: true)
        }
    }

    // Public AX has no window-ID accessor. Match the first normal, on-screen
    // window of the same PID in front-to-back order, or abstain on a mismatch.
    private static func frontWindow(_ focus: ReadingFocus) -> CGWindowID? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]],
              let item = list.first(where: {
                  $0[kCGWindowOwnerPID as String] as? Int32 == focus.app.pid
                      && $0[kCGWindowLayer as String] as? Int == 0
              }),
              let bounds = item[kCGWindowBounds as String] as? [String: Any],
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
              frame.integral == focus.frame.integral,
              let id = item[kCGWindowNumber as String] as? CGWindowID, id != kCGNullWindowID
        else { return nil }
        return id
    }

    private static func capture(_ id: CGWindowID, focus: ReadingFocus) async throws -> CGImage? {
        if #unavailable(macOS 14) {
            return CGWindowListCreateImage(.null, .optionIncludingWindow, id,
                                           [.boundsIgnoreFraming, .nominalResolution])
        } else {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let window = content.windows.first(where: { $0.windowID == id }),
                  window.owningApplication?.processID == focus.app.pid, window.isOnScreen,
                  window.frame.integral == focus.frame.integral,
                  !Task.isCancelled, CGPreflightScreenCaptureAccess(),
                  ReadingFocus.current(focus.app) == focus, frontWindow(focus) == id else { return nil }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            let size = window.frame.size
            let scale = min(CGFloat(filter.pointPixelScale), 3_200 / max(size.width, size.height))
            config.width = max(1, Int(size.width * scale))
            config.height = max(1, Int(size.height * scale))
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            config.capturesAudio = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
    }
}
