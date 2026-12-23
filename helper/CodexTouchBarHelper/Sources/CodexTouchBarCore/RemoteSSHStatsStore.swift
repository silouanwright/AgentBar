import Darwin
import Foundation

public struct RemoteUsageDelta: Equatable, Codable {
    public var todayTokens: Int
    public var yesterdayTokens: Int
    public var cumulativeTokens: Int
    public var todayMessages: Int
    public var hostCount: Int

    public init(
        todayTokens: Int = 0,
        yesterdayTokens: Int = 0,
        cumulativeTokens: Int = 0,
        todayMessages: Int = 0,
        hostCount: Int = 0
    ) {
        self.todayTokens = todayTokens
        self.yesterdayTokens = yesterdayTokens
        self.cumulativeTokens = cumulativeTokens
        self.todayMessages = todayMessages
        self.hostCount = hostCount
    }

    public var isEmpty: Bool {
        todayTokens == 0 && yesterdayTokens == 0 && cumulativeTokens == 0 && todayMessages == 0
    }
}

public struct RemoteHarnessStats: Codable, Equatable {
    public var daily: [String: Int]
    public var dailyMessages: [String: Int]?
    public var total: Int

    public init(daily: [String: Int] = [:], dailyMessages: [String: Int]? = nil, total: Int = 0) {
        self.daily = daily
        self.dailyMessages = dailyMessages
        self.total = total
    }
}

public struct RemoteHostStats: Codable, Equatable {
    public var version: Int?
    public var host: String
    public var updatedAt: Int
    public var antigravity: RemoteHarnessStats?
    public var claude: RemoteHarnessStats?
    public var codex: RemoteHarnessStats?

    public init(
        version: Int? = 1,
        host: String,
        updatedAt: Int,
        antigravity: RemoteHarnessStats? = nil,
        claude: RemoteHarnessStats? = nil,
        codex: RemoteHarnessStats? = nil
    ) {
        self.version = version
        self.host = host
        self.updatedAt = updatedAt
        self.antigravity = antigravity
        self.claude = claude
        self.codex = codex
    }
}

public struct RemoteSSHStatsSnapshot: Codable, Equatable {
    public var hosts: [String: RemoteHostStats]

    public init(hosts: [String: RemoteHostStats] = [:]) {
        self.hosts = hosts
    }

    public func delta(for harness: HarnessID, at now: Date = Date(), calendar: Calendar = .current) -> RemoteUsageDelta {
        let todayKey = dayKey(for: now, calendar: calendar)
        let yesterdayKey = calendar.date(byAdding: .day, value: -1, to: now).map { dayKey(for: $0, calendar: calendar) }
        var today = 0
        var yesterday = 0
        var total = 0
        var messages = 0
        var matchedHosts = 0
        for hostStats in hosts.values {
            let bucket: RemoteHarnessStats?
            switch harness {
            case .antigravity: bucket = hostStats.antigravity
            case .claude: bucket = hostStats.claude
            case .codex: bucket = hostStats.codex
            default: bucket = nil
            }
            guard let bucket else { continue }
            matchedHosts += 1
            today = addingCounts(today, max(0, bucket.daily[todayKey] ?? 0))
            if let yesterdayKey {
                yesterday = addingCounts(yesterday, max(0, bucket.daily[yesterdayKey] ?? 0))
            }
            total = addingCounts(total, max(0, bucket.total))
            messages = addingCounts(messages, max(0, bucket.dailyMessages?[todayKey] ?? 0))
        }
        return RemoteUsageDelta(
            todayTokens: today,
            yesterdayTokens: yesterday,
            cumulativeTokens: total,
            todayMessages: messages,
            hostCount: matchedHosts
        )
    }
}

public extension AntigravityUsageSnapshot {
    func mergingRemoteStats(_ delta: RemoteUsageDelta) -> AntigravityUsageSnapshot {
        guard !delta.isEmpty else { return self }
        var copy = self
        copy.todayTokens = addingCounts(copy.todayTokens ?? 0, delta.todayTokens)
        copy.yesterdayTokens = addingCounts(copy.yesterdayTokens ?? 0, delta.yesterdayTokens)
        copy.cumulativeTokens = addingCounts(copy.cumulativeTokens ?? 0, delta.cumulativeTokens)
        if !copy.statsReady && copy.todayTokens != nil {
            copy.statsReady = true
        }
        return copy
    }
}

public extension ClaudeUsageSnapshot {
    func mergingRemoteStats(_ delta: RemoteUsageDelta) -> ClaudeUsageSnapshot {
        guard !delta.isEmpty else { return self }
        var copy = self
        copy.todayTokens = addingCounts(copy.todayTokens ?? 0, delta.todayTokens)
        copy.yesterdayTokens = addingCounts(copy.yesterdayTokens ?? 0, delta.yesterdayTokens)
        copy.cumulativeTokens = addingCounts(copy.cumulativeTokens ?? 0, delta.cumulativeTokens)
        if delta.todayMessages > 0 {
            copy.todayMessages = addingCounts(copy.todayMessages ?? 0, delta.todayMessages)
        }
        return copy
    }
}

public extension UsageSnapshot {
    func mergingRemoteStats(_ delta: RemoteUsageDelta) -> UsageSnapshot {
        guard tokenUsageSource != "account" else { return self }
        guard delta.yesterdayTokens > 0 || delta.cumulativeTokens > 0 else { return self }
        var copy = self
        if delta.yesterdayTokens > 0 {
            copy.yesterdayTokens = addingCounts(copy.yesterdayTokens ?? 0, delta.yesterdayTokens)
        }
        if delta.cumulativeTokens > 0 {
            let base = copy.cumulativeTokens ?? copy.totalTokens ?? 0
            copy.cumulativeTokens = addingCounts(base, delta.cumulativeTokens)
        }
        return copy
    }
}

public actor RemoteSSHStatsStore {
    private struct AntigravitySSHWindows: Decodable {
        struct Window: Decodable {
            let host: String?
        }
        let windows: [Window]?
    }

    public typealias HostFetcher = @Sendable (String, Set<HarnessID>) async -> RemoteHostStats?

    private static let maxOutputBytes = 1024 * 1024
    private static let pollInterval: TimeInterval = 60
    private static let hostAllowedBytes = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:@-".utf8)

    private let sshWindowsURL: URL
    private let cacheFile: URL
    private let fetcher: HostFetcher
    private var snapshot: RemoteSSHStatsSnapshot
    private var lastAttemptUptime: TimeInterval?
    private var refreshing = false

    public init(
        sshWindowsURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Antigravity/ssh_windows.json"),
        cacheDirectory: URL = UsageStoreConfiguration.defaultCodexHome().appendingPathComponent("touchbar-usage"),
        fetcher: HostFetcher? = nil
    ) {
        self.sshWindowsURL = sshWindowsURL
        self.cacheFile = cacheDirectory.appendingPathComponent("remote-stats-cache.json")
        self.fetcher = fetcher ?? { host, harnesses in await Self.fetchViaSSH(host, harnesses: harnesses) }
        if let data = try? Data(contentsOf: self.cacheFile),
           let decoded = try? JSONDecoder().decode(RemoteSSHStatsSnapshot.self, from: data) {
            self.snapshot = decoded
        } else {
            self.snapshot = RemoteSSHStatsSnapshot()
        }
    }

    public static func isValidHost(_ raw: String) -> Bool {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, host.utf8.count <= 128, !host.hasPrefix("-") else { return false }
        return host.utf8.allSatisfy { hostAllowedBytes.contains($0) }
    }

    public static func discoverHosts(
        configured: [String] = [],
        sshWindowsURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Antigravity/ssh_windows.json")
    ) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        func appendIfValid(_ raw: String?) {
            guard let raw else { return }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isValidHost(trimmed), seen.insert(trimmed).inserted else { return }
            result.append(trimmed)
        }
        if let data = try? Data(contentsOf: sshWindowsURL),
           let parsed = try? JSONDecoder().decode(AntigravitySSHWindows.self, from: data) {
            for window in parsed.windows ?? [] {
                appendIfValid(window.host)
            }
        }
        for host in configured {
            appendIfValid(host)
        }
        return result
    }

    public func cachedSnapshot() -> RemoteSSHStatsSnapshot {
        snapshot
    }

    public func activeHosts(configured: [String]) -> [String] {
        Self.discoverHosts(configured: configured, sshWindowsURL: sshWindowsURL)
    }

    public func refresh(configuredHosts: [String], harnesses: [HarnessID] = [.antigravity, .codex], force: Bool = false) async -> RemoteSSHStatsSnapshot {
        let hosts = Self.discoverHosts(configured: configuredHosts, sshWindowsURL: sshWindowsURL)
        let harnessSet = Set(harnesses)
        guard !hosts.isEmpty, !harnessSet.isEmpty else { return snapshot }
        let uptime = ProcessInfo.processInfo.systemUptime
        if !force, let last = lastAttemptUptime, uptime - last < Self.pollInterval {
            return snapshot
        }
        guard !refreshing else { return snapshot }
        refreshing = true
        lastAttemptUptime = uptime
        defer { refreshing = false }

        let fetcher = self.fetcher
        var updated = false
        await withTaskGroup(of: (String, RemoteHostStats?).self) { group in
            for host in hosts {
                group.addTask { (host, await fetcher(host, harnessSet)) }
            }
            for await (host, result) in group {
                guard !Task.isCancelled, let result else { continue }
                var normalized = result
                normalized.host = host
                if snapshot.hosts[host] != normalized {
                    snapshot.hosts[host] = normalized
                    updated = true
                }
            }
        }
        if updated, let data = try? JSONEncoder().encode(snapshot) {
            try? ZCodeAtomicFile.write(data, to: cacheFile)
        }
        return snapshot
    }

    private static func fetchViaSSH(_ host: String, harnesses: Set<HarnessID>) async -> RemoteHostStats? {
        guard isValidHost(host) else { return nil }
        let sshBinary = "/usr/bin/ssh"
        guard FileManager.default.isExecutableFile(atPath: sshBinary) else { return nil }

        let wantedArg = harnesses.map(\.rawValue).sorted().joined(separator: ",")
        let process = Process()
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: sshBinary)
        process.arguments = [
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=3",
            "-o", "ServerAliveInterval=3",
            "-o", "ServerAliveCountMax=1",
            "-o", "LogLevel=ERROR",
            "--", host, "python3", "-", wantedArg
        ]
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice

        let readHandle = stdoutPipe.fileHandleForReading
        let fd = readHandle.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { return nil }

        do {
            try process.run()
        } catch {
            return nil
        }

        if let scriptData = remoteCollectorScript.data(using: .utf8) {
            try? stdinPipe.fileHandleForWriting.write(contentsOf: scriptData)
        }
        try? stdinPipe.fileHandleForWriting.close()

        defer {
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
            try? readHandle.close()
        }

        let deadline = ProcessInfo.processInfo.systemUptime + 25
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                output.append(contentsOf: buffer.prefix(count))
                guard output.count <= maxOutputBytes else { return nil }
                continue
            }
            if count < 0, errno != EAGAIN, errno != EINTR { return nil }
            if count == 0, !process.isRunning {
                guard process.terminationStatus == 0 else { return nil }
                return try? JSONDecoder().decode(RemoteHostStats.self, from: output)
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return nil
    }

    private static let remoteCollectorScript = #"""
import datetime, json, os, pathlib, socket, subprocess, sys, time
HOME = pathlib.Path.home()
STATE_PATH = HOME / ".cache" / "agentbar-remote-stats-state.json"
MAX_LINE = 4 * 1024 * 1024
def parse_day(ts, mtime):
    if isinstance(ts, str) and ts:
        s = ts.strip()
        if s.endswith("Z"): s = s[:-1] + "+00:00"
        try:
            dt = datetime.datetime.fromisoformat(s)
            if dt.tzinfo is not None: dt = dt.astimezone()
            return dt.strftime("%Y-%m-%d")
        except ValueError:
            pass
    elif isinstance(ts, (int, float)) and ts > 0:
        sec = ts / 1000.0 if ts > 1e12 else ts
        return datetime.datetime.fromtimestamp(sec).astimezone().strftime("%Y-%m-%d")
    return datetime.datetime.fromtimestamp(mtime).astimezone().strftime("%Y-%m-%d")
def load_state():
    try:
        d = json.loads(STATE_PATH.read_text("utf-8"))
        if isinstance(d, dict) and d.get("version") == 1: return d
    except Exception:
        pass
    return {"version": 1, "antigravity": {}, "claude": {"files": {}, "messages": {}}, "codex": {}}
def save_state(state):
    try:
        STATE_PATH.parent.mkdir(parents=True, exist_ok=True)
        tmp = STATE_PATH.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(state, separators=(",", ":")), "utf-8")
        tmp.replace(STATE_PATH)
    except Exception:
        pass
def scan_antigravity(state):
    root = HOME / ".gemini" / "antigravity" / "brain"
    cache = state.setdefault("antigravity", {})
    seen = set()
    if root.is_dir():
        for entry in root.iterdir():
            if not entry.is_dir(): continue
            path = entry / ".system_generated" / "logs" / "transcript.jsonl"
            try: st = path.stat()
            except OSError: continue
            key = str(path); seen.add(key); ident = f"{st.st_dev}:{st.st_ino}"
            cur = cache.get(key)
            if not cur or cur.get("id") != ident or st.st_size < cur.get("offset", 0):
                cur = {"id": ident, "offset": 0, "daily": {}, "total": 0}
            offset = cur["offset"]
            if st.st_size > offset:
                with path.open("rb") as f:
                    f.seek(offset)
                    while True:
                        line = f.readline(MAX_LINE + 1)
                        if not line or not line.endswith(b"\n"): break
                        offset = f.tell()
                        if len(line) > MAX_LINE or b'"PLANNER_RESPONSE"' not in line: continue
                        try: rec = json.loads(line)
                        except Exception: continue
                        if rec.get("type") != "PLANNER_RESPONSE": continue
                        i, o, c = rec.get("input_tokens"), rec.get("output_tokens"), rec.get("cache_read_tokens")
                        if not all(isinstance(v, int) and v >= 0 for v in (i, o, c)): continue
                        tok = i + o + c
                        day = parse_day(rec.get("created_at"), st.st_mtime)
                        cur["daily"][day] = cur["daily"].get(day, 0) + tok
                        cur["total"] += tok
                cur["offset"] = offset
            cache[key] = cur
    for k in list(cache.keys()):
        if k not in seen: cache.pop(k, None)
    daily, total = {}, 0
    for cur in cache.values():
        total += cur.get("total", 0)
        for d, v in cur.get("daily", {}).items(): daily[d] = daily.get(d, 0) + v
    return {"daily": daily, "total": total}
def scan_claude(state):
    root = HOME / ".claude" / "projects"
    cs = state.setdefault("claude", {"files": {}, "messages": {}})
    fc, msgs = cs.setdefault("files", {}), cs.setdefault("messages", {})
    if root.is_dir():
        for dp, _, fns in os.walk(root):
            for name in fns:
                if not name.endswith(".jsonl"): continue
                path = pathlib.Path(dp) / name
                try: st = path.stat()
                except OSError: continue
                key = str(path); ident = f"{st.st_dev}:{st.st_ino}"
                cur = fc.get(key)
                if not cur or cur.get("id") != ident or st.st_size < cur.get("offset", 0):
                    cur = {"id": ident, "offset": 0}
                offset = cur["offset"]
                if st.st_size > offset:
                    with path.open("rb") as f:
                        f.seek(offset)
                        while True:
                            line = f.readline(MAX_LINE + 1)
                            if not line or not line.endswith(b"\n"): break
                            offset = f.tell()
                            if len(line) > MAX_LINE or b'"assistant"' not in line: continue
                            try: rec = json.loads(line)
                            except Exception: continue
                            if rec.get("type") != "assistant": continue
                            m = rec.get("message")
                            if not isinstance(m, dict) or m.get("model") == "<synthetic>": continue
                            u = m.get("usage"); mid = m.get("id") or rec.get("uuid")
                            if not isinstance(u, dict) or not isinstance(mid, str) or not mid: continue
                            vals = [max(0, int(u.get(k) or 0)) for k in ("input_tokens","output_tokens","cache_creation_input_tokens","cache_read_input_tokens")]
                            day = parse_day(rec.get("timestamp"), st.st_mtime)
                            prev = msgs.get(mid)
                            if prev: prev["v"] = [max(a, b) for a, b in zip(prev["v"], vals)]
                            else: msgs[mid] = {"d": day, "v": vals}
                    cur["offset"] = offset
                fc[key] = cur
    daily, dmsgs, total = {}, {}, 0
    for item in msgs.values():
        d = item["d"]; t = sum(item["v"])
        daily[d] = daily.get(d, 0) + t
        dmsgs[d] = dmsgs.get(d, 0) + 1
        total += t
    return {"daily": daily, "dailyMessages": dmsgs, "total": total}
def ingest_codex(lines, mtime, cur):
    for line in lines:
        if len(line) > MAX_LINE or b'"last_token_usage"' not in line: continue
        try:
            ev = json.loads(line)
            tok = ev.get("payload", {}).get("info", {}).get("last_token_usage", {}).get("total_tokens")
        except Exception: continue
        if not isinstance(tok, int) or tok <= 0: continue
        d = parse_day(ev.get("timestamp"), mtime)
        cur["daily"][d] = cur["daily"].get(d, 0) + tok
        cur["total"] += tok
def scan_codex(state):
    root = HOME / ".codex" / "sessions"
    cache = state.setdefault("codex", {})
    cutoff = time.time() - 7 * 86400
    if root.is_dir():
        for dp, _, fns in os.walk(root):
            for name in fns:
                if not (name.endswith(".jsonl") or name.endswith(".jsonl.zst")): continue
                path = pathlib.Path(dp) / name
                try: st = path.stat()
                except OSError: continue
                key = str(path); ident = f"{st.st_dev}:{st.st_ino}"
                if name.endswith(".jsonl.zst"):
                    if st.st_mtime < cutoff and key not in cache: continue
                    cur = cache.get(key)
                    if cur and cur.get("id") == ident and cur.get("size") == st.st_size and cur.get("mtime") == int(st.st_mtime): continue
                    cur = {"id": ident, "size": st.st_size, "mtime": int(st.st_mtime), "daily": {}, "total": 0}
                    try:
                        p = subprocess.Popen(["zstd", "-dc", "--", str(path)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
                        ingest_codex(p.stdout, st.st_mtime, cur)
                        p.wait(timeout=15)
                        if p.returncode == 0: cache[key] = cur
                    except Exception: pass
                    continue
                cur = cache.get(key)
                if not cur or cur.get("id") != ident or st.st_size < cur.get("offset", 0):
                    cur = {"id": ident, "offset": 0, "daily": {}, "total": 0}
                offset = cur["offset"]
                if st.st_size > offset:
                    lines = []
                    with path.open("rb") as f:
                        f.seek(offset)
                        while True:
                            line = f.readline(MAX_LINE + 1)
                            if not line or not line.endswith(b"\n"): break
                            offset = f.tell()
                            lines.append(line)
                    ingest_codex(lines, st.st_mtime, cur)
                    cur["offset"] = offset
                cache[key] = cur
    daily, total = {}, 0
    for cur in cache.values():
        total += cur.get("total", 0)
        for d, v in cur.get("daily", {}).items(): daily[d] = daily.get(d, 0) + v
    return {"daily": daily, "total": total}
wanted = set(sys.argv[1].split(",")) if len(sys.argv) > 1 and sys.argv[1] else {"antigravity", "claude", "codex"}
state = load_state()
out = {"version": 1, "host": socket.gethostname(), "updatedAt": int(time.time()), "antigravity": scan_antigravity(state) if "antigravity" in wanted else None, "claude": scan_claude(state) if "claude" in wanted else None, "codex": scan_codex(state) if "codex" in wanted else None}
save_state(state)
sys.stdout.write(json.dumps(out, separators=(",", ":")) + "\n")
"""#
}
