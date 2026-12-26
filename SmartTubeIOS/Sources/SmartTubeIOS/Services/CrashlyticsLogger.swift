import Foundation
import SmartTubeIOSCore
import os

/// On-device logging for playback and account code.
///
/// This fork has no analytics or crash-reporting SDK: everything here goes to the local
/// unified log (readable in Console.app, subsystem `com.void.smarttube.app`) and nothing is
/// ever sent anywhere. The type keeps its upstream name so that changes merged from
/// milika/SmartTubeIOS apply without conflicts at its ~70 call sites.
public struct CrashlyticsLogger: Sendable {

    /// Identifies this app session in the Stats for Nerds overlay. Local reference only.
    static let sessionReportID: String = {
        let raw = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        return String(raw.prefix(8)).uppercased()
    }()

    private let logger: Logger

    init(subsystem: String = appSubsystem, category: String) {
        logger = Logger(subsystem: subsystem, category: category)
    }

    func notice(_ message: @autoclosure () -> String) {
        let msg = message()
        logger.notice("\(msg, privacy: .public)")
    }

    func error(_ message: @autoclosure () -> String) {
        let msg = message()
        logger.error("\(msg, privacy: .public)")
    }

    func debug(_ message: @autoclosure () -> String) {
        let msg = message()
        logger.debug("\(msg, privacy: .public)")
    }

    /// Logs an error the user saw, with its context.
    func recordNonFatal(_ error: Error, userInfo: [String: String] = [:]) {
        let nsError = error as NSError
        let context = userInfo.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        self.error("\(nsError.domain)(\(nsError.code)): \(nsError.localizedDescription) \(context)")
    }

    private static let playback = CrashlyticsLogger(category: "Playback")

    static func setVideoContext(id: String, title: String) {
        playback.debug("active video \(id)")
    }

    static func setIntendedVideo(id: String, title: String) {
        playback.debug("intended video \(id)")
    }

    static func recordSlowVideoLoad(
        videoId: String,
        elapsedMs: Int,
        streamType: String,
        hasError: Bool,
        errorDescription: String? = nil
    ) {
        playback.notice(
            "slow load: video=\(videoId) \(elapsedMs)ms stream=\(streamType) error=\(errorDescription ?? "\(hasError)")")
    }

    static func sendAutoPlaybackDiagnostic() {
        playback.error("playback failed; see the preceding log entries")
    }

    static func sendWrongVideoReport(
        intendedId: String,
        intendedTitle: String,
        activeId: String,
        activeTitle: String
    ) {
        playback.error("wrong video at readyToPlay: intended=\(intendedId) active=\(activeId)")
    }
}
