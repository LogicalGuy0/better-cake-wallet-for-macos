import Cocoa
import FlutterMacOS
import IOKit.pwr_mgt
import ScreenCaptureKit
import ServiceManagement
import Vision

@main
class AppDelegate: FlutterAppDelegate, NSWindowDelegate {
    private var trayController: TrayPopoverController?
    private var ledgerUsbHandler: MacosLedgerUsbHandler?
    private var utilsChannel: FlutterMethodChannel?

    override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            trayController?.showTray()
        }
        return true
    }

    override func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        mainFlutterWindow?.delegate = self

        guard let mainWin = mainFlutterWindow,
              let controller = mainWin.contentViewController as? FlutterViewController else {
            return
        }

        let usb = MacosLedgerUsbHandler()
        usb.register(binaryMessenger: controller.engine.binaryMessenger)
        self.ledgerUsbHandler = usb

        // Prevent MissingPluginException from flutter_daemon on macOS
        let daemonChannel = FlutterMethodChannel(
            name: "flutter_daemon",
            binaryMessenger: controller.engine.binaryMessenger
        )
        daemonChannel.setMethodCallHandler { call, result in
            switch call.method {
            case "getBackgroundSyncStatus", "isBatteryOptimizationDisabled",
                 "getNetworkType", "getBatteryNotLow", "getRequiresCharging", "getDeviceIdle":
                result(true)
            default:
                result("ok")
            }
        }

        let channel = FlutterMethodChannel(
            name: "com.cake_wallet/native_utils",
            binaryMessenger: controller.engine.binaryMessenger)
        self.utilsChannel = channel

        MainActor.assumeIsolated {
            let tray = TrayPopoverController()
            tray.onVisibilityChanged = { [weak self] visible in
                self?.utilsChannel?.invokeMethod(visible ? "windowShown" : "windowHidden", arguments: nil)
            }
            tray.onOpenSettings = { [weak self] in
                self?.utilsChannel?.invokeMethod("trayAction", arguments: ["action": "settings"])
            }
            tray.onLock = { [weak self] in
                self?.utilsChannel?.invokeMethod("trayAction", arguments: ["action": "lock"])
            }
            tray.onRequestQuitApp = {
                NSApp.terminate(nil)
            }
            tray.setup(mainWindow: mainWin)
            self.trayController = tray

            let isLaunchedAtLogin: Bool = {
                guard let event = NSAppleEventManager.shared().currentAppleEvent,
                      event.eventID == kAEOpenApplication else {
                    return false
                }
                let desc = event.paramDescriptor(forKeyword: keyAEPropData)
                return desc?.enumCodeValue == keyAELaunchedAsLogInItem
            }()

            if !isLaunchedAtLogin {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    tray.showTray()
                }
            }
        }

        channel.setMethodCallHandler({ [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
            switch call.method {
            case "sec_random":
                guard let args = call.arguments as? Dictionary<String, Any>,
                      let count = args["count"] as? Int else {
                    result(nil)
                    return
                }
                result(secRandom(count: count))

            case "setMinWindowSize":
                // Pure tray app keeps fixed 390x650 popover size
                result(true)

            case "isWindowVisible":
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        result(self?.trayController?.isTrayVisible ?? false)
                    }
                }

            case "setSuppressAutoHide":
                let args = call.arguments as? [String: Any]
                let suppress = args?["suppress"] as? Bool ?? false
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.trayController?.suppressAutoHide = suppress
                    }
                    result(true)
                }

            case "refocusTrayIfVisible":
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.trayController?.refocusIfVisible()
                    }
                    result(true)
                }

            case "getLaunchAtLogin":
                if #available(macOS 13.0, *) {
                    let status = SMAppService.mainApp.status
                    result(status == .enabled)
                } else {
                    result(false)
                }

            case "setLaunchAtLogin":
                let args = call.arguments as? [String: Any]
                let enabled = args?["enabled"] as? Bool ?? false
                if #available(macOS 13.0, *) {
                    do {
                        if enabled {
                            if SMAppService.mainApp.status != .enabled {
                                try SMAppService.mainApp.register()
                            }
                        } else {
                            if SMAppService.mainApp.status == .enabled {
                                try SMAppService.mainApp.unregister()
                            }
                        }
                        result(SMAppService.mainApp.status == .enabled || !enabled)
                    } catch {
                        NSLog("SMAppService setLaunchAtLogin(\(enabled)) error: \(error)")
                        result(false)
                    }
                } else {
                    result(false)
                }

            case "setHideToTrayEnabled":
                result(true)

            case "setBackgroundSyncEnabled":
                result(true)

            case "scanScreenQR":
                Task { @MainActor in
                    self?.trayController?.suppressAutoHide = true
                    let scanResult = await scanQRCodeFromDisplays()
                    self?.trayController?.suppressAutoHide = false
                    result(scanResult)
                }

            case "saveFile":
                let args = call.arguments as? [String: Any]
                let panel = NSSavePanel()
                panel.message = args?["dialogTitle"] as? String ?? ""
                panel.nameFieldStringValue = args?["fileName"] as? String ?? ""
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.trayController?.suppressAutoHide = true
                        showFilePanel(panel, on: self?.mainFlutterWindow) { path in
                            self?.trayController?.suppressAutoHide = false
                            result(path)
                        }
                    }
                }

            case "pickFile":
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.trayController?.suppressAutoHide = true
                        showFilePanel(NSOpenPanel(), on: self?.mainFlutterWindow) { path in
                            self?.trayController?.suppressAutoHide = false
                            result(path)
                        }
                    }
                }

            default:
                result(FlutterMethodNotImplemented)
            }
        })
    }

    func windowDidResignKey(_ notification: Notification) {
        MainActor.assumeIsolated {
            trayController?.handleWindowResignKey()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        MainActor.assumeIsolated {
            trayController?.hideTray()
        }
        return false
    }
}

@MainActor
private func scanQRCodeFromDisplays() async -> [String: Any] {
    if #available(macOS 14.0, *) {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let ownBundleID = Bundle.main.bundleIdentifier
            let excludedApps = content.applications.filter { app in
                ownBundleID != nil && app.bundleIdentifier == ownBundleID
            }

            var detectedPayloads: [String] = []
            for display in content.displays {
                let filter = SCContentFilter(
                    display: display,
                    excludingApplications: excludedApps,
                    exceptingWindows: []
                )
                let config = SCStreamConfiguration()
                config.width = display.width * 2
                config.height = display.height * 2
                config.scalesToFit = false
                config.showsCursor = false

                if let image = try? await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                ) {
                    let found = await Task.detached(priority: .userInitiated) {
                        detectQRCodes(in: image)
                    }.value
                    detectedPayloads.append(contentsOf: found)
                }
            }

            if let best = pickBestQRPayload(detectedPayloads) {
                return ["ok": true, "code": best]
            }
            return ["ok": false, "reason": "not_found"]
        } catch {
            let nsErr = error as NSError
            if nsErr.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain" && nsErr.code == -3801 {
                return ["ok": false, "reason": "permission_denied"]
            }
            if !CGPreflightScreenCaptureAccess() {
                CGRequestScreenCaptureAccess()
                return ["ok": false, "reason": "permission_denied"]
            }
            return ["ok": false, "reason": "not_found"]
        }
    } else {
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            return ["ok": false, "reason": "permission_denied"]
        }
        var detectedPayloads: [String] = []
        for screen in NSScreen.screens {
            if let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                let displayID = CGDirectDisplayID(screenNumber.uint32Value)
                if let image = CGDisplayCreateImage(displayID) {
                    detectedPayloads.append(contentsOf: detectQRCodes(in: image))
                }
            }
        }
        if let best = pickBestQRPayload(detectedPayloads) {
            return ["ok": true, "code": best]
        }
        return ["ok": false, "reason": "not_found"]
    }
}

private func detectQRCodes(in cgImage: CGImage) -> [String] {
    let request = VNDetectBarcodesRequest()
    request.symbologies = [.qr]
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    do {
        try handler.perform([request])
    } catch {
        return []
    }
    guard let results = request.results else { return [] }
    return results.compactMap { $0.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
}

private func pickBestQRPayload(_ payloads: [String]) -> String? {
    guard !payloads.isEmpty else { return nil }
    if let moneroMatch = payloads.first(where: { p in
        let lower = p.lowercased()
        return lower.hasPrefix("monero:") ||
            lower.hasPrefix("ur:") ||
            ((p.hasPrefix("4") || p.hasPrefix("8")) && p.count >= 95 && p.count <= 106)
    }) {
        return moneroMatch
    }
    return payloads.first
}

@MainActor
private func showFilePanel(_ panel: NSSavePanel, on window: NSWindow?, completion: @escaping (String?) -> Void) {
    let complete = { (response: NSApplication.ModalResponse) in
        completion(response == .OK ? panel.url?.path : nil)
    }
    if let window = window {
        panel.beginSheetModal(for: window, completionHandler: complete)
    } else {
        complete(panel.runModal())
    }
}
