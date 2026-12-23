import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

enum ScreenCaptureError: LocalizedError, Equatable, Sendable {
    case permissionDenied
    case noDisplaysAvailable
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "尚未授予屏幕录制权限。请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中允许 SoloLab。"
        case .noDisplaysAvailable:
            return "未检测到可截取的显示器画面。"
        case .captureFailed(let detail):
            return "截取屏幕画面失败：\(detail)"
        }
    }
}

protocol ScreenCaptureProviding: Sendable {
    @MainActor func preflightPermission() -> Bool
    @MainActor func requestPermission() -> Bool
    @MainActor func captureAllDisplays(excludingWindowNumbers: Set<Int>) async throws -> [CapturedDisplayFrame]
}

struct ScreenCaptureService: ScreenCaptureProviding {
    @MainActor func preflightPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @MainActor func requestPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    @MainActor func captureAllDisplays(excludingWindowNumbers: Set<Int> = []) async throws -> [CapturedDisplayFrame] {
        guard preflightPermission() else {
            throw ScreenCaptureError.permissionDenied
        }

        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            throw ScreenCaptureError.noDisplaysAvailable
        }

        let primaryScreenHeight = screens.first?.frame.height ?? 0
        let cgWindows = Self.visibleWindowRectsInCGCoordinates(excludingWindowNumbers: excludingWindowNumbers)

        let shareable: SCShareableContent
        do {
            shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }

        let excludedSCWindows = shareable.windows.filter { excludingWindowNumbers.contains(Int($0.windowID)) }
        let displaysByID = Dictionary(uniqueKeysWithValues: shareable.displays.map { ($0.displayID, $0) })

        var capturedFrames: [CapturedDisplayFrame] = []
        capturedFrames.reserveCapacity(screens.count)

        for screen in screens {
            guard let displayID = Self.displayID(for: screen),
                  let scDisplay = displaysByID[displayID] else {
                continue
            }

            let scale = max(1.0, screen.backingScaleFactor)
            let config = SCStreamConfiguration()
            config.width = max(1, Int(round(screen.frame.width * scale)))
            config.height = max(1, Int(round(screen.frame.height * scale)))
            config.scalesToFit = true
            config.showsCursor = false
            config.captureResolution = .best

            let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedSCWindows)
            let cgImage: CGImage
            do {
                cgImage = try await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                )
            } catch {
                throw ScreenCaptureError.captureFailed(error.localizedDescription)
            }

            let localWindows = Self.localWindowRects(
                for: screen.frame,
                primaryScreenHeight: primaryScreenHeight,
                cgWindowRects: cgWindows
            )

            capturedFrames.append(
                CapturedDisplayFrame(
                    displayID: displayID,
                    screenFrame: screen.frame,
                    visibleFrame: screen.visibleFrame,
                    scaleFactor: scale,
                    image: cgImage,
                    windowRects: localWindows
                )
            )
        }

        guard !capturedFrames.isEmpty else {
            throw ScreenCaptureError.noDisplaysAvailable
        }
        return capturedFrames
    }

    @MainActor static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(number.uint32Value)
    }

    static func visibleWindowRectsInCGCoordinates(excludingWindowNumbers: Set<Int>) -> [CGRect] {
        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        var rects: [CGRect] = []
        rects.reserveCapacity(rawList.count)

        for info in rawList {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else {
                continue
            }
            if let windowNumber = info[kCGWindowNumber as String] as? Int,
               excludingWindowNumbers.contains(windowNumber) {
                continue
            }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0.01 {
                continue
            }
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 32,
                  bounds.height >= 32 else {
                continue
            }
            rects.append(bounds)
        }
        return rects
    }

    /// Converts CGWindowList global top-left coordinates into display-local top-left logical coordinates.
    static func localWindowRects(
        for screenFrame: CGRect,
        primaryScreenHeight: CGFloat,
        cgWindowRects: [CGRect]
    ) -> [CGRect] {
        let screenCGOriginX = screenFrame.origin.x
        let screenCGOriginY = primaryScreenHeight - (screenFrame.origin.y + screenFrame.height)
        let localBounds = CGRect(origin: .zero, size: screenFrame.size)

        var result: [CGRect] = []
        for rect in cgWindowRects {
            let local = CGRect(
                x: rect.origin.x - screenCGOriginX,
                y: rect.origin.y - screenCGOriginY,
                width: rect.width,
                height: rect.height
            ).intersection(localBounds)
            if local.width >= 24 && local.height >= 24 {
                result.append(local)
            }
        }
        return result
    }
}
