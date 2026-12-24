import AVFoundation
import Flutter
import UIKit
import UserNotifications

/// Opis metod: lib/aacbox_native.dart
public class AacboxNativePlugin: NSObject, FlutterPlugin {
    private let channel: FlutterMethodChannel
    private let worker = DispatchQueue(label: "pl.akapp.aacbox.audio", qos: .userInitiated)
    private let cancelLock = NSLock()
    private var cancelled = false

    init(channel: FlutterMethodChannel) {
        self.channel = channel
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "aacbox_native", binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(AacboxNativePlugin(channel: channel), channel: channel)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "duration":
            let source = args["source"] as? String ?? ""
            worker.async {
                let seconds = CMTimeGetSeconds(AudioImporter.asset(source).duration)
                DispatchQueue.main.async {
                    result(seconds.isFinite ? Int(seconds * 1000) : 0)
                }
            }
        case "decode":
            decode(args, result: result)
        case "cancel":
            setCancelled(true)
            result(nil)
        case "keepScreenOn":
            UIApplication.shared.isIdleTimerDisabled = args["on"] as? Bool ?? false
            result(nil)
        case "unnotify":
            if let tag = args["tag"] as? String {
                // Powiadomienie z apns-collapse-id ma ten sam identyfikator.
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [tag])
            }
            result(nil)
        case "channels", "notify":
            result(nil) // tylko Android
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func setCancelled(_ value: Bool) {
        cancelLock.lock()
        cancelled = value
        cancelLock.unlock()
    }

    private func isCancelled() -> Bool {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        return cancelled
    }

    private func decode(_ args: [String: Any], result: @escaping FlutterResult) {
        let source = args["source"] as? String ?? ""
        let target = args["target"] as? String ?? ""
        let startMs = args["startMs"] as? Int ?? 0
        let endMs = args["endMs"] as? Int ?? 0
        setCancelled(false)
        worker.async { [channel] in
            var lastReport = Date.distantPast
            do {
                let samples = try AudioImporter.decode(
                    source: source, target: target, startMs: startMs, endMs: endMs,
                    isCancelled: { self.isCancelled() },
                    onProgress: { progress in
                        if Date().timeIntervalSince(lastReport) < 0.1 { return }
                        lastReport = Date()
                        DispatchQueue.main.async { channel.invokeMethod("progress", arguments: progress) }
                    })
                DispatchQueue.main.async { result(samples) }
            } catch {
                try? FileManager.default.removeItem(atPath: target)
                let code = (error as? AudioImporter.Failure) == .cancelled ? "cancelled" : "audio"
                let message = error.localizedDescription
                DispatchQueue.main.async { result(FlutterError(code: code, message: message, details: nil)) }
            }
        }
    }
}

/// Fragment pliku dźwiękowego → surowy PCM 16 kHz, mono, 16 bitów.
/// Dekoduje, miesza kanały i zmienia częstotliwość system (AVAssetReader).
enum AudioImporter {
    enum Failure: Error, Equatable {
        case noAudio
        case cancelled
        case failed
    }

    static func asset(_ path: String) -> AVURLAsset {
        AVURLAsset(url: URL(fileURLWithPath: path), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    }

    static func decode(
        source: String, target: String, startMs: Int, endMs: Int,
        isCancelled: () -> Bool, onProgress: (Double) -> Void
    ) throws -> Int {
        let input = Self.asset(source)
        guard let track = input.tracks(withMediaType: .audio).first else { throw Failure.noAudio }
        let reader = try AVAssetReader(asset: input)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure.failed }
        reader.add(output)
        let start = CMTime(value: CMTimeValue(startMs), timescale: 1000)
        let length = endMs > startMs ? CMTime(value: CMTimeValue(endMs - startMs), timescale: 1000) : .positiveInfinity
        reader.timeRange = CMTimeRange(start: start, duration: length)
        guard reader.startReading() else { throw reader.error ?? Failure.failed }

        guard FileManager.default.createFile(atPath: target, contents: nil),
              let file = FileHandle(forWritingAtPath: target) else { throw Failure.failed }
        defer { try? file.close() }

        let expected = endMs > startMs ? (endMs - startMs) * 16 : 0
        var samples = 0
        while let buffer = output.copyNextSampleBuffer() {
            if isCancelled() {
                reader.cancelReading()
                throw Failure.cancelled
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let size = CMBlockBufferGetDataLength(block)
            if size == 0 { continue }
            var data = Data(count: size)
            let status = data.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: bytes.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { throw Failure.failed }
            try file.write(contentsOf: data)
            samples += size / 2
            CMSampleBufferInvalidate(buffer)
            if expected > 0 { onProgress(min(1, Double(samples) / Double(expected))) }
        }
        if reader.status == .failed { throw reader.error ?? Failure.failed }
        return samples
    }
}
