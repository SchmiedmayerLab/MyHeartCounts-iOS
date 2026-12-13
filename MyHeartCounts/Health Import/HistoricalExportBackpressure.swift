//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import OSLog


/// Holds the historical export back while it is too far ahead of its uploads, or while the device is low on storage.
///
/// The export runs whenever the device is charging, network or not, and every batch it processes is staged on disk until
/// it has been uploaded. Without a limit, a charging phone without a working connection would keep filling its storage.
///
/// Nothing is ever skipped: a batch that finds either limit exceeded waits, checking again every ``pollInterval``,
/// and goes ahead once both are clear.
struct HistoricalExportBackpressure: Sendable {
    /// Why the export is being held back.
    enum Reason: Hashable, Sendable {
        /// The historical uploads hold `bytes` of staged files that have not been uploaded yet.
        case uploadBacklog(bytes: Int64)
        /// The device has only `availableBytes` of storage left.
        case lowStorage(availableBytes: Int64)
    }

    /// The default for ``maximumPendingUploadSize``: 1 GB, about 5 million samples.
    static let defaultMaximumPendingUploadSize: Int64 = 1_000_000_000
    /// The default for ``minimumAvailableCapacity``: 1 GB.
    static let defaultMinimumAvailableCapacity: Int64 = 1_000_000_000

    /// The export waits while the historical uploads hold at least this many bytes of staged, not yet uploaded files.
    var maximumPendingUploadSize: Int64 = Self.defaultMaximumPendingUploadSize
    /// The export waits while the device has less storage than this available.
    var minimumAvailableCapacity: Int64 = Self.defaultMinimumAvailableCapacity
    /// How long a waiting batch waits before it checks again.
    var pollInterval: Duration = .seconds(30)
    /// The total size of the historical uploads' staged files, in bytes; `nil` if it cannot be read.
    let pendingUploadSize: @Sendable () async -> Int64?
    /// The storage available on the volume the uploads are staged on, in bytes; `nil` if it cannot be read.
    let availableCapacity: @Sendable () async -> Int64?
    /// Waits for the specified duration; throws if the waiting task is cancelled.
    var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    /// Why the export should wait right now; `nil` if it may go ahead.
    ///
    /// A value that cannot be read never holds the export back.
    func reasonToWait() async -> Reason? {
        if let bytes = await pendingUploadSize(), bytes >= maximumPendingUploadSize {
            return .uploadBacklog(bytes: bytes)
        }
        if let availableBytes = await availableCapacity(), availableBytes < minimumAvailableCapacity {
            return .lowStorage(availableBytes: availableBytes)
        }
        return nil
    }

    /// Returns once the export may go ahead, checking again every ``pollInterval`` until it may.
    ///
    /// - throws: `CancellationError` if the calling task is cancelled while waiting.
    func waitUntilExportMayContinue() async throws {
        var hasWaited = false
        while let reason = await reasonToWait() {
            if !hasWaited {
                logger.notice("Holding the historical export back: \(String(describing: reason))")
                hasWaited = true
            }
            try await sleep(pollInterval)
        }
        if hasWaited {
            logger.notice("Resuming the historical export")
        }
    }
}


extension HistoricalExportBackpressure {
    /// Holds the export back on the app's historical uploads, and on the storage of the volume they are staged on.
    init(managedFileUpload: ManagedFileUpload) {
        let stagingDirectory = managedFileUpload.stagingDirectory
        self.init(
            pendingUploadSize: {
                await managedFileUpload.totalPendingFileSize(for: .historicalHealthUpload)
            },
            availableCapacity: {
                Self.availableCapacity(ofVolumeAt: stagingDirectory)
            }
        )
    }

    /// The storage available for important resources on the volume holding `url`, in bytes; `nil` if it cannot be read.
    ///
    /// This counts the space the system can free up, e.g. by purging caches.
    static func availableCapacity(ofVolumeAt url: URL) -> Int64? {
        var url = url
        // A URL caches the resource values it has read; a cached capacity would never change.
        url.removeAllCachedResourceValues()
        return try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }
}
