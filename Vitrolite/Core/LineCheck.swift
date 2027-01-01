import Foundation

/// Which lines have live times that stopped changing. On 1 January 2027 the TTC kept answering for Line 6 with the same
/// minutes for half an hour. Nobody who opens the app for ten seconds can see that, so a job in this repo
/// (live-lines.yml) watches every line and publishes the answer, and the app reads it before showing any time.
actor LineCheck {
    typealias Lines = Set<TransitLine>
    /// Used by a phone that never got an answer. Line 6 was stuck when this was written; the published file can clear it.
    static let unknown: Lines = [.six]

    private let file: URL?
    private let patience: TimeInterval, life: TimeInterval, retry: TimeInterval
    private var known: Lines
    private var due = Date.distantPast
    private var running: Task<Void, Never>?

    /// - Parameters:
    ///   - file: where the last answer is kept between launches.
    ///   - patience: seconds to hold back train times for an answer before using the last one.
    ///   - life: seconds an answer lasts. GitHub's own copy can be five minutes old.
    ///   - retry: seconds before asking again after a failure.
    init(file: URL?, patience: TimeInterval = 4, life: TimeInterval = 300, retry: TimeInterval = 60) {
        self.file = file
        self.patience = patience
        self.life = life
        self.retry = retry
        known = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? Self.read($0) } ?? Self.unknown
    }

    /// Never asks. For tests about something else.
    init(always lines: Lines) {
        (file, patience, life, retry, known, due) = (nil, 0, 0, 0, lines, .distantFuture)
    }

    static var standardFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("live-lines.json")
    }

    /// `{"stopped":["6"]}`. A line this version does not know is skipped. Anything else unexpected is an error, never "all fine".
    static func read(_ data: Data) throws -> Lines {
        struct File: Decodable { let stopped: [String] }
        return Set(try JSONDecoder().decode(File.self, from: data).stopped.compactMap(TransitLine.init))
    }

    func stopped(ask: @escaping @Sendable () async throws -> Data) async -> Lines {
        if Date() >= due, running == nil { running = Task { await self.refresh(ask) } }
        await running?.value
        return known
    }

    private func refresh(_ ask: @escaping @Sendable () async throws -> Data) async {
        let wait = patience
        let data = await withTaskGroup(of: Data?.self) { group in
            group.addTask { try? await ask() }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        if let data, let lines = try? Self.read(data) {
            known = lines
            due = Date().addingTimeInterval(life)
            if let file {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
            }
        } else {
            due = Date().addingTimeInterval(retry)
        }
        running = nil
    }
}
