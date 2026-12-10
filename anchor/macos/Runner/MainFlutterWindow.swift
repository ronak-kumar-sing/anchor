import Cocoa
import CoreGraphics
import FlutterMacOS
import IOKit.ps
import Network
import SQLite3

class MainFlutterWindow: NSWindow {
  private let usageChannelName = "com.example.anchor/usage_stats"
  private let launcherChannelName = "com.example.anchor/launcher"
  private let blockerChannelName = "com.example.anchor/blocker"

  private var blockerChannel: FlutterMethodChannel?
  private var monitorTimer: Timer?
  private var workspaceObserver: NSObjectProtocol?
  private var sleepObserver: NSObjectProtocol?
  private var wakeObserver: NSObjectProtocol?
  private var resignObserver: NSObjectProtocol?
  private var becomeObserver: NSObjectProtocol?
  private var screenAwakeAndUnlocked = true

  private var macGrayscaleSupported = false
  private var usesGrayFn: (@convention(c) () -> Bool)?
  private var forceGrayFn: (@convention(c) (Bool) -> Void)?

  // Active usage tracking in seconds for today
  private let prefs = UserDefaults.standard
  private let usageKeyPrefix = "anchor_mac_usage_"
  private var lastSampledPkg: String?
  private var lastSampledAt: Date = Date()
  private var lastTriggerPkg: String?
  private var lastTriggerAt: Date = .distantPast
  private var autoAppliedBwForApp = false
  private var currentNetworkType = "WIFI"
  private var pathMonitor: NWPathMonitor?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    initGrayscaleSymbols()
    startNetworkMonitor()
    migrateSandboxedSupportIfNeeded()
    setupPlatformChannels(messenger: flutterViewController.engine.binaryMessenger)
    startMacGuardAndUsageTracker()

    super.awakeFromNib()
  }

  deinit {
    monitorTimer?.invalidate()
    for obs in [workspaceObserver, sleepObserver, wakeObserver, resignObserver, becomeObserver].compactMap({ $0 }) {
      NSWorkspace.shared.notificationCenter.removeObserver(obs)
    }
    pathMonitor?.cancel()
  }

  private func initGrayscaleSymbols() {
    guard let handle = dlopen(
      "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
      RTLD_LAZY
    ) else { return }
    if let uSym = dlsym(handle, "CGDisplayUsesForceToGray"),
       let fSym = dlsym(handle, "CGDisplayForceToGray") {
      usesGrayFn = unsafeBitCast(uSym, to: (@convention(c) () -> Bool).self)
      forceGrayFn = unsafeBitCast(fSym, to: (@convention(c) (Bool) -> Void).self)
      macGrayscaleSupported = true
    }
  }

  private func startNetworkMonitor() {
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { [weak self] path in
      if path.status != .satisfied {
        self?.currentNetworkType = "OFFLINE"
      } else if path.usesInterfaceType(.wifi) {
        self?.currentNetworkType = "WIFI"
      } else if path.usesInterfaceType(.wiredEthernet) {
        self?.currentNetworkType = "ETH"
      } else {
        self?.currentNetworkType = "NET"
      }
    }
    monitor.start(queue: DispatchQueue.global(qos: .utility))
    pathMonitor = monitor
  }

  private func migrateSandboxedSupportIfNeeded() {
    let fm = FileManager.default
    guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
          let home = fm.homeDirectoryForCurrentUser as URL? else { return }
    let bundleId = Bundle.main.bundleIdentifier ?? "com.example.anchor"
    let destDir = appSupport.appendingPathComponent(bundleId)
    let oldDir = home
      .appendingPathComponent("Library/Containers/\(bundleId)/Data/Library/Application Support/\(bundleId)")
    let destDb = destDir.appendingPathComponent("anchor_db.sqlite")
    let oldDb = oldDir.appendingPathComponent("anchor_db.sqlite")
    if !fm.fileExists(atPath: destDb.path) && fm.fileExists(atPath: oldDb.path) {
      try? fm.createDirectory(at: destDir, withIntermediateDirectories: true)
      for name in ["anchor_db.sqlite", "anchor_db.sqlite-wal", "anchor_db.sqlite-shm"] {
        let src = oldDir.appendingPathComponent(name)
        let dst = destDir.appendingPathComponent(name)
        if fm.fileExists(atPath: src.path) && !fm.fileExists(atPath: dst.path) {
          try? fm.copyItem(at: src, to: dst)
        }
      }
    }
  }

  private func setupPlatformChannels(messenger: FlutterBinaryMessenger) {
    // 1. Usage Stats Channel
    let usageChannel = FlutterMethodChannel(name: usageChannelName, binaryMessenger: messenger)
    usageChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "checkUsageStatsPermission":
        result(true)
      case "requestUsageStatsPermission":
        result(nil)
      case "getUsageStats":
        let startMs = args?["startTime"] as? Int64
        let endMs = args?["endTime"] as? Int64
        DispatchQueue.global(qos: .userInitiated).async {
          let stats = self.readTodayUsageStats(startMs: startMs, endMs: endMs)
          DispatchQueue.main.async { result(stats) }
        }
      case "getScreenTimeInfo":
        DispatchQueue.global(qos: .userInitiated).async {
          let info = self.readMacScreenTimeInfo()
          DispatchQueue.main.async { result(info) }
        }
      case "openFullDiskAccess":
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
          result(NSWorkspace.shared.open(url))
        } else {
          result(false)
        }
      case "getUsageEvents":
        result([])
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // 2. Launcher & macOS System Control Channel
    let launcherChannel = FlutterMethodChannel(name: launcherChannelName, binaryMessenger: messenger)
    launcherChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "getInstalledApps":
        let includeSystem = args?["includeSystem"] as? Bool ?? false
        DispatchQueue.global(qos: .userInitiated).async {
          let apps = self.queryInstalledMacApps(includeSystem: includeSystem)
          DispatchQueue.main.async { result(apps) }
        }
      case "getAppIcon":
        let pkg = args?["packageName"] as? String ?? ""
        DispatchQueue.global(qos: .userInitiated).async {
          let data = self.loadMacAppIconPng(bundleId: pkg)
          DispatchQueue.main.async { result(data) }
        }
      case "launchApp":
        let pkg = args?["packageName"] as? String ?? ""
        result(self.launchMacApp(bundleId: pkg))
      case "openQuickApp":
        let kind = args?["kind"] as? String ?? ""
        result(self.openQuickMacApp(kind: kind))
      case "getSystemStatus":
        result(self.readMacSystemStatus())
      case "getOptimizationReport":
        result(self.readMacOptimizationReport())
      case "openOptimizationSetting":
        let target = args?["target"] as? String ?? ""
        result(self.openMacSystemSettings(target: target))
      case "setSystemGrayscale":
        let enabled = args?["enabled"] as? Bool ?? false
        result(self.applyMacGrayscale(enabled: enabled))
      case "isDefaultLauncher":
        result(false)
      case "openHomeLauncherSettings":
        result(false)
      case "isGeminiInstalled":
        result(self.launchUrlExists("https://gemini.google.com"))
      case "sendToGeminiApp":
        let prompt = args?["prompt"] as? String ?? ""
        result(self.openGeminiWeb(prompt: prompt))
      case "revealPathInFinder":
        let path = args?["path"] as? String ?? ""
        result(self.revealInFinder(path: path))
      case "openUrl":
        let rawUrl = args?["url"] as? String ?? ""
        result(self.openExternalUrl(rawUrl))
      case "dispatchMediaKey", "openAppInfo":
        result(false)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // 3. Focus Guard / Blocker Channel
    let bChannel = FlutterMethodChannel(name: blockerChannelName, binaryMessenger: messenger)
    self.blockerChannel = bChannel
    bChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "updateBlockerRules":
        self.prefs.set(args?["enabled"] as? Bool ?? true, forKey: "fg_mac_enabled")
        self.prefs.set(args?["blockedPackages"] as? [String] ?? [], forKey: "fg_mac_blocked")
        self.prefs.set(args?["bwPackages"] as? [String] ?? [], forKey: "fg_mac_bw")
        self.prefs.set(args?["alwaysBw"] as? Bool ?? false, forKey: "fg_mac_always_bw")
        self.prefs.set(args?["gamePackages"] as? [String] ?? [], forKey: "fg_mac_games")
        self.prefs.set(args?["gameWeekendsOnly"] as? Bool ?? false, forKey: "fg_mac_weekends")
        self.prefs.set(args?["gameDailyLimitMinutes"] as? Int ?? 30, forKey: "fg_mac_game_limit")
        if let temp = args?["tempUnlocks"] as? [String: Any] {
          var clean: [String: Double] = [:]
          for (k, v) in temp {
            if let num = v as? NSNumber {
              clean[k] = num.doubleValue
            }
          }
          self.prefs.set(clean, forKey: "fg_mac_temp_unlocks")
        }
        result(true)
      case "getBlockerStatus":
        result([
          "monitorRunning": true,
          "usagePermission": true,
          "overlayPermission": true,
          "accessibilityEnabled": true,
          "isDefaultLauncher": false,
          "otherLaunchers": [String](),
        ])
      case "consumePendingBlockedApp":
        let pending = self.prefs.string(forKey: "fg_mac_pending_block")
        self.prefs.removeObject(forKey: "fg_mac_pending_block")
        result(pending)
      case "requestOverlayPermission", "openAccessibilitySettings":
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func startMacGuardAndUsageTracker() {
    lastSampledAt = Date()
    lastSampledPkg = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

    workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification,
      object: nil,
      queue: .main
    ) { [weak self] notif in
      guard let self = self,
            let app = notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
        return
      }
      self.recordElapsedUsage()
      self.lastSampledPkg = app.bundleIdentifier
      self.lastSampledAt = Date()
      self.evaluateMacForegroundApp(app)
    }

    sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.screensDidSleepNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.recordElapsedUsage()
      self?.screenAwakeAndUnlocked = false
    }

    wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.screensDidWakeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.screenAwakeAndUnlocked = true
      self?.lastSampledAt = Date()
      self?.lastSampledPkg = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    resignObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.sessionDidResignActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.recordElapsedUsage()
      self?.screenAwakeAndUnlocked = false
    }

    becomeObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.sessionDidBecomeActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.screenAwakeAndUnlocked = true
      self?.lastSampledAt = Date()
      self?.lastSampledPkg = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    monitorTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
      guard let self = self else { return }
      self.recordElapsedUsage()
      if let app = NSWorkspace.shared.frontmostApplication {
        self.evaluateMacForegroundApp(app)
      }
    }
  }

  private func todayKey() -> String {
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd"
    return usageKeyPrefix + df.string(from: Date())
  }

  private func currentIdleSeconds() -> Double {
    let anyInputType = CGEventType(rawValue: ~0)!
    return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInputType)
  }

  private func recordElapsedUsage() {
    let now = Date()
    let delta = Int(now.timeIntervalSince(lastSampledAt))
    let isActive = screenAwakeAndUnlocked && currentIdleSeconds() < 120.0
    if isActive && delta > 0 && delta < 30, let pkg = lastSampledPkg, !pkg.isEmpty {
      let key = todayKey()
      var map = prefs.dictionary(forKey: key) as? [String: Int] ?? [:]
      map[pkg] = (map[pkg] ?? 0) + delta
      prefs.set(map, forKey: key)
    }
    lastSampledPkg = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    lastSampledAt = now
  }

  private func resolveAppDisplayName(bundleId: String) -> String {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId),
       let bundle = Bundle(url: url) {
      let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
        ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
        ?? url.deletingPathExtension().lastPathComponent
      if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return name
      }
    }
    if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first,
       let loc = running.localizedName, !loc.isEmpty {
      return loc
    }
    return bundleId.split(separator: ".").last.map(String.init) ?? bundleId
  }

  private func queryKnowledgeCUsage(startMs: Int64?, endMs: Int64?) -> (accessible: Bool, stats: [[String: Any]]) {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let dbPath = home.appendingPathComponent("Library/Application Support/Knowledge/knowledgeC.db").path
    var db: OpaquePointer?
    guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let handle = db else {
      if db != nil { sqlite3_close(db) }
      return (false, [])
    }
    defer { sqlite3_close(handle) }

    let nowSec = Date().timeIntervalSince1970
    let startOfTodaySec = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
    let qStartSec = startMs != nil ? Double(startMs!) / 1000.0 : startOfTodaySec
    let qEndSec = endMs != nil ? Double(endMs!) / 1000.0 : nowSec
    // knowledgeC timestamps use Apple Cocoa reference date (2001-01-01 = 978307200 unix sec)
    let cocoaOffset = 978307200.0
    let cocoaStart = qStartSec - cocoaOffset
    let cocoaEnd = qEndSec - cocoaOffset

    let sql = """
      SELECT ZVALUESTRING,
             SUM(MAX(0, MIN(ZENDDATE, ?2) - MAX(ZSTARTDATE, ?1))) AS total_secs,
             MAX(ZENDDATE) AS last_end
      FROM ZOBJECT
      WHERE ZSTREAMNAME = '/app/usage'
        AND ZVALUESTRING IS NOT NULL
        AND ZENDDATE > ?1
        AND ZSTARTDATE < ?2
      GROUP BY ZVALUESTRING
      ORDER BY total_secs DESC
    """
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
      return (false, [])
    }
    defer { sqlite3_finalize(s) }

    sqlite3_bind_double(s, 1, cocoaStart)
    sqlite3_bind_double(s, 2, cocoaEnd)

    var items: [[String: Any]] = []
    while sqlite3_step(s) == SQLITE_ROW {
      guard let cStr = sqlite3_column_text(s, 0) else { continue }
      let pkg = String(cString: cStr)
      let secs = sqlite3_column_double(s, 1)
      let lastEndCocoa = sqlite3_column_double(s, 2)
      if secs < 1.0 { continue }
      let lastUsedMs = Int64((lastEndCocoa + cocoaOffset) * 1000.0)
      items.append([
        "packageName": pkg,
        "displayName": resolveAppDisplayName(bundleId: pkg),
        "totalTimeInForeground": Int64(secs * 1000.0),
        "lastTimeUsed": lastUsedMs,
      ])
    }
    return (true, items)
  }

  private func readMacScreenTimeInfo() -> [String: Any] {
    let kc = queryKnowledgeCUsage(startMs: nil, endMs: nil)
    let front = NSWorkspace.shared.frontmostApplication
    return [
      "hasFullDiskAccess": kc.accessible,
      "source": kc.accessible ? "knowledgec" : "live_session",
      "frontmostAppName": front?.localizedName ?? "",
      "frontmostBundleId": front?.bundleIdentifier ?? "",
      "isIdle": currentIdleSeconds() >= 120.0,
    ]
  }

  private func readTodayUsageStats(startMs: Int64?, endMs: Int64?) -> [[String: Any]] {
    recordElapsedUsage()
    let kc = queryKnowledgeCUsage(startMs: startMs, endMs: endMs)
    let key = todayKey()
    let liveMap = prefs.dictionary(forKey: key) as? [String: Int] ?? [:]
    let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

    if kc.accessible && !kc.stats.isEmpty {
      // Merge any live-session seconds that exceed KnowledgeC if KnowledgeC lags slightly
      var byPkg: [String: [String: Any]] = [:]
      for item in kc.stats {
        if let pkg = item["packageName"] as? String {
          byPkg[pkg] = item
        }
      }
      for (pkg, secs) in liveMap where secs >= 1 {
        let liveMs = Int64(secs) * 1000
        if let existing = byPkg[pkg],
           let existingMs = existing["totalTimeInForeground"] as? Int64 {
          if liveMs > existingMs {
            var updated = existing
            updated["totalTimeInForeground"] = liveMs
            updated["lastTimeUsed"] = nowMs
            byPkg[pkg] = updated
          }
        } else {
          byPkg[pkg] = [
            "packageName": pkg,
            "displayName": resolveAppDisplayName(bundleId: pkg),
            "totalTimeInForeground": liveMs,
            "lastTimeUsed": nowMs,
          ]
        }
      }
      return byPkg.values.sorted {
        (($0["totalTimeInForeground"] as? Int64) ?? 0) > (($1["totalTimeInForeground"] as? Int64) ?? 0)
      }
    }

    return liveMap
      .filter { $0.value >= 1 }
      .map { (pkg, secs) in
        [
          "packageName": pkg,
          "displayName": resolveAppDisplayName(bundleId: pkg),
          "totalTimeInForeground": Int64(secs) * 1000,
          "lastTimeUsed": nowMs,
        ]
      }
      .sorted {
        (($0["totalTimeInForeground"] as? Int64) ?? 0) > (($1["totalTimeInForeground"] as? Int64) ?? 0)
      }
  }

  private func isMacGameBundle(_ pkg: String, registered: Set<String>) -> Bool {
    if registered.contains(pkg) { return true }
    let lower = pkg.lowercased()
    let hints = [
      "steam", "epicgames", "riot", "roblox", "minecraft", "pubg", "bgmi",
      "chess", "ludo", "stumble", "genshin", "unity", "game", "blizzard",
    ]
    return hints.contains { lower.contains($0) }
  }

  private func evaluateMacForegroundApp(_ app: NSRunningApplication) {
    guard let pkg = app.bundleIdentifier, !pkg.isEmpty else { return }
    let selfBundle = Bundle.main.bundleIdentifier ?? "com.example.anchor"

    // Always allow Anchor itself
    if pkg == selfBundle { return }

    let enabled = prefs.object(forKey: "fg_mac_enabled") as? Bool ?? true
    if !enabled { return }

    // 1. Per-app Black & White ("Black Apps")
    let alwaysBw = prefs.bool(forKey: "fg_mac_always_bw")
    let bwList = Set(prefs.stringArray(forKey: "fg_mac_bw") ?? [])
    if !alwaysBw && !bwList.isEmpty && macGrayscaleSupported {
      let shouldGray = bwList.contains(pkg)
      if shouldGray && !autoAppliedBwForApp {
        forceGrayFn?(true)
        autoAppliedBwForApp = true
      } else if !shouldGray && autoAppliedBwForApp {
        forceGrayFn?(false)
        autoAppliedBwForApp = false
      }
    } else if alwaysBw {
      autoAppliedBwForApp = false
    }

    // 2. Temporary unlocks check
    let nowMs = Date().timeIntervalSince1970 * 1000
    if let unlocks = prefs.dictionary(forKey: "fg_mac_temp_unlocks") as? [String: Double],
       let untilMs = unlocks[pkg],
       untilMs > nowMs {
      return
    }

    // 3. Explicit blocklist & game timer checks
    let blocked = Set(prefs.stringArray(forKey: "fg_mac_blocked") ?? [])
    let games = Set(prefs.stringArray(forKey: "fg_mac_games") ?? [])
    let weekendsOnly = prefs.bool(forKey: "fg_mac_weekends")
    let limitMins = prefs.object(forKey: "fg_mac_game_limit") as? Int ?? 30

    var reason: String? = nil
    if blocked.contains(pkg) {
      reason = "blocked"
    } else if isMacGameBundle(pkg, registered: games) {
      let weekday = Calendar.current.component(.weekday, from: Date())
      let isWeekend = weekday == 1 || weekday == 7
      if weekendsOnly && !isWeekend {
        reason = "weekend_only"
      } else if limitMins > 0 {
        let usage = prefs.dictionary(forKey: todayKey()) as? [String: Int] ?? [:]
        var gameSecs = 0
        for (p, secs) in usage where isMacGameBundle(p, registered: games) {
          gameSecs += secs
        }
        if (gameSecs / 60) >= limitMins {
          reason = "game_limit"
        }
      }
    }

    guard let blockReason = reason else { return }

    let now = Date()
    if lastTriggerPkg == pkg && now.timeIntervalSince(lastTriggerAt) < 2.0 {
      return
    }
    lastTriggerPkg = pkg
    lastTriggerAt = now

    app.hide()
    NSApp.activate(ignoringOtherApps: true)
    self.makeKeyAndOrderFront(nil)

    let eventPayload = "\(pkg)|\(blockReason)"
    prefs.set(eventPayload, forKey: "fg_mac_pending_block")
    blockerChannel?.invokeMethod("onBlockedAppAttempt", arguments: eventPayload)
  }

  private func applyMacGrayscale(enabled: Bool) -> [String: Any] {
    guard macGrayscaleSupported, let force = forceGrayFn, let uses = usesGrayFn else {
      return ["applied": false, "permissionGranted": false, "enabled": false]
    }
    force(enabled)
    return [
      "applied": true,
      "permissionGranted": true,
      "enabled": uses(),
    ]
  }

  private func queryInstalledMacApps(includeSystem: Bool) -> [[String: Any]] {
    let fm = FileManager.default
    var searchDirs = [
      URL(fileURLWithPath: "/Applications"),
      fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]
    if includeSystem {
      searchDirs.append(URL(fileURLWithPath: "/System/Applications"))
      searchDirs.append(URL(fileURLWithPath: "/System/Applications/Utilities"))
    }

    let selfBundle = Bundle.main.bundleIdentifier ?? "com.example.anchor"
    var seen = Set<String>()
    var results: [[String: Any]] = []

    for dir in searchDirs {
      guard let entries = try? fm.contentsOfDirectory(
        at: dir,
        includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles]
      ) else { continue }
      for url in entries where url.pathExtension == "app" {
        guard let bundle = Bundle(url: url),
              let pkg = bundle.bundleIdentifier,
              pkg != selfBundle,
              seen.insert(pkg).inserted else { continue }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
          ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
          ?? url.deletingPathExtension().lastPathComponent
        let category = (bundle.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String) ?? ""
        let isSystem = url.path.hasPrefix("/System/")
        let isGame = category.contains("games") || isMacGameBundle(pkg, registered: [])
        results.append([
          "packageName": pkg,
          "label": name,
          "isSystem": isSystem,
          "isGame": isGame,
        ])
      }
    }

    results.sort {
      (($0["label"] as? String) ?? "").lowercased() < (($1["label"] as? String) ?? "").lowercased()
    }
    return results
  }

  private func loadMacAppIconPng(bundleId: String) -> FlutterStandardTypedData? {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
      return nil
    }
    let icon = NSWorkspace.shared.icon(forFile: url.path)
    let size = NSSize(width: 72, height: 72)
    let resized = NSImage(size: size)
    resized.lockFocus()
    icon.draw(in: NSRect(origin: .zero, size: size))
    resized.unlockFocus()
    guard let tiff = resized.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
      return nil
    }
    return FlutterStandardTypedData(bytes: png)
  }

  private func launchMacApp(bundleId: String) -> Bool {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
      return false
    }
    let config = NSWorkspace.OpenConfiguration()
    NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
    return true
  }

  private func openQuickMacApp(kind: String) -> Bool {
    let targetBundle: String
    switch kind {
    case "phone":
      targetBundle = "com.apple.FaceTime"
    case "messages":
      targetBundle = "com.apple.MobileSMS"
    case "camera":
      targetBundle = "com.apple.PhotoBooth"
    default:
      return false
    }
    return launchMacApp(bundleId: targetBundle)
  }

  private func readBatteryInfo() -> (level: Int, charging: Bool) {
    guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
      return (-1, false)
    }
    for ps in list {
      if let info = IOPSGetPowerSourceDescription(snapshot, ps)?.takeUnretainedValue() as? [String: Any] {
        let cap = info[kIOPSCurrentCapacityKey as String] as? Int ?? -1
        let maxCap = info[kIOPSMaxCapacityKey as String] as? Int ?? 100
        let charging = (info[kIOPSIsChargingKey as String] as? Bool) ?? false
        let pct = (cap >= 0 && maxCap > 0) ? min(100, (cap * 100) / maxCap) : cap
        return (pct, charging)
      }
    }
    return (-1, false)
  }

  private func readRamMb() -> (freeMb: Int, totalMb: Int) {
    let totalMb = Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    let kerr = withUnsafeMutablePointer(to: &stats) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
      }
    }
    if kerr == KERN_SUCCESS {
      var pageSize: vm_size_t = 0
      host_page_size(mach_host_self(), &pageSize)
      let availPages = UInt64(stats.free_count) + UInt64(stats.inactive_count)
      let freeMb = Int((availPages * UInt64(pageSize)) / (1024 * 1024))
      return (freeMb, totalMb)
    }
    return (totalMb / 2, totalMb)
  }

  private func readDiskGb() -> (freeGb: Double, totalGb: Double) {
    let home = FileManager.default.homeDirectoryForCurrentUser
    if let vals = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
      let freeBytes = Double(vals.volumeAvailableCapacityForImportantUsage ?? 0)
      let totalBytes = Double(vals.volumeTotalCapacity ?? 0)
      return (
        ((freeBytes / 1_073_741_824.0) * 10).rounded() / 10,
        ((totalBytes / 1_073_741_824.0) * 10).rounded() / 10
      )
    }
    return (0.0, 0.0)
  }

  private func readMacSystemStatus() -> [String: Any] {
    let bat = readBatteryInfo()
    let ram = readRamMb()
    return [
      "batteryLevel": bat.level,
      "isCharging": bat.charging,
      "isDefaultLauncher": false,
      "networkType": currentNetworkType,
      "freeRamMb": ram.freeMb,
      "batteryTempC": 0.0,
    ]
  }

  private func readMacOptimizationReport() -> [String: Any] {
    let ram = readRamMb()
    let disk = readDiskGb()
    let bat = readBatteryInfo()
    let grayEnabled = usesGrayFn?() ?? false
    return [
      "freeRamMb": ram.freeMb,
      "totalRamMb": ram.totalMb,
      "lowMemory": false,
      "freeStorageGb": disk.freeGb,
      "totalStorageGb": disk.totalGb,
      "batteryLevel": bat.level,
      "isCharging": bat.charging,
      "batteryTempC": 0.0,
      "powerSaveMode": ProcessInfo.processInfo.isLowPowerModeEnabled,
      "anchorBatteryUnrestricted": true,
      "systemGrayscaleEnabled": grayEnabled,
      "writeSecureSettingsGranted": macGrayscaleSupported,
      "usagePermission": true,
      "networkType": currentNetworkType,
      "bgmiInstalled": false,
      "geminiInstalled": true,
    ]
  }

  private func openMacSystemSettings(target: String) -> Bool {
    let urlString: String
    switch target {
    case "grayscale":
      urlString = "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Seeing_Display"
    case "battery_saver", "battery_optimization":
      urlString = "x-apple.systempreferences:com.apple.Battery-Settings.extension"
    case "display":
      urlString = "x-apple.systempreferences:com.apple.Displays-Settings.extension"
    case "storage":
      urlString = "x-apple.systempreferences:com.apple.settings.Storage"
    default:
      urlString = "x-apple.systempreferences:"
    }
    if let url = URL(string: urlString) {
      return NSWorkspace.shared.open(url)
    }
    return false
  }

  private func launchUrlExists(_ str: String) -> Bool {
    URL(string: str) != nil
  }

  private func openGeminiWeb(prompt: String) -> Bool {
    let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
    let urlStr = trimmed.isEmpty
      ? "https://gemini.google.com"
      : "https://gemini.google.com/app?q=\(encoded)"
    return openExternalUrl(urlStr)
  }

  private func revealInFinder(path: String) -> Bool {
    let clean = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty else { return false }
    let url = URL(fileURLWithPath: clean)
    if FileManager.default.fileExists(atPath: clean) {
      NSWorkspace.shared.activateFileViewerSelecting([url])
      return true
    }
    return false
  }

  private func openExternalUrl(_ rawUrl: String) -> Bool {
    let clean = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: clean) else { return false }
    return NSWorkspace.shared.open(url)
  }
}
