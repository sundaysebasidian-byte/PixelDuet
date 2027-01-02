import AppKit
import ApplicationServices
import CryptoKit
import Foundation

let e = ProcessInfo.processInfo.environment
let a = CommandLine.arguments
guard e["GITHUB_ACTIONS"] == "true", e["RUNNER_ENVIRONMENT"] == "github-hosted",
      e["GITHUB_REPOSITORY_ID"] == "1482432008", e["GITHUB_RUN_ATTEMPT"] == "1",
      let temp = e["RUNNER_TEMP"], a.count >= 3 else { exit(64) }
let tempURL = URL(fileURLWithPath: temp).resolvingSymlinksInPath()
let owned = URL(fileURLWithPath: a[2]).resolvingSymlinksInPath()
let fixture = owned.deletingLastPathComponent().deletingLastPathComponent()
guard owned.lastPathComponent == "Pixel Duet.app",
      owned.deletingLastPathComponent().lastPathComponent == "installed",
      fixture.deletingLastPathComponent().path == tempURL.path,
      fixture.lastPathComponent.hasPrefix("duet-019-0110.") else { exit(65) }
let bid = "com.sebasidian.pixelduet"
func emit(_ x: [String: Any]) {
    print(String(decoding: try! JSONSerialization.data(withJSONObject: x, options: [.sortedKeys]), as: UTF8.self))
}
func live() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: bid).filter { !$0.isTerminated }
}
func isOwned(_ app: NSRunningApplication) -> Bool {
    app.bundleIdentifier == bid && app.bundleURL?.resolvingSymlinksInPath().path == owned.path
}
func scalar(_ app: NSRunningApplication) -> [String: Any] {
    ["pid": app.processIdentifier, "owned": isOwned(app), "finished": app.isFinishedLaunching]
}
let operation = a[1]
if operation == "list" {
    emit(["apps": live().map(scalar)])
    exit(0)
}
if operation == "verify" {
    // Exact public enrolled key, original signed feed and public archive only.
    guard a.count == 6, a[3].hasPrefix(fixture.path + "/"),
          a[4].hasPrefix(fixture.path + "/"), a[5].hasPrefix(fixture.path + "/"),
          let plist = NSDictionary(contentsOfFile: a[3]),
          let rawKey = plist["SUPublicEDKey"] as? String,
          let keyData = Data(base64Encoded: rawKey),
          SHA256.hash(data: keyData).map({ String(format:"%02x", $0) }).joined() == "fe33c3484f3024b4c435db185977de72dec39d7338c55860e3b88a56ab32b8cd",
          let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
          let feed = try? Data(contentsOf: URL(fileURLWithPath: a[4])),
          let archive = try? Data(contentsOf: URL(fileURLWithPath: a[5])),
          let split = feed.range(of: Data("<!-- sparkle-signatures:\n".utf8), options: .backwards),
          let tail = String(data: feed[split.upperBound...], encoding: .utf8)?.trimmingCharacters(in: .newlines) else { exit(70) }
    let lines = tail.split(separator: "\n", omittingEmptySubsequences: false)
    let body = Data(feed.prefix(upTo: split.lowerBound))
    guard lines.count == 3, lines[0].hasPrefix("edSignature: "), lines[1] == "length: \(body.count)",
          lines[2] == "-->", let sig = Data(base64Encoded: String(lines[0].dropFirst(13))),
          key.isValidSignature(sig, for: body),
          let xml = String(data: body, encoding: .utf8) else { exit(71) }
    let pattern = #"sparkle:edSignature="([^"]+)""#
    guard let regex = try? NSRegularExpression(pattern: pattern),
          let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
          let range = Range(match.range(at: 1), in: xml),
          let archiveSig = Data(base64Encoded: String(xml[range])),
          key.isValidSignature(archiveSig, for: archive) else { exit(72) }
    emit(["publicKeySHA256":"fe33c3484f3024b4c435db185977de72dec39d7338c55860e3b88a56ab32b8cd",
          "feedSignature":true,"archiveSignature":true,"feedBytes":feed.count,"archiveBytes":archive.count])
    exit(0)
}
guard a.count == 4, let pid = Int32(a[3]), pid > 0,
      let app = NSRunningApplication(processIdentifier: pid), isOwned(app),
      live().map(\.processIdentifier) == [pid] else { emit(["status":"OWNERSHIP_MISMATCH"]); exit(67) }
if operation == "quit" || operation == "force-quit" {
    let r = operation == "quit" ? app.terminate() : app.forceTerminate()
    emit(["pid":pid,"owned":true,"requested":r]); exit(r ? 0 : 68)
}
guard operation == "observe" || operation == "press" else { exit(64) }
guard AXIsProcessTrusted() else { emit(["status":"ACCESSIBILITY_UNAVAILABLE","pid":pid,"owned":true]); exit(66) }
let root = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(root, 2)
func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var out: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &out) == .success ? out : nil
}
func owns(_ el: AXUIElement) -> Bool {
    var p: pid_t = 0
    return AXUIElementGetPid(el, &p) == .success && p == pid
}
func rect(_ el: AXUIElement) -> CGRect? {
    guard let p = value(el, kAXPositionAttribute), let s = value(el, kAXSizeAttribute),
          CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var xy = CGPoint.zero, wh = CGSize.zero
    guard AXValueGetValue(unsafeBitCast(p, to: AXValue.self), .cgPoint, &xy),
          AXValueGetValue(unsafeBitCast(s, to: AXValue.self), .cgSize, &wh),
          wh.width > 0, wh.height > 0 else { return nil }
    return CGRect(origin:xy,size:wh)
}
let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String:Any]] ?? [])
    .filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid }
let titleSet = Set(["Update Ready","更新已就绪"])
let versionSet = Set(["Pixel Duet 0.1.10 is ready","Pixel Duet 0.1.10 已下载"])
let buttonSet = Set(["Install and Restart","安装并重启"])
func strings(_ el: AXUIElement) -> Set<String> {
    Set([kAXTitleAttribute,kAXDescriptionAttribute,kAXValueAttribute].compactMap { value(el,$0) as? String })
}
var matches: [(AXUIElement, Int)] = []
var ownedNotice = 0
var visited = 0
for win in value(root,kAXWindowsAttribute) as? [AXUIElement] ?? [] {
    guard owns(win), !strings(win).isDisjoint(with:titleSet), let frame = rect(win),
          frame.width >= 250, frame.width <= 700, frame.height >= 75, frame.height <= 500 else { continue }
    let onScreen = windows.filter { row in
        guard let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
        return abs(r.midX-frame.midX) < 12 && abs(r.midY-frame.midY) < 12 &&
                abs(r.width-frame.width) < 18 && abs(r.height-frame.height) < 18
    }
    guard onScreen.count == 1, let wid = (onScreen[0][kCGWindowNumber as String] as? NSNumber)?.intValue else { continue }
    var stack: [(AXUIElement,Int)] = [(win,0)]
    var seen = Set<CFHashCode>(), ready = false
    var buttons: [AXUIElement] = []
    while let (el,depth) = stack.popLast() {
        guard owns(el), depth <= 20, seen.count < 1500 else { emit(["status":"AX_BOUND"]); exit(68) }
        guard seen.insert(CFHash(el)).inserted else { continue }
        if value(el,"AXHidden") as? Bool == true { continue }
        let labels = strings(el)
        if !labels.isDisjoint(with:versionSet) { ready = true }
        if (value(el,kAXRoleAttribute) as? String) == kAXButtonRole,
           value(el,kAXEnabledAttribute) as? Bool == true,
           !labels.isDisjoint(with:buttonSet), let b = rect(el),
           frame.insetBy(dx:2,dy:2).contains(CGPoint(x:b.midX,y:b.midY)) {
            var actions: CFArray?
            if AXUIElementCopyActionNames(el,&actions) == .success,
               (actions as? [String])?.contains(kAXPressAction) == true { buttons.append(el) }
        }
        let children = value(el,kAXChildrenAttribute) as? [AXUIElement] ?? []
        if depth == 20 && !children.isEmpty { emit(["status":"AX_BOUND"]); exit(68) }
        stack.append(contentsOf:children.map { ($0,depth+1) })
    }
    visited += seen.count
    if ready { ownedNotice += 1; matches.append(contentsOf: buttons.map { ($0,wid) }) }
}
var receipt: [String:Any] = ["status":"observed","pid":pid,"owned":true,"trusted":true,
                             "ownedNotice":ownedNotice,"matches":matches.count,"visited":visited,
                             "windowIds":matches.map { $0.1 },"onScreenOwnedWindows":windows.count,"dispatched":false]
if operation == "observe" { emit(receipt); exit(0) }
guard ownedNotice == 1, matches.count == 1, let target = matches.first?.0,
      owns(target), AXIsProcessTrusted(), !strings(target).isDisjoint(with:buttonSet),
      value(target,kAXEnabledAttribute) as? Bool == true,
      live().map(\.processIdentifier) == [pid], isOwned(app) else {
    receipt["status"]="missing-or-ambiguous"; emit(receipt); exit(68)
}
let result = AXUIElementPerformAction(target,kAXPressAction as CFString)
receipt["status"] = result == .success ? "pressed" : "press-result"
receipt["dispatched"] = true; receipt["axResult"] = result.rawValue
emit(receipt)
// Never repeat dispatched install; cannotComplete may mean process retired.
exit(result == .success || result.rawValue == -25204 ? 0 : 69)
