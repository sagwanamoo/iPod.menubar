import AppKit
import CoreAudio
import Darwin
import Foundation
import Photos
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var menuController: WebViewController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSLog("iPodMenuBarApp did finish launching")
        NSApp.setActivationPolicy(.accessory)

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.isVisible = true
        if let button = statusItem.button {
            button.title = "iPod"
            button.toolTip = "iPod Menu"
        }
        statusItem.menu = makeIPodMenu()
        self.statusItem = statusItem
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        return true
    }

    private func makeIPodMenu() -> NSMenu {
        let menu = NSMenu(title: "iPod")
        menu.delegate = self
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu.items.isEmpty else { return }

        let controller = WebViewController()
        _ = controller.view
        controller.view.frame = NSRect(x: 0, y: 0, width: 250, height: 390)
        menuController = controller

        let contentItem = NSMenuItem()
        contentItem.view = controller.view
        menu.addItem(contentItem)
    }
}

@main
final class IPodMenuBarMain {
    static func main() {
        if CommandLine.arguments.contains("--print-native-state") {
            printNativeStateAndExit()
        }

        let application = NSApplication.shared
        let applicationDelegate = AppDelegate()
        application.delegate = applicationDelegate
        application.run()
        _ = applicationDelegate
    }

    private static func printNativeStateAndExit() -> Never {
        let semaphore = DispatchSemaphore(value: 0)
        var exitCode: Int32 = 0

        NativeStateProvider.collect(requestPermissions: false, includeLibraryTracks: true) { payload in
            if JSONSerialization.isValidJSONObject(payload),
               let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                FileHandle.standardOutput.write(data)
                FileHandle.standardOutput.write(Data("\n".utf8))
            } else {
                FileHandle.standardError.write(Data("Failed to encode native state.\n".utf8))
                exitCode = 1
            }
            semaphore.signal()
        }

        if semaphore.wait(timeout: .now() + 10) == .timedOut {
            FileHandle.standardError.write(Data("Timed out while collecting native state.\n".utf8))
            exitCode = 2
        }

        exit(exitCode)
    }
}

final class WebViewController: NSViewController {
    private let bridge = IPodBridge()
    private var webView: WKWebView?

    override func loadView() {
        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: 250, height: 390))
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = NSColor.clear.cgColor
        view = contentView

        let userContentController = WKUserContentController()
        userContentController.add(bridge, name: "ipodBridge")

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = userContentController
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = bridge
        webView.autoresizingMask = [.width, .height]
        webView.frame = contentView.bounds
        webView.allowsMagnification = false
        webView.setValue(false, forKey: "drawsBackground")
        contentView.addSubview(webView)

        bridge.webView = webView
        self.webView = webView
        loadIndexHTML(into: webView)
    }

    deinit {
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "ipodBridge")
    }

    private func loadIndexHTML(into webView: WKWebView) {
        guard let indexURL = ResourceLocator.indexHTMLURL() else {
            webView.loadHTMLString("<html><body>index.html을 찾을 수 없습니다.</body></html>", baseURL: nil)
            return
        }

        webView.loadFileURL(indexURL, allowingReadAccessTo: indexURL.deletingLastPathComponent())
    }
}

final class IPodBridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    weak var webView: WKWebView?
    private let nativeQueue = DispatchQueue(label: "com.example.iPodMenuBarApp.native", qos: .utility)
    private var isCollectingNativeState = false
    private var lastNativeStateStartedAt = Date.distantPast
    private var pendingMusicCommandWork: [String: DispatchWorkItem] = [:]

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        sendNativeState()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "ipodBridge", let body = message.body as? [String: Any] else { return }
        guard let type = body["type"] as? String else { return }

        switch type {
        case "requestNativeState":
            sendNativeState()
        case "requestHardwareState":
            sendHardwareState()
        case "requestMusicLibrary":
            sendMusicLibrary()
        case "haptic":
            NativeStateProvider.performHaptic(kind: body["kind"] as? String ?? "tick")
        case "musicCommand":
            guard let command = body["command"] as? String else { return }
            enqueueMusicCommand(command: command, payload: body)
        default:
            break
        }
    }

    private func sendNativeState() {
        let now = Date()
        guard !isCollectingNativeState else { return }
        guard now.timeIntervalSince(lastNativeStateStartedAt) > 0.8 else { return }
        isCollectingNativeState = true
        lastNativeStateStartedAt = now

        nativeQueue.async { [weak self] in
            NativeStateProvider.collect(includeLibraryTracks: false) { payload in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isCollectingNativeState = false
                    self.evaluateNativeState(payload)
                }
            }
        }
    }

    private func evaluateNativeState(_ payload: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else {
            return
        }

        let script = "window.__setIPodNativeState && window.__setIPodNativeState(\(json));"
        webView?.evaluateJavaScript(script, completionHandler: nil)
    }

    private func sendHardwareState() {
        nativeQueue.async { [weak self] in
            let payload = ["hardware": NativeStateProvider.hardwareInfo()]
            DispatchQueue.main.async {
                self?.evaluateNativeState(payload)
            }
        }
    }

    private func sendMusicLibrary() {
        nativeQueue.async { [weak self] in
            let payload = NativeMusicController.musicInfo(includeLibraryTracks: true)
            DispatchQueue.main.async {
                self?.evaluateJavaScript(functionName: "__setIPodMusicLibrary", payload: payload)
            }
        }
    }

    private func enqueueMusicCommand(command: String, payload: [String: Any]) {
        nativeQueue.async { [weak self] in
            guard let self else { return }
            if command == "setVolume" || command == "setPosition" {
                pendingMusicCommandWork[command]?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    pendingMusicCommandWork[command] = nil
                    NativeMusicController.perform(command: command, payload: payload)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                        self?.sendNativeState()
                    }
                }
                pendingMusicCommandWork[command] = work
                nativeQueue.asyncAfter(deadline: .now() + 0.12, execute: work)
            } else {
                NativeMusicController.perform(command: command, payload: payload)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.sendNativeState()
                }
            }
        }
    }

    private func evaluateJavaScript(functionName: String, payload: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else {
            return
        }

        let script = "window.\(functionName) && window.\(functionName)(\(json));"
        webView?.evaluateJavaScript(script, completionHandler: nil)
    }
}

enum ResourceLocator {
    static func indexHTMLURL() -> URL? {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/index.html")

        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("index.html"),
            Bundle.main.resourceURL?.appendingPathComponent("Resources/index.html"),
            sourceURL
        ]

        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

enum NativeStateProvider {
    static func collect(
        requestPermissions: Bool = true,
        includeLibraryTracks: Bool = false,
        completion: @escaping ([String: Any]) -> Void
    ) {
        var payload: [String: Any] = [
            "storage": storageInfo(),
            "music": NativeMusicController.musicInfo(includeLibraryTracks: includeLibraryTracks),
            "hardware": hardwareInfo()
        ]

        photoInfo(requestPermissions: requestPermissions) { photoPayload in
            payload["photos"] = photoPayload
            completion(payload)
        }
    }

    static func performHaptic(kind: String) {
        DispatchQueue.main.async {
            let pattern: NSHapticFeedbackManager.FeedbackPattern
            switch kind {
            case "level", "selection":
                pattern = .levelChange
            case "alignment":
                pattern = .alignment
            default:
                pattern = .generic
            }
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        }
    }

    private static func storageInfo() -> [String: Any] {
        let path = NSHomeDirectory()
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: path),
              let totalNumber = attributes[.systemSize] as? NSNumber,
              let freeNumber = attributes[.systemFreeSize] as? NSNumber else {
            return [
                "totalGBText": "계산 불가",
                "freeGBText": "계산 불가",
                "usedGBText": "계산 불가",
                "freePercent": 0
            ]
        }

        let total = totalNumber.doubleValue
        let free = freeNumber.doubleValue
        let used = max(total - free, 0)
        let freePercent = total > 0 ? max(min((free / total) * 100, 100), 0) : 0

        return [
            "totalGBText": gbText(total),
            "freeGBText": gbText(free),
            "usedGBText": gbText(used),
            "freePercent": Int(freePercent.rounded()),
            "totalBytes": Int64(total),
            "freeBytes": Int64(free),
            "usedBytes": Int64(used)
        ]
    }

    private static func photoInfo(requestPermissions: Bool, completion: @escaping ([String: Any]) -> Void) {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)

        switch status {
        case .authorized, .limited:
            completion(fetchPhotoCounts(authorized: true))
        case .notDetermined:
            if requestPermissions {
                PHPhotoLibrary.requestAuthorization(for: .readWrite) { newStatus in
                    if newStatus == .authorized || newStatus == .limited {
                        completion(fetchPhotoCounts(authorized: true))
                    } else {
                        completion(photoUnauthorizedText())
                    }
                }
            } else {
                completion([
                    "authorized": false,
                    "photoCount": 0,
                    "videoCount": 0,
                    "photoCountText": "사진 권한 미확인"
                ])
            }
        default:
            completion(photoUnauthorizedText())
        }
    }

    private static func fetchPhotoCounts(authorized: Bool) -> [String: Any] {
        let photoCount = PHAsset.fetchAssets(with: .image, options: nil).count
        let videoCount = PHAsset.fetchAssets(with: .video, options: nil).count

        return [
            "authorized": authorized,
            "photoCount": photoCount,
            "videoCount": videoCount,
            "photoCountText": "사진 \(photoCount)장 / 비디오 \(videoCount)개"
        ]
    }

    private static func photoUnauthorizedText() -> [String: Any] {
        [
            "authorized": false,
            "photoCount": 0,
            "videoCount": 0,
            "photoCountText": "사진 권한 필요"
        ]
    }

    static func hardwareInfo() -> [String: Any] {
        var payload = batteryInfo()
        let audioInfo = audioOutputInfo()
        audioInfo.forEach { payload[$0.key] = $0.value }
        return payload
    }

    private static func batteryInfo() -> [String: Any] {
        guard let output = runProcess("/usr/bin/pmset", arguments: ["-g", "batt"]) else {
            return [
                "hasBattery": false,
                "batteryLevel": 100,
                "isCharging": false
            ]
        }

        let level = firstIntegerMatch(in: output, pattern: #"(\d+)%"#) ?? 100
        let lowercased = output.lowercased()
        let hasBattery = lowercased.contains("internalbattery") || lowercased.contains("battery")
        let statusTokens = batteryStatusTokens(from: output)
        let isACPowered = lowercased.contains("ac power")
        let ioregBattery = ioregBatteryInfo()
        let isCharging = ioregBattery.isExternalConnected ?? statusTokens.contains { token in
            token == "charging" || token == "charged" || token == "finishing charge"
        } || isACPowered

        return [
            "hasBattery": ioregBattery.hasBattery ?? hasBattery,
            "batteryLevel": max(0, min(ioregBattery.level ?? level, 100)),
            "isCharging": isCharging,
            "isACPowered": isACPowered || (ioregBattery.isExternalConnected ?? false),
            "batterySourceText": output.components(separatedBy: .newlines).first ?? ""
        ]
    }

    private static func batteryStatusTokens(from pmsetOutput: String) -> [String] {
        pmsetOutput
            .components(separatedBy: .newlines)
            .flatMap { $0.components(separatedBy: ";") }
            .map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
            }
    }

    private static func audioOutputInfo() -> [String: Any] {
        guard let outputName = defaultAudioOutputName() else {
            return [
                "audioOutputName": "알 수 없음",
                "earphonesConnected": false
            ]
        }

        let name = outputName.lowercased()
        let earphoneKeywords = [
            "airpods", "air pods", "headphone", "headphones", "earpods", "ear pods",
            "earphone", "earphones", "buds", "galaxy buds", "pixel buds", "beats",
            "bose", "sony", "jbl", "anker", "soundcore", "marshall", "sennheiser",
            "bluetooth", "usb audio"
        ]
        let isOutputEarphoneLike = earphoneKeywords.contains { name.contains($0) }
        let connectedBluetoothEarphone = connectedBluetoothAudioDeviceName()
        let isEarphoneLike = isOutputEarphoneLike || connectedBluetoothEarphone != nil

        return [
            "audioOutputName": connectedBluetoothEarphone ?? outputName,
            "defaultAudioOutputName": outputName,
            "earphonesConnected": isEarphoneLike
        ]
    }

    private static func ioregBatteryInfo() -> (hasBattery: Bool?, level: Int?, isExternalConnected: Bool?) {
        guard let output = runProcess("/usr/sbin/ioreg", arguments: ["-r", "-c", "AppleSmartBattery", "-a"]),
              let data = output.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let batteries = plist as? [[String: Any]],
              let battery = batteries.first else {
            return (nil, nil, nil)
        }

        return (
            battery["BatteryInstalled"] as? Bool,
            battery["CurrentCapacity"] as? Int,
            battery["ExternalConnected"] as? Bool ?? battery["AppleRawExternalConnected"] as? Bool
        )
    }

    private static func connectedBluetoothAudioDeviceName() -> String? {
        guard let output = runProcess("/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType", "-json"]),
              let data = output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = json["SPBluetoothDataType"] as? [[String: Any]] else {
            return nil
        }

        let earphoneKeywords = [
            "airpods", "air pods", "headphone", "headphones", "earpods", "ear pods",
            "earphone", "earphones", "buds", "beats", "bose", "sony", "jbl"
        ]

        for section in sections {
            for key in ["device_connected", "device_paired"] {
                guard let devices = section[key] as? [[String: Any]] else { continue }
                for device in devices {
                    for (deviceName, rawDetails) in device {
                        let lowercasedName = deviceName.lowercased()
                        let details = rawDetails as? [String: Any] ?? [:]
                        let minorType = (details["device_minorType"] as? String ?? "").lowercased()
                        let isAudioDevice = minorType.contains("headphone") || minorType.contains("audio")
                        let isNamedEarphone = earphoneKeywords.contains { lowercasedName.contains($0) }
                        if isAudioDevice || isNamedEarphone {
                            return deviceName
                        }
                    }
                }
            }
        }

        return nil
    }

    private static func defaultAudioOutputName() -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID()
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)

        let deviceStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceID
        )
        guard deviceStatus == noErr else { return nil }

        var nameAddress = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var unmanagedName: Unmanaged<CFString>?
        var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let nameStatus = AudioObjectGetPropertyData(
            deviceID,
            &nameAddress,
            0,
            nil,
            &nameSize,
            &unmanagedName
        )

        guard nameStatus == noErr, let unmanagedName else { return nil }
        return unmanagedName.takeUnretainedValue() as String
    }

    private static func gbText(_ bytes: Double) -> String {
        String(format: "%.1f GB", bytes / 1_000_000_000)
    }

    private static func runProcess(_ executable: String, arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    private static func firstIntegerMatch(in text: String, pattern: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Int(text[range])
    }
}

enum NativeMusicController {
    private static let fieldSeparator = "<<<IPOD_FIELD>>>"
    private static let rowSeparator = "<<<IPOD_ROW>>>"
    private static let headerSeparator = "<<<IPOD_HEADER>>>"
    private static var artworkDataURLCache: [String: String] = [:]

    static func musicInfo(includeLibraryTracks: Bool = false) -> [String: Any] {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty
        guard running else {
            return [
                "running": false,
                "authorized": false,
                "playing": false,
                "trackCount": 0,
                "trackCountText": "Music 앱 실행 필요",
                "libraryLoaded": includeLibraryTracks,
                "tracks": includeLibraryTracks ? [] : NSNull()
            ]
        }

        guard let output = runAppleScript(musicStateScript(includeLibraryTracks: includeLibraryTracks)) else {
            return [
                "running": true,
                "authorized": false,
                "playing": false,
                "trackCount": 0,
                "trackCountText": "Music 자동화 권한 필요",
                "libraryLoaded": includeLibraryTracks,
                "tracks": includeLibraryTracks ? [] : NSNull()
            ]
        }

        return parseMusicState(output, includeLibraryTracks: includeLibraryTracks)
    }

    static func perform(command: String, payload: [String: Any]) {
        let source: String?
        switch command {
        case "playpause":
            source = #"tell application "Music" to playpause"#
        case "next":
            source = #"tell application "Music" to next track"#
        case "previous":
            source = #"tell application "Music" to previous track"#
        case "setVolume":
            let value = intValue(payload["value"], defaultValue: 50)
            source = #"tell application "Music" to set sound volume to \#(max(0, min(value, 100)))"#
        case "setPosition":
            let value = intValue(payload["value"], defaultValue: 0)
            source = #"tell application "Music" to set player position to \#(max(value, 0))"#
        case "playTrack":
            source = playTrackScript(payload: payload)
        default:
            source = nil
        }

        guard let source else { return }
        _ = runAppleScript(source)
    }

    private static func playTrackScript(payload: [String: Any]) -> String {
        let id = stringValue(payload["id"])
        let title = stringValue(payload["title"])
        let artist = stringValue(payload["artist"])

        if !id.isEmpty {
            return """
            tell application "Music"
                try
                    set matchedTracks to every track of library playlist 1 whose persistent ID is "\(appleScriptString(id))"
                    if (count of matchedTracks) > 0 then
                        play item 1 of matchedTracks
                    else
                        play
                    end if
                on error
                    play
                end try
            end tell
            """
        }

        return """
        tell application "Music"
            try
                set matchedTracks to every track of library playlist 1 whose name is "\(appleScriptString(title))" and artist is "\(appleScriptString(artist))"
                if (count of matchedTracks) > 0 then
                    play item 1 of matchedTracks
                else
                    play
                end if
            on error
                play
            end try
        end tell
        """
    }

    private static func musicStateScript(includeLibraryTracks: Bool) -> String {
        let libraryLimit = includeLibraryTracks ? 60 : 0
        return """
        on cleaned(rawValue)
            set oldDelims to AppleScript's text item delimiters
            set textValue to rawValue as text
            set AppleScript's text item delimiters to {return, linefeed, tab, "\(headerSeparator)", "\(rowSeparator)", "\(fieldSeparator)"}
            set parts to every text item of textValue
            set AppleScript's text item delimiters to " "
            set cleanValue to parts as text
            set AppleScript's text item delimiters to oldDelims
            return cleanValue
        end cleaned

        tell application "Music"
            set fieldSep to "\(fieldSeparator)"
            set rowSep to "\(rowSeparator)"
            set headerSep to "\(headerSeparator)"
            set trackTotal to 0
            set playerStateText to "unknown"
            set currentName to ""
            set currentArtistName to ""
            set currentAlbumName to ""
            set currentDurationText to "0"
            set currentPositionText to "0"
            set currentPersistentText to ""
            set volumeText to "0"
            set rowsText to ""

            try
                set libraryPlaylist to library playlist 1
                set trackTotal to count of tracks of libraryPlaylist
            end try

            try
                set playerStateText to player state as text
                set volumeText to sound volume as text
            end try

            try
                if playerStateText is not "stopped" then
                    set currentTrackRef to current track
                    set currentName to my cleaned(name of currentTrackRef)
                    set currentArtistName to my cleaned(artist of currentTrackRef)
                    set currentAlbumName to my cleaned(album of currentTrackRef)
                    set currentDurationText to duration of currentTrackRef as text
                    set currentPositionText to player position as text
                    set currentPersistentText to persistent ID of currentTrackRef as text
                end if
            end try

            set limitCount to trackTotal
            if limitCount > \(libraryLimit) then set limitCount to \(libraryLimit)

            repeat with trackIndex from 1 to limitCount
                try
                    set trackRef to track trackIndex of libraryPlaylist
                    set trackID to persistent ID of trackRef as text
                    set trackName to my cleaned(name of trackRef)
                    set trackArtist to my cleaned(artist of trackRef)
                    set trackAlbum to my cleaned(album of trackRef)
                    set trackDuration to duration of trackRef as text
                    set rowText to trackID & fieldSep & trackName & fieldSep & trackArtist & fieldSep & trackAlbum & fieldSep & trackDuration
                    if rowsText is "" then
                        set rowsText to rowText
                    else
                        set rowsText to rowsText & rowSep & rowText
                    end if
                end try
            end repeat

            return "trackCount" & fieldSep & trackTotal & headerSep & ¬
                "playerState" & fieldSep & playerStateText & headerSep & ¬
                "currentTitle" & fieldSep & currentName & headerSep & ¬
                "currentArtist" & fieldSep & currentArtistName & headerSep & ¬
                "currentAlbum" & fieldSep & currentAlbumName & headerSep & ¬
                "currentDuration" & fieldSep & currentDurationText & headerSep & ¬
                "currentPosition" & fieldSep & currentPositionText & headerSep & ¬
                "currentID" & fieldSep & currentPersistentText & headerSep & ¬
                "volume" & fieldSep & volumeText & headerSep & ¬
                "tracks" & fieldSep & rowsText
        end tell
        """
    }

    private static func parseMusicState(_ output: String, includeLibraryTracks: Bool) -> [String: Any] {
        var values: [String: String] = [:]
        var tracks: [[String: Any]] = []

        for section in output.components(separatedBy: headerSeparator) {
            let fields = section.components(separatedBy: fieldSeparator)
            guard let key = fields.first, fields.count >= 2 else { continue }
            let value = fields.dropFirst().joined(separator: fieldSeparator)

            if key == "tracks" {
                tracks = parseTracks(value)
            } else {
                values[key] = value
            }
        }

        let trackCount = Int(values["trackCount"] ?? "") ?? tracks.count
        let playerState = values["playerState"] ?? "unknown"
        let currentTitle = values["currentTitle"] ?? ""
        let currentID = values["currentID"] ?? ""
        let currentDuration = secondsValue(values["currentDuration"], defaultValue: 0)
        let currentPosition = secondsValue(values["currentPosition"], defaultValue: 0)

        if !currentID.isEmpty, let artworkDataURL = artworkDataURL(forPersistentID: currentID) {
            for index in tracks.indices where (tracks[index]["persistentID"] as? String) == currentID {
                tracks[index]["artworkDataURL"] = artworkDataURL
            }
            values["currentArtworkDataURL"] = artworkDataURL
        }

        var result: [String: Any] = [
            "running": true,
            "authorized": true,
            "playing": playerState == "playing",
            "playerState": playerState,
            "trackCount": trackCount,
            "trackCountText": "\(trackCount)곡",
            "currentTitle": currentTitle,
            "currentArtist": values["currentArtist"] ?? "",
            "currentAlbum": values["currentAlbum"] ?? "",
            "currentDuration": currentDuration,
            "currentPosition": currentPosition,
            "currentID": currentID,
            "volume": intValue(values["volume"], defaultValue: 0),
            "libraryLoaded": includeLibraryTracks
        ]
        if let currentArtworkDataURL = values["currentArtworkDataURL"] {
            result["currentArtworkDataURL"] = currentArtworkDataURL
        }
        if includeLibraryTracks {
            result["tracks"] = tracks
        }
        return result
    }

    private static func parseTracks(_ value: String) -> [[String: Any]] {
        guard !value.isEmpty else { return [] }

        return value.components(separatedBy: rowSeparator).enumerated().compactMap { index, row in
            let fields = row.components(separatedBy: fieldSeparator)
            guard fields.count >= 5 else { return nil }

            let title = fields[1].isEmpty ? "Music 트랙 \(index + 1)" : fields[1]
            let artist = fields[2].isEmpty ? "알 수 없는 아티스트" : fields[2]
            let album = fields[3].isEmpty ? "Music 보관함" : fields[3]

            return [
                "id": fields[0],
                "persistentID": fields[0],
                "title": title,
                "artist": artist,
                "album": album,
                "duration": secondsValue(fields[4], defaultValue: 180)
            ]
        }
    }

    private static func artworkDataURL(forPersistentID persistentID: String) -> String? {
        if let cached = artworkDataURLCache[persistentID] {
            return cached
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipod-artwork-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: outputURL)
        }

        let script = """
        tell application "Music"
            try
                set targetTrack to current track
                try
                    set matchedTracks to every track of library playlist 1 whose persistent ID is "\(appleScriptString(persistentID))"
                    if (count of matchedTracks) > 0 then set targetTrack to item 1 of matchedTracks
                end try
                if (count of artworks of targetTrack) is 0 then return "NO_ART"
                set artworkBytes to raw data of artwork 1 of targetTrack
                set outputFile to POSIX file "\(appleScriptString(outputURL.path))"
                set fileRef to open for access outputFile with write permission
                set eof fileRef to 0
                write artworkBytes to fileRef
                close access fileRef
                return "OK"
            on error errMsg number errNum
                try
                    close access POSIX file "\(appleScriptString(outputURL.path))"
                end try
                return "ERR"
            end try
        end tell
        """

        guard runAppleScript(script) == "OK",
              let data = try? Data(contentsOf: outputURL),
              !data.isEmpty,
              let mimeType = imageMIMEType(for: data) else {
            return nil
        }

        let dataURL = "data:\(mimeType);base64,\(data.base64EncodedString())"
        if artworkDataURLCache.count > 80 {
            artworkDataURLCache.removeAll(keepingCapacity: true)
        }
        artworkDataURLCache[persistentID] = dataURL
        return dataURL
    }

    private static func imageMIMEType(for data: Data) -> String? {
        let bytes = Array(data.prefix(12))
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return "image/jpeg"
        }
        if bytes.count >= 8,
           bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47,
           bytes[4] == 0x0D, bytes[5] == 0x0A, bytes[6] == 0x1A, bytes[7] == 0x0A {
            return "image/png"
        }
        if bytes.count >= 6,
           bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46,
           bytes[3] == 0x38, (bytes[4] == 0x37 || bytes[4] == 0x39), bytes[5] == 0x61 {
            return "image/gif"
        }
        return nil
    }

    private static func runAppleScript(_ source: String) -> String? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        let descriptor = script.executeAndReturnError(&error)
        guard error == nil else { return nil }
        return descriptor.stringValue ?? ""
    }

    private static func appleScriptString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func stringValue(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value { return "\(value)" }
        return ""
    }

    private static func intValue(_ value: Any?, defaultValue: Int) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? Double { return Int(value) }
        if let value = value as? String, let parsed = Int(value) { return parsed }
        return defaultValue
    }

    private static func doubleValue(_ value: Any?, defaultValue: Double) -> Double {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? String, let parsed = Double(value) { return parsed }
        return defaultValue
    }

    private static func secondsValue(_ value: Any?, defaultValue: Int) -> Int {
        max(Int(floor(doubleValue(value, defaultValue: Double(defaultValue)))), 0)
    }
}
