import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// Owns all subprocess and file-watch interaction with git-repo-tracker-cli and
// the optional git-repo-tracker Fyne GUI. Every command passes argv vectors so
// repository paths and branch names never pass through shell interpolation.
Item {
  id: root

  property var settings: ({})
  property bool panelOpen: false
  property var strings: null

  readonly property string homeDir: Quickshell.env("HOME") || ""
  readonly property string xdgConfigHome: Quickshell.env("XDG_CONFIG_HOME") || (homeDir + "/.config")
  readonly property string xdgCacheHome: Quickshell.env("XDG_CACHE_HOME") || (homeDir + "/.cache")

  property string cliPath: ""
  property string appPath: ""
  property bool cliChecked: false
  readonly property bool cliInstalled: cliPath !== ""
  readonly property bool appInstalled: appPath !== ""

  property bool loading: true
  property bool refreshing: false
  property bool updatingAll: false
  property var repos: []
  property var roots: []
  property int total: 0
  property int behind: 0
  property int dirtyCount: 0
  property int errorCount: 0
  property int configLocalRefreshSec: 30
  property int configFetchIntervalMin: 30
  property string configPath: Quickshell.env("GIT_REPO_TRACKER_CONFIG") || (xdgConfigHome + "/git-repo-tracker/config.yaml")
  property string cachePath: Quickshell.env("GIT_REPO_TRACKER_CACHE") || (xdgCacheHome + "/git-repo-tracker/state.json")
  property string lastError: ""
  property string actionStatus: ""
  property double lastUpdatedMs: 0

  // Per-path state maps (reassigned on change so QML bindings update).
  property var detailsByPath: ({})
  property var pullingPaths: ({})
  property string _activePullPath: ""
  property var _pullQueue: []
  property string _activeDetailPath: ""
  property string _pendingDetailPath: ""
  property string _activeKeepFreshPath: ""

  property bool _queuedStatus: false
  property bool _queuedRefresh: false
  property bool _queuedFetch: false
  property bool _didInitialRefresh: false

  readonly property int resolveTimeoutMs: 5000
  readonly property int statusCachedTimeoutMs: 10000
  readonly property int statusRefreshTimeoutMs: 30000
  readonly property int statusFetchTimeoutMs: 90000
  readonly property int detailsTimeoutMs: 15000
  readonly property int pullTimeoutMs: 60000
  readonly property int keepFreshTimeoutMs: 15000
  readonly property int updateAllTimeoutMs: 120000

  readonly property bool autoFetchEnabled: boolSetting("autoFetch", true)
  readonly property int refreshOverrideSec: intSetting("refreshIntervalSec", 0, 0, 3600)
  readonly property int effectiveLocalRefreshSec: refreshOverrideSec > 0
    ? Math.max(5, refreshOverrideSec)
    : Model.clampInt(configLocalRefreshSec, 5, 3600, 30)
  readonly property int effectiveFetchIntervalMin: Model.clampInt(configFetchIntervalMin, 1, 1440, 30)

  function tr(key, fallback) {
    if (!strings) return fallback
    var v = strings.t(key)
    return v === key ? fallback : v
  }

  function tn(key, count, one, other) {
    if (!strings) return count === 1 ? one : other
    var v = strings.tn(key, count)
    return v === key ? (count === 1 ? one : other) : v
  }

  function setting(name, fallback) {
    var value = settings ? settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function boolSetting(name, fallback) {
    var v = setting(name, fallback)
    if (typeof v === "boolean") return v
    if (typeof v === "string") return v.toLowerCase() !== "false" && v !== "0"
    return !!fallback
  }

  function intSetting(name, fallback, min, max) {
    return Model.clampInt(setting(name, fallback), min, max, fallback)
  }

  function showActionStatus(msg) {
    actionStatus = Model.clampString(msg, 180)
    if (actionStatus !== "") actionStatusTimer.restart()
  }

  function resolveBinaries() {
    if (resolveProc.running) return
    var configuredCli = String(setting("cliPath", "") || "").trim()
    var envCli = String(Quickshell.env("GIT_REPO_TRACKER_CLI") || "").trim()
    var configuredApp = String(setting("appPath", "") || "").trim()
    var envApp = String(Quickshell.env("GIT_REPO_TRACKER_APP") || "").trim()
    resolveProc.start([
      "bash", "-c",
      'find_bin() { ' +
        'for c in "$1" "$2" "$HOME/.local/bin/$3" "$(command -v "$3" 2>/dev/null)"; do ' +
          '[ -n "$c" ] && [ -x "$c" ] && { printf "%s\\n" "$c"; return 0; }; ' +
        'done; printf "\\n"; ' +
      '}; ' +
      'find_bin "$1" "$2" "git-repo-tracker-cli"; ' +
      'find_bin "$3" "$4" "git-repo-tracker"',
      "resolve",
      configuredCli, envCli, configuredApp, envApp
    ], root.resolveTimeoutMs)
  }

  function requestStatus(withRefresh, withFetch) {
    if (!cliInstalled) {
      if (!cliChecked) resolveBinaries()
      return
    }
    if (statusProc.running) {
      _queuedStatus = true
      if (withRefresh) _queuedRefresh = true
      if (withFetch) _queuedFetch = true
      return
    }
    var args = [cliPath, "status", "--json"]
    if (withRefresh || withFetch) args.push("--refresh")
    if (withFetch) args.push("--fetch")
    var timeoutMs = withFetch
      ? root.statusFetchTimeoutMs
      : (withRefresh ? root.statusRefreshTimeoutMs : root.statusCachedTimeoutMs)
    refreshing = true
    statusProc.start(args, timeoutMs)
  }

  function refresh(withFetch) {
    if (!cliInstalled) {
      resolveBinaries()
      return
    }
    lastError = ""
    requestStatus(true, withFetch === true)
  }

  function applyStatus(raw) {
    var parsed = Model.parseStatus(raw)
    if (!parsed.ok) {
      lastError = tr("error.parseStatus", "Failed to parse repository status")
      loading = false
      return
    }
    repos = parsed.repos
    roots = parsed.roots
    total = parsed.total
    behind = parsed.behind
    dirtyCount = parsed.dirty
    errorCount = parsed.errors
    configLocalRefreshSec = parsed.localRefreshSeconds
    configFetchIntervalMin = parsed.fetchIntervalMinutes
    if (parsed.configPath !== "") configPath = parsed.configPath
    if (parsed.cachePath !== "") cachePath = parsed.cachePath
    lastError = ""
    loading = false
    lastUpdatedMs = Date.now()
    pruneDetails(parsed.repos)

    if (!_didInitialRefresh && parsed.total === 0) {
      _didInitialRefresh = true
      requestStatus(true, false)
    } else {
      _didInitialRefresh = true
    }
  }

  function pruneDetails(liveRepos) {
    var live = Object.create(null)
    for (var i = 0; i < liveRepos.length; i++) live[liveRepos[i].path] = true
    var next = {}
    var changed = false
    for (var path in detailsByPath) {
      if (live[path]) next[path] = detailsByPath[path]
      else changed = true
    }
    if (changed) detailsByPath = next
  }

  function invalidateDetail(path) {
    if (!path || !detailsByPath[path]) return
    var next = {}
    for (var k in detailsByPath) {
      if (k !== path) next[k] = detailsByPath[k]
    }
    detailsByPath = next
  }

  function ensureDetails(path) {
    if (!cliInstalled || !path) return
    var current = detailsByPath[path]
    if (current && (current.loading || current.detail)) return
    setDetailState(path, { loading: true, detail: null, error: "" })
    if (detailsProc.running) {
      _pendingDetailPath = path
      return
    }
    startDetailFetch(path)
  }

  function startDetailFetch(path) {
    _activeDetailPath = path
    detailsProc.start([cliPath, "details", path], root.detailsTimeoutMs)
  }

  function setDetailState(path, stateObj) {
    var next = {}
    for (var k in detailsByPath) next[k] = detailsByPath[k]
    next[path] = stateObj
    detailsByPath = next
  }

  function setPulling(path, active) {
    var next = {}
    for (var k in pullingPaths) next[k] = pullingPaths[k]
    if (active) next[path] = true
    else delete next[path]
    pullingPaths = next
  }

  function isPulling(path) {
    return pullingPaths[path] === true
  }

  function pullRepo(path) {
    if (!cliInstalled || !path || isPulling(path)) return
    lastError = ""
    setPulling(path, true)
    invalidateDetail(path)
    if (pullProc.running) {
      if (_pullQueue.indexOf(path) === -1) _pullQueue.push(path)
      return
    }
    startPull(path)
  }

  function startPull(path) {
    _activePullPath = path
    pullProc.start([cliPath, "pull", path], root.pullTimeoutMs)
  }

  function toggleKeepFresh(path) {
    if (!cliInstalled || !path || keepFreshProc.running) return
    lastError = ""
    _activeKeepFreshPath = path
    keepFreshProc.start([cliPath, "keep-fresh", "--json", path, "toggle"], root.keepFreshTimeoutMs)
  }

  function updateAll() {
    if (!cliInstalled || updatingAll || updateAllProc.running) return
    lastError = ""
    updatingAll = true
    updateAllProc.start([cliPath, "update-all", "--json"], root.updateAllTimeoutMs)
  }

  function openRepo(path) {
    if (!cliInstalled || !path) return
    Util.execArgv([cliPath, "open", String(path)])
  }

  function openSettings() {
    if (appInstalled) {
      Util.execArgv([appPath, "--settings", "--no-tray"])
      return
    }
    openConfig()
  }

  function openFullApp() {
    if (!appInstalled) return
    Util.execArgv([appPath, "--no-tray"])
  }

  function openConfig() {
    if (!configPath) return
    Util.execArgv(["omarchy-launch-editor", configPath])
  }

  function sendNotification(summary, urgent) {
    var argv = ["omarchy-notification-send"]
    if (urgent) argv.push("-u", "critical")
    argv.push(Model.plainText(tr("title", "Git Repo Tracker"), 80), Model.notificationBody(summary))
    Util.execArgv(argv)
  }

  Component.onCompleted: resolveBinaries()

  onPanelOpenChanged: {
    if (panelOpen) {
      if (!cliInstalled) resolveBinaries()
      else requestStatus(true, false)
    }
  }

  // Watch state.json so updates made by the Fyne app or another CLI invocation
  // appear immediately without waiting for the local poll timer.
  FileView {
    id: cacheWatcher
    path: root.cachePath
    watchChanges: true
    preload: false
    printErrors: false
    onFileChanged: {
      if (!statusProc.running && !updateAllProc.running && !pullProc.running) {
        cacheDebounce.restart()
      }
    }
  }

  // Watch config.yaml so changes saved from Settings or an editor rescan right away.
  FileView {
    id: configWatcher
    path: root.configPath
    watchChanges: true
    preload: false
    printErrors: false
    onFileChanged: configDebounce.restart()
  }

  Timer {
    id: cacheDebounce
    interval: 350
    repeat: false
    onTriggered: root.requestStatus(false, false)
  }

  Timer {
    id: configDebounce
    interval: 400
    repeat: false
    onTriggered: root.requestStatus(true, false)
  }

  Timer {
    id: localRefreshTimer
    interval: root.effectiveLocalRefreshSec * 1000
    repeat: true
    running: root.cliInstalled
    onTriggered: root.requestStatus(true, false)
  }

  Timer {
    id: remoteFetchTimer
    interval: root.effectiveFetchIntervalMin * 60 * 1000
    repeat: true
    running: root.cliInstalled && root.autoFetchEnabled
    onTriggered: root.requestStatus(true, true)
  }

  Timer {
    id: actionStatusTimer
    interval: 4000
    repeat: false
    onTriggered: root.actionStatus = ""
  }

  BoundedProcess {
    id: resolveProc
    maxStdoutChars: Model.MAX_RESOLVE_BYTES
    maxStderrChars: Model.MAX_STDERR_CHARS
    timeoutMs: root.resolveTimeoutMs
    onCompleted: function(ok, exitCode, out, err, failureReason) {
      if (!ok) {
        root.cliChecked = true
        root.loading = false
        if (failureReason === "timeout") {
          root.lastError = root.tr("error.resolveTimeout", "Binary lookup timed out")
        } else {
          root.lastError = Model.clampString(err.trim() || root.tr("error.resolveFailed", "Binary lookup failed"), 180)
        }
        return
      }
      var lines = String(out || "").split("\n")
      root.cliPath = String(lines[0] || "").trim()
      root.appPath = String(lines[1] || "").trim()
      root.cliChecked = true
      if (root.cliInstalled) {
        root.lastError = ""
        root.requestStatus(false, false)
      } else {
        root.loading = false
      }
    }
  }

  BoundedProcess {
    id: statusProc
    maxStdoutChars: Model.MAX_STATUS_BYTES
    maxStderrChars: Model.MAX_STDERR_CHARS
    timeoutMs: root.statusRefreshTimeoutMs
    onCompleted: function(ok, exitCode, out, err, failureReason) {
      root.refreshing = false
      var trimmedErr = String(err || "").trim()
      if (ok) {
        root.applyStatus(out)
      } else if (failureReason === "timeout") {
        root.loading = false
        root.lastError = root.tr("error.statusTimeout", "Status command timed out")
      } else if (failureReason === "tooLarge") {
        root.loading = false
        root.lastError = root.tr("error.statusTooLarge", "Status output exceeded size limit")
      } else if (failureReason === "startFailed") {
        root.loading = false
        root.lastError = root.tr("error.statusStartFailed", "Failed to start git-repo-tracker-cli")
      } else {
        root.loading = false
        root.lastError = Model.clampString(trimmedErr || root.tr("error.statusFailed", "Status command failed"), 180)
      }

      if (failureReason !== "") {
        root._queuedStatus = false
        root._queuedRefresh = false
        root._queuedFetch = false
        return
      }

      if (root._queuedStatus) {
        var r = root._queuedRefresh
        var f = root._queuedFetch
        root._queuedStatus = false
        root._queuedRefresh = false
        root._queuedFetch = false
        root.requestStatus(r, f)
      }
    }
  }

  BoundedProcess {
    id: detailsProc
    maxStdoutChars: Model.MAX_DETAILS_BYTES
    maxStderrChars: Model.MAX_STDERR_CHARS
    timeoutMs: root.detailsTimeoutMs
    onCompleted: function(ok, exitCode, out, err, failureReason) {
      var path = root._activeDetailPath
      root._activeDetailPath = ""
      var trimmedErr = String(err || "").trim()
      if (path !== "") {
        var parsed = ok ? Model.parseDetails(out) : null
        if (parsed) {
          root.setDetailState(path, { loading: false, detail: parsed, error: "" })
        } else {
          var detailErr = trimmedErr || root.tr("detail.loadFailed", "Failed to load details")
          if (failureReason === "timeout") detailErr = root.tr("detail.timeout", "Loading commit details timed out")
          else if (failureReason === "tooLarge") detailErr = root.tr("detail.tooLarge", "Commit details exceeded size limit")
          root.setDetailState(path, {
            loading: false,
            detail: null,
            error: Model.clampString(detailErr, 180)
          })
        }
      }
      if (root._pendingDetailPath !== "") {
        var next = root._pendingDetailPath
        root._pendingDetailPath = ""
        root.startDetailFetch(next)
      }
    }
  }

  BoundedProcess {
    id: pullProc
    maxStdoutChars: Model.MAX_ACTION_OUTPUT_CHARS
    maxStderrChars: Model.MAX_STDERR_CHARS
    abortOnStdoutOverflow: false
    timeoutMs: root.pullTimeoutMs
    onCompleted: function(ok, exitCode, out, err, failureReason) {
      var path = root._activePullPath
      root._activePullPath = ""
      if (path !== "") root.setPulling(path, false)
      if (failureReason === "timeout") {
        root.lastError = root.tr("error.pullTimeout", "Pull timed out")
      } else if (failureReason === "startFailed") {
        root.lastError = root.tr("error.statusStartFailed", "Failed to start git-repo-tracker-cli")
      } else if (!ok) {
        var pullErr = String(err || out || "").trim()
        if (pullErr !== "") {
          root.lastError = Model.clampString(root.tr("error.pullFailed", "Pull failed: %1").replace("%1", pullErr), 200)
        }
      }
      if (root._pullQueue.length > 0) {
        var next = root._pullQueue.shift()
        root.startPull(next)
      } else {
        root.requestStatus(true, false)
      }
    }
  }

  BoundedProcess {
    id: keepFreshProc
    maxStdoutChars: Model.MAX_KEEP_FRESH_BYTES
    maxStderrChars: Model.MAX_STDERR_CHARS
    timeoutMs: root.keepFreshTimeoutMs
    onCompleted: function(ok, exitCode, out, err, failureReason) {
      root._activeKeepFreshPath = ""
      if (failureReason === "timeout") {
        root.lastError = root.tr("error.keepFreshTimeout", "Keep-fresh toggle timed out")
        return
      }
      if (failureReason === "tooLarge") {
        root.lastError = root.tr("error.keepFreshTooLarge", "Keep-fresh output exceeded size limit")
        return
      }
      if (failureReason === "startFailed") {
        root.lastError = root.tr("error.statusStartFailed", "Failed to start git-repo-tracker-cli")
        return
      }
      if (!ok) {
        var kfErr = String(err || out || "").trim() || String(exitCode)
        root.lastError = Model.clampString(root.tr("error.keepFreshFailed", "Keep-fresh toggle failed: %1").replace("%1", kfErr), 200)
        return
      }
      var parsed = Model.parseKeepFresh(out)
      root.requestStatus(false, parsed.ok && parsed.keepFresh && root.autoFetchEnabled)
    }
  }

  BoundedProcess {
    id: updateAllProc
    maxStdoutChars: Model.MAX_UPDATE_ALL_BYTES
    maxStderrChars: Model.MAX_STDERR_CHARS
    timeoutMs: root.updateAllTimeoutMs
    onCompleted: function(ok, exitCode, out, err, failureReason) {
      root.updatingAll = false
      var summary = ""
      if (failureReason === "timeout") {
        summary = root.tr("notify.updateTimeout", "Update all timed out")
      } else if (failureReason === "tooLarge") {
        summary = root.tr("notify.updateTooLarge", "Update all output exceeded size limit")
      } else if (failureReason === "startFailed") {
        summary = root.tr("error.statusStartFailed", "Failed to start git-repo-tracker-cli")
      } else {
        summary = Model.formatUpdateAllSummary(
          ok,
          out,
          String(err || "").trim(),
          function(k, fb) { return root.tr(k, fb) },
          function(k, n, one, other) { return root.tn(k, n, one, other) },
          function(v) { return Commons.I18n.formatNumber(v) }
        )
      }
      root.showActionStatus(summary)
      root.sendNotification(summary, !ok)
      root.detailsByPath = ({})
      root.requestStatus(true, false)
    }
  }
}
