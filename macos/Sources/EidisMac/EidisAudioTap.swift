import AVFoundation
import Foundation
import EidisObjCGuard

/// 2026-12-12 꺼짐 원인: 목소리를 낸 직후 macOS가 기본 오디오 장치를 다시 만들면, 앱이 붙잡고 있던
/// AVAudioEngine은 옛 형식(24000 Hz)을 기억하고 실제 마이크는 48000 Hz가 된다. 그 상태로 탭을 걸면
/// AVFAudio가 Objective-C 예외("Failed to create tap due to format mismatch")를 던지고, Swift Task 안에서
/// 그 예외가 삼켜지면서 동시성 런타임이 깨져 0.2초 뒤 WebKit 화면 그리기에서 앱이 꺼졌다.
/// 그래서: ① 형식이 어긋났으면 엔진을 새로 만들고 ② 탭·준비는 Objective-C 예외를 붙잡아 Swift 오류로 바꾼다.
enum EidisAudioTap {
    struct Failure: LocalizedError {
        let reason: String
        var errorDescription: String? { "마이크 연결 오류 (\(reason))" }
    }

    /// 엔진이 기억하는 마이크 형식과 실제 장치 형식이 다르면 새 엔진을 돌려준다.
    static func freshIfStale(_ engine: AVAudioEngine, who: String) -> AVAudioEngine {
        let node = engine.inputNode
        let hardware = node.inputFormat(forBus: 0).sampleRate
        let client = node.outputFormat(forBus: 0).sampleRate
        guard hardware > 0, hardware != client else { return engine }
        NSLog("EIDIS audio: \(who) engine format \(Int(client)) Hz ≠ microphone \(Int(hardware)) Hz · new engine")
        if engine.isRunning { engine.stop() }
        return AVAudioEngine()
    }

    static func installTap(on node: AVAudioInputNode, format: AVAudioFormat,
                           block: @escaping AVAudioNodeTapBlock) throws {
        if let thrown = EidisCatchObjC({
            node.installTap(onBus: 0, bufferSize: 1024, format: format, block: block)
        }) {
            NSLog("EIDIS audio: installTap refused · \(thrown)")
            throw Failure(reason: thrown)
        }
    }

    static func prepare(_ engine: AVAudioEngine) throws {
        if let thrown = EidisCatchObjC({ engine.prepare() }) {
            NSLog("EIDIS audio: prepare refused · \(thrown)")
            throw Failure(reason: thrown)
        }
    }

    static func removeTap(_ engine: AVAudioEngine) {
        if let thrown = EidisCatchObjC({ engine.inputNode.removeTap(onBus: 0) }) {
            NSLog("EIDIS audio: removeTap refused · \(thrown)")
        }
    }
}
