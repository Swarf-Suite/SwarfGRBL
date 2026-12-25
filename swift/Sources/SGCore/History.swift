// Job history: one record per run of a file (a resume is a run of its own), written by the Mac that ran it and synced
// to the other with the library.

import Foundation

public enum JobOutcome: String, Codable, Sendable {
    /// Ran to the end (in a file group: the bit-change stop after it).
    case done
    /// Stopped part way (Stop, or a reset).
    case stopped
    /// Paused (Z raised) and not resumed in this run; the resume is its own record.
    case paused
    /// An error or alarm ended it.
    case failed
    /// A check-mode run finished.
    case checked
}

public struct JobRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var fileId: String?
    public var fileName: String
    public var group: String?
    /// 1-based file in the group, and how many files it has.
    public var groupFile: Int?
    public var groupFiles: Int?
    /// ms since 1970.
    public var startedAt: Double
    public var endedAt: Double
    /// Running time, without pauses.
    public var seconds: Double
    public var outcome: JobOutcome
    public var startedBy: String?
    /// The Mac with the machine on its USB.
    public var ranOn: String?
    /// A test run's label ("test cut to Z -0.5", "air cut", "check"); nil for a normal cut.
    public var mode: String?
    /// 0-based stream lines: where this run started, and where it ended (the line to resume from when it didn't finish).
    public var fromLine: Int
    public var endLine: Int
    public var totalLines: Int
    public var error: String?
    /// Check mode: how many lines GRBL refused.
    public var checkErrors: Int?

    public init(
        id: String, fileId: String?, fileName: String, group: String? = nil, groupFile: Int? = nil, groupFiles: Int? = nil,
        startedAt: Double, endedAt: Double, seconds: Double, outcome: JobOutcome, startedBy: String? = nil, ranOn: String? = nil,
        mode: String? = nil, fromLine: Int = 0, endLine: Int, totalLines: Int, error: String? = nil, checkErrors: Int? = nil
    ) {
        self.id = id
        self.fileId = fileId
        self.fileName = fileName
        self.group = group
        self.groupFile = groupFile
        self.groupFiles = groupFiles
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.seconds = seconds
        self.outcome = outcome
        self.startedBy = startedBy
        self.ranOn = ranOn
        self.mode = mode
        self.fromLine = fromLine
        self.endLine = endLine
        self.totalLines = totalLines
        self.error = error
        self.checkErrors = checkErrors
    }

    /// Ended before the last line.
    public var unfinished: Bool { outcome == .stopped || outcome == .paused || outcome == .failed }
}

/// The record for a job that has just ended, or nil while it's still going (or never started). The id comes from the
/// run's start, so recording the same end twice keeps one record.
public func jobRecord(_ j: JobState, ranOn: String?, now: Double = nowMs()) -> JobRecord? {
    guard let startedAt = j.startedAt, let name = j.fileName else { return nil }
    let outcome: JobOutcome
    switch j.status {
    case .done: outcome = j.mode?.isCheck == true ? .checked : .done
    case .toolchange: outcome = .done
    case .stopped: outcome = j.lifted == true ? .paused : .stopped
    case .error: outcome = .failed
    default: return nil
    }
    var end = j
    if end.finishedAt == nil { end.finishedAt = now }
    let finished = outcome == .done || outcome == .checked
    return JobRecord(
        id: "\(Int(startedAt))-\(j.fileId ?? name)", fileId: j.fileId, fileName: name, group: j.group?.name,
        groupFile: j.group.map { $0.index + 1 }, groupFiles: j.group?.files.count,
        startedAt: startedAt, endedAt: end.finishedAt ?? now, seconds: end.elapsedSeconds(now: now), outcome: outcome,
        startedBy: j.startedBy, ranOn: ranOn, mode: j.mode.flatMap { $0.isNormal ? nil : $0.label },
        fromLine: j.firstLine ?? 0, endLine: finished ? j.totalLines : (j.resumeLine ?? j.cuttingLine ?? j.ackedLines), totalLines: j.totalLines,
        error: j.error, checkErrors: j.checkErrors.map(\.count))
}
