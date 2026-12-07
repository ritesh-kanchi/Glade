import Foundation

/// One recognized word (or token) from on-device transcription, with its
/// time in the recording, in seconds.
public struct WordTiming: Codable, Sendable, Equatable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// The transcriber's words for a recording, kept in a sidecar file next to
/// the recording in the raw-media folder (`<recording>.words.json`).
///
/// Local only, like the recording: the words are the original, un-anonymized
/// transcript, and only the uploader has the audio they time. The raw-media
/// folder never syncs and is excluded from backup; the file is removed with
/// its recording.
public enum RecordingWords {
    public static func url(forRecording relativePath: String, in directory: URL) -> URL {
        directory.appending(path: relativePath + ".words.json")
    }

    public static func write(_ words: [WordTiming], recording relativePath: String, in directory: URL) throws {
        let data = try JSONEncoder().encode(words)
        try data.write(to: url(forRecording: relativePath, in: directory), options: [.atomic, .completeFileProtection])
    }

    public static func read(recording relativePath: String, in directory: URL) -> [WordTiming]? {
        guard let data = try? Data(contentsOf: url(forRecording: relativePath, in: directory)) else { return nil }
        return try? JSONDecoder().decode([WordTiming].self, from: data)
    }

    public static func remove(recording relativePath: String, in directory: URL) {
        try? FileManager.default.removeItem(at: url(forRecording: relativePath, in: directory))
    }
}
