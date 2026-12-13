import Foundation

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
    private var fileDescriptor: Int32 = -1
    private var dispatchSource: DispatchSourceFileSystemObject?
    private var pollTimer: DispatchSourceTimer?
    private var currentOffset: UInt64 = 0
    private var watchedURL: URL

    public var onEvents: (@Sendable ([LogEventOutput]) -> Void)?
    public var onStatusChanged: (@Sendable (LogWatcherStatus) -> Void)?

    public init(logURL: URL = ArenaPaths.defaultPlayerLogURL) {
        self.watchedURL = logURL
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
            currentOffset = 0
            parser.reset()
        }

        guard fileSize > currentOffset else { return }
        guard let handle = try? FileHandle(forReadingFrom: watchedURL) else { return }
        defer { try? handle.close() }

        do {
            try handle.seek(toOffset: currentOffset)
            let data = try handle.readToEnd() ?? Data()
            currentOffset += UInt64(data.count)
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
