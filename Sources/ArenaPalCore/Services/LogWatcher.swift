import Foundation

public struct LogArchiveSummary: Equatable, Sendable {
    public let directoryURL: URL
    public let fileCount: Int
    public let totalSizeBytes: Int64

    public init(directoryURL: URL, fileCount: Int, totalSizeBytes: Int64) {
        self.directoryURL = directoryURL
        self.fileCount = fileCount
        self.totalSizeBytes = totalSizeBytes
    }
}

/// Appends raw MTGA `Player.log` bytes to daily archive files (`Player-yyyy-MM-dd.log`)
/// so historical log data is preserved even after MTG Arena rotates or overwrites `Player.log`.
public final class LogArchiver: @unchecked Sendable {
    private struct ArchiveState: Codable {
        var sourcePrefix: Data
        var archivedOffset: UInt64
    }

    private static let prefixLength = 256

    public let archiveDirectoryURL: URL
    private let stateURL: URL
    private var state: ArchiveState?

    public init(archiveDirectoryURL: URL = ArenaPaths.defaultLogArchiveDirectoryURL) {
        self.archiveDirectoryURL = archiveDirectoryURL
        self.stateURL = archiveDirectoryURL.appendingPathComponent(".archive-state.json")
        self.state = Self.loadState(from: stateURL)
    }

    public func archiveBytes(
        _ data: Data,
        from sourceURL: URL,
        chunkStartOffset: UInt64,
        date: Date = Date()
    ) {
        guard !data.isEmpty else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: archiveDirectoryURL, withIntermediateDirectories: true)

        let currentPrefix = Self.readPrefix(of: sourceURL, maxBytes: Self.prefixLength)
        let chunkEndOffset = chunkStartOffset + UInt64(data.count)

        let isSameSession: Bool
        if let existing = state {
            if existing.sourcePrefix == currentPrefix {
                isSameSession = true
            } else if existing.sourcePrefix.count < Self.prefixLength && currentPrefix.starts(with: existing.sourcePrefix) {
                isSameSession = true
            } else {
                isSameSession = false
            }
        } else {
            isSameSession = false
        }

        let sliceToWrite: Data
        if let existing = state, isSameSession, chunkStartOffset < existing.archivedOffset {
            if chunkEndOffset <= existing.archivedOffset {
                return
            }
            let skipCount = Int(existing.archivedOffset - chunkStartOffset)
            guard skipCount >= 0, skipCount < data.count else { return }
            sliceToWrite = data.subdata(in: skipCount..<data.count)
        } else {
            sliceToWrite = data
        }

        appendRawData(sliceToWrite, date: date)
        let newState = ArchiveState(sourcePrefix: currentPrefix, archivedOffset: chunkEndOffset)
        state = newState
        saveState(newState)
    }

    public func recordRotation(reason: String, date: Date = Date()) {
        let fm = FileManager.default
        try? fm.createDirectory(at: archiveDirectoryURL, withIntermediateDirectories: true)
        let iso = ISO8601DateFormatter().string(from: date)
        let marker = "\n# --- ArenaPal: \(reason) at \(iso) ---\n"
        if let data = marker.data(using: .utf8) {
            appendRawData(data, date: date)
        }
        state = nil
        try? fm.removeItem(at: stateURL)
    }

    public func fetchSummary() -> LogArchiveSummary {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: archiveDirectoryURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return LogArchiveSummary(directoryURL: archiveDirectoryURL, fileCount: 0, totalSizeBytes: 0)
        }
        let logFiles = urls.filter { $0.lastPathComponent.hasPrefix("Player-") && $0.pathExtension == "log" }
        var totalBytes: Int64 = 0
        for url in logFiles {
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
                totalBytes += Int64(size)
            }
        }
        return LogArchiveSummary(
            directoryURL: archiveDirectoryURL,
            fileCount: logFiles.count,
            totalSizeBytes: totalBytes
        )
    }

    private func appendRawData(_ data: Data, date: Date) {
        let fileURL = archiveDirectoryURL.appendingPathComponent("Player-\(Self.dateString(for: date)).log")
        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            fm.createFile(atPath: fileURL.path, contents: data)
            return
        }
        guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            // Best-effort archiving should never block live match tracking
        }
    }

    private static func readPrefix(of url: URL, maxBytes: Int) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return Data()
        }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: maxBytes)) ?? Data()
    }

    private static func dateString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func loadState(from url: URL) -> ArchiveState? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ArchiveState.self, from: data)
    }

    private func saveState(_ state: ArchiveState) {
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }
}

public enum LogWatcherStatus: Equatable, Sendable {
    case idle
    case waitingForFile(String)
    case watching(String)
    case error(String)

    public var label: String {
        switch self {
        case .idle: return "Idle"
        case .waitingForFile: return "Waiting for MTGA Player.log"
        case .watching: return "Watching Player.log"
        case .error(let msg): return "Error: \(msg)"
        }
    }
}

/// Incrementally tails MTG Arena's `Player.log` (handling rotation/truncation when MTGA restarts)
/// and emits parsed `LogEventOutput` values.
public final class LogWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.arenapal.logwatcher", qos: .utility)
    private let parser = MTGALogParser()
    private let archiver: LogArchiver?
    private var fileDescriptor: Int32 = -1
    private var dispatchSource: DispatchSourceFileSystemObject?
    private var pollTimer: DispatchSourceTimer?
    private var currentOffset: UInt64 = 0
    private var watchedURL: URL

    public var onEvents: (@Sendable ([LogEventOutput]) -> Void)?
    public var onStatusChanged: (@Sendable (LogWatcherStatus) -> Void)?

    public init(
        logURL: URL = ArenaPaths.defaultPlayerLogURL,
        archiveDirectoryURL: URL? = ArenaPaths.defaultLogArchiveDirectoryURL
    ) {
        self.watchedURL = logURL
        self.archiver = archiveDirectoryURL.map { LogArchiver(archiveDirectoryURL: $0) }
    }

    public func fetchArchiveSummary() -> LogArchiveSummary {
        archiver?.fetchSummary() ?? LogArchiveSummary(
            directoryURL: ArenaPaths.defaultLogArchiveDirectoryURL,
            fileCount: 0,
            totalSizeBytes: 0
        )
    }

    deinit {
        stop()
    }

    public func start(readExistingTail: Bool = true) {
        queue.async { [weak self] in
            self?.internalStart(readExistingTail: readExistingTail)
        }
    }

    public func updateLogURL(_ newURL: URL, readExistingTail: Bool = true) {
        queue.async { [weak self] in
            guard let self else { return }
            self.internalStop()
            self.watchedURL = newURL
            self.currentOffset = 0
            self.parser.reset()
            self.internalStart(readExistingTail: readExistingTail)
        }
    }

    public func stop() {
        queue.async { [weak self] in
            self?.internalStop()
        }
    }

    /// Feeds raw log text directly into the parser (useful for simulation and log imports).
    public func ingestRawText(_ text: String) {
        queue.async { [weak self] in
            guard let self else { return }
            let events = self.parser.feed(text: text)
            if !events.isEmpty {
                self.onEvents?(events)
            }
        }
    }

    private func internalStart(readExistingTail: Bool) {
        attachIfFileExists(readExistingTail: readExistingTail)

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.75)
        timer.setEventHandler { [weak self] in
            self?.checkFileUpdates()
        }
        timer.resume()
        self.pollTimer = timer
    }

    private func internalStop() {
        pollTimer?.cancel()
        pollTimer = nil
        teardownFileSource()
        onStatusChanged?(.idle)
    }

    private func teardownFileSource() {
        dispatchSource?.cancel()
        dispatchSource = nil
        if fileDescriptor >= 0 {
            close(fileDescriptor)
            fileDescriptor = -1
        }
    }

    private func attachIfFileExists(readExistingTail: Bool) {
        let path = watchedURL.path
        guard FileManager.default.fileExists(atPath: path) else {
            onStatusChanged?(.waitingForFile(path))
            return
        }

        let fd = open(path, O_RDONLY | O_EVTONLY)
        guard fd >= 0 else {
            onStatusChanged?(.error("Cannot open \(watchedURL.lastPathComponent)"))
            return
        }
        self.fileDescriptor = fd

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? UInt64) ?? 0
        if readExistingTail {
            // Read up to the last 20 MB on startup so DeckGetDeckLists/Summaries near session start are captured
            currentOffset = fileSize > 20_000_000 ? (fileSize - 20_000_000) : 0
            readNewBytes()
        } else {
            currentOffset = fileSize
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .delete, .rename],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = source.data
            if flags.contains(.delete) || flags.contains(.rename) {
                self.archiver?.recordRotation(reason: "Player.log rotated")
                self.teardownFileSource()
                self.currentOffset = 0
                self.parser.reset()
                self.attachIfFileExists(readExistingTail: true)
            } else {
                self.readNewBytes()
            }
        }
        source.resume()
        self.dispatchSource = source
        onStatusChanged?(.watching(path))
    }

    private func checkFileUpdates() {
        let path = watchedURL.path
        if fileDescriptor < 0 {
            if FileManager.default.fileExists(atPath: path) {
                attachIfFileExists(readExistingTail: true)
            }
            return
        }
        readNewBytes()
    }

    private func readNewBytes() {
        let path = watchedURL.path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let fileSize = attrs[.size] as? UInt64 else {
            return
        }

        // Handle log truncation (MTGA restarts and overwrites Player.log)
        if fileSize < currentOffset {
            archiver?.recordRotation(reason: "Player.log truncated")
            currentOffset = 0
            parser.reset()
        }

        guard fileSize > currentOffset else { return }
        guard let handle = try? FileHandle(forReadingFrom: watchedURL) else { return }
        defer { try? handle.close() }

        do {
            let chunkStartOffset = currentOffset
            try handle.seek(toOffset: chunkStartOffset)
            let data = try handle.readToEnd() ?? Data()
            currentOffset += UInt64(data.count)
            archiver?.archiveBytes(data, from: watchedURL, chunkStartOffset: chunkStartOffset)
            if let chunk = String(data: data, encoding: .utf8), !chunk.isEmpty {
                let events = parser.feed(text: chunk)
                if !events.isEmpty {
                    onEvents?(events)
                }
            }
        } catch {
            onStatusChanged?(.error(error.localizedDescription))
        }
    }
}
