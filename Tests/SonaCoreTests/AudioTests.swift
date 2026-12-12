import SonaCore
import XCTest

final class AudioTests: XCTestCase {
    private func frame(_ samples: [Float], at time: TimeInterval = 0) -> AudioFrame {
        samples.withUnsafeBufferPointer { AudioFrame(mono: $0, time: time) }
    }

    private func event(_ json: String) throws -> AudioEvent {
        try JSONDecoder().decode(AudioEvent.self, from: Data(json.utf8))
    }

    func testPCMSaturatesInLittleEndianAndMetersStayFinite() {
        let signal = frame([-2, -0.5, 0, 0.5, 1, 2, .nan, .infinity])
        XCTAssertEqual(Array(signal.pcm), [0, 128, 0, 192, 0, 0, 0, 64, 255, 127, 255, 127, 0, 0, 0, 0])
        XCTAssertEqual(signal.duration, 8.0 / 16_000)
        XCTAssertEqual(signal.level, 1)
        XCTAssertEqual(frame([0.05, -0.05]).rms, 0.05, accuracy: 0.00001)
        XCTAssertEqual(frame([]).level, 0)
    }

    func testTapStraddlingCommitCannotLeakEarlierSamples() throws {
        let input = frame([1, -1, 0, 0])
        let tail = try XCTUnwrap(input.starting(at: 2.0 / 16_000))
        XCTAssertEqual(tail.pcm, Data(count: 4))
        XCTAssertEqual(tail.rms, 0)
        XCTAssertEqual(tail.time, 2.0 / 16_000)
        XCTAssertNil(input.starting(at: input.duration))
    }

    func testPrimeIsBoundedAndOnlyReplayedForConfirmedDictation() {
        var lead = AudioLeadIn()
        let samples = Array(repeating: Float(0.1), count: 8_000)
        for time in [0.0, 0.5, 1.0] { lead.append(frame(samples, at: time)) }
        XCTAssertEqual(lead.commit(to: .dictation).map(\.time), [0.5, 1.0])
        XCTAssertTrue(lead.commit(to: .dictation).isEmpty)
        for mode in [CaptureMode.captions, .call] {
            lead.append(frame([1]))
            XCTAssertTrue(lead.commit(to: mode).isEmpty)
            XCTAssertTrue(lead.commit(to: .dictation).isEmpty)
        }
    }

    func testLensPreviewIsBoundedButSavedTranscriptIsComplete() throws {
        var transcript = AudioTranscript(source: .system)
        for i in 1...100 {
            transcript.consume(.partial(AudioSegment("Turn \(i).", start: Double(i), final: true)))
        }
        transcript.consume(try event(#"{"type":"transcript.partial","text":"Final","is_final":true}"#))
        transcript.consume(.partial(AudioSegment("words", start: 103, final: false)))
        XCTAssertEqual(transcript.preview, String(transcript.text.suffix(240)))
        XCTAssertTrue(transcript.preview.hasSuffix("Final words"))
        XCTAssertTrue(transcript.text.hasPrefix("Turn 1."))
    }

    func testMacSpeechWinsCaptionsAndHoldsThroughBriefPauses() {
        var router = CaptionRouter()
        XCTAssertFalse(router.accepts(.system, rms: 0.006, at: 0))
        XCTAssertTrue(router.accepts(.mic, rms: 0.1, at: 0.1))
        XCTAssertTrue(router.accepts(.system, rms: 0.02, at: 1))
        XCTAssertFalse(router.accepts(.mic, rms: 1, at: 1.3))
        XCTAssertTrue(router.accepts(.system, rms: 0.006, at: 1.6))
        XCTAssertFalse(router.accepts(.mic, rms: 0.2, at: 2.3))
        XCTAssertTrue(router.accepts(.mic, rms: 0.1, at: 2.5))
        XCTAssertEqual(router.source, .mic)
    }

    func testLongCaptionStreamDoesNotBuildASecondSpeakerTimeline() throws {
        var transcript = AudioTranscript(source: .mic, trackTurns: false)
        let segment = try event(#"{"type":"transcript.partial","text":"Hello.","speech_final":true,"words":[{"text":"Hello","start":0,"speaker":0}]}"#)
        for _ in 0..<50 { transcript.consume(segment) }
        transcript.consume(.partial(AudioSegment("Last", start: 50, final: false)))
        XCTAssertTrue(transcript.turns(duration: 51).isEmpty)
        transcript.consume(.done(""))
        XCTAssertTrue(transcript.turns(duration: 51).isEmpty)
        XCTAssertEqual(transcript.text, String(repeating: "Hello. ", count: 50) + "Last")
    }

    func testInterruptedDictationAndReplyStayLocalAndNeverEnterRefinement() {
        let raw = "I meant to ask if you"
        for intent in [VoiceIntent.dictate, .idea, .reply("es")] {
            var draft = VoiceResult(text: raw, turns: [], duration: 3)
            guard case .refine = draft.next(for: intent) else { return XCTFail() }
            draft.interrupted = true
            guard case .save(let note) = draft.next(for: intent) else { return XCTFail() }
            XCTAssertEqual(note.kind, .idea)
            XCTAssertEqual(note.text, raw)
            XCTAssertFalse(note.shared)
            XCTAssertNil(note.brief)
        }
    }

    func testInterruptedCallRetainsTurnsAndStillRejectsEmptyClips() {
        let call = VoiceIntent.call(.init(pid: 87, app: "FaceTime"))
        let turns = [Turn(seconds: 1, speaker: "Mic", text: "We'll confirm this tomorrow.")]
        var clip = VoiceResult(text: "Mic: We'll confirm this tomorrow.", turns: turns, duration: 4)
        clip.interrupted = true
        guard case .save(let note) = clip.next(for: call) else { return XCTFail() }
        XCTAssertEqual(note.turns, turns)
        XCTAssertEqual(note.origin, "FaceTime")
        XCTAssertEqual(note.brief?.title, "Partial call notes")
        XCTAssertEqual(note.brief?.actions, [clip.text])
        guard case .save(let captions) = clip.next(for: .captions) else { return XCTFail() }
        XCTAssertEqual(captions.origin, "Partial")
        XCTAssertTrue(captions.turns.isEmpty)
        var tiny = VoiceResult(text: "Speaker 1: Hi.", turns: [.init(seconds: 0, speaker: "Speaker 1", text: "Hi.")], duration: 1)
        tiny.interrupted = true
        guard case .discard = tiny.next(for: call) else { return XCTFail() }
        guard case .discard = VoiceResult(text: " ", turns: [], duration: 8).next(for: .captions) else { return XCTFail() }
    }

    func testStopBeforeCreatedDrainsRawAudioThenOneFlush() throws {
        var queue = AudioOutbox()
        XCTAssertTrue(queue.append(Data([0, 1])))
        XCTAssertTrue(queue.append(Data([2, 3])))
        queue.finish()
        XCTAssertNil(queue.next())
        guard case .created = try event(#"{"type":"transcript.created"}"#) else { return XCTFail() }
        queue.created()
        XCTAssertEqual(queue.next(), .binary(Data([0, 1])))
        XCTAssertEqual(queue.next(), .binary(Data([2, 3])))
        XCTAssertEqual(queue.next(), .text(#"{"type":"audio.done"}"#))
        queue.finish()
        XCTAssertFalse(queue.append(Data([4, 5])))
        XCTAssertNil(queue.next())
    }

    func testStalledServerHasFiniteBacklogAndReportsErrors() throws {
        var queue = AudioOutbox()
        XCTAssertFalse(queue.append(Data([1])))
        XCTAssertTrue(queue.append(Data(count: 8 * 16_000 * 2)))
        XCTAssertFalse(queue.append(Data(count: 2)))
        guard case .failure = try event(#"{"type":"error","message":"unavailable"}"#) else { return XCTFail() }
        guard case .ignored = try event(#"{"type":"other"}"#) else { return XCTFail() }
    }

    func testSpeechFinalRestatesLockedChunksAndDoneRestatesAll() throws {
        var transcript = AudioTranscript(source: .mic)
        transcript.consume(try event(#"{"type":"transcript.partial","text":"Think","is_final":true,"start":0}"#))
        transcript.consume(try event(#"{"type":"transcript.partial","text":"all","is_final":false}"#))
        transcript.consume(try event(#"{"type":"transcript.partial","text":"aloud","is_final":true,"start":0.5}"#))
        XCTAssertEqual(transcript.text, "Think aloud")
        transcript.consume(try event(#"{"type":"transcript.partial","text":"Think aloud.","is_final":true,"speech_final":true,"start":0,"duration":1}"#))
        transcript.consume(try event(#"{"type":"transcript.partial","text":"Try","start":2}"#))
        transcript.consume(try event(#"{"type":"transcript.done","text":"THINK ALOUD! Try again."}"#))
        XCTAssertEqual(transcript.text, "Think aloud. Try again.")
        XCTAssertEqual(transcript.turns(duration: 4).map(\.seconds), [0, 2])
        transcript.consume(.done(transcript.text))
        XCTAssertEqual(transcript.turns(duration: 4).count, 2)
    }

    func testEmptyFlushKeepsInterimAndDoneOnlyCanSupplyTheText() {
        var transcript = AudioTranscript(source: .mic)
        transcript.consume(.partial(AudioSegment("Yesterday", start: 0, final: false)))
        transcript.consume(.partial(AudioSegment("Today", start: 0, final: false)))
        transcript.consume(.done(""))
        XCTAssertEqual(transcript.text, "Today")
        var doneOnly = AudioTranscript(source: .mic)
        doneOnly.consume(.done("Just the final."))
        XCTAssertEqual(doneOnly.text, "Just the final.")
    }

    func testCallMergesLocalPausesAndDiarizedWordsOnTheCaptureClock() throws {
        var mac = AudioTranscript(source: .system, offset: 0.25)
        mac.consume(try event(#"""
        {"type":"transcript.partial","text":"“Hello, Mia!” Thanks. Bye.","speech_final":true,
         "words":[{"text":"hello","start":-0.5,"end":0.2,"speaker":0},
                  {"text":"Mia","start":0.3,"end":0.55,"speaker":0},
                  {"text":"Thanks","start":2,"end":2.3,"speaker":"1"},
                  {"text":"Bye","start":6,"end":6.1,"speaker":0}]}
        """#))
        var mic = AudioTranscript(source: .mic)
        mic.consume(.partial(AudioSegment("Hi. Again!", start: 1, final: true,
                                          tokens: [("Hi", 1, 1.3), ("Again", 3, 3.2)])))
        let result = AudioTranscript.result([.mic: mic, .system: mac], mode: .call, duration: 5)
        XCTAssertEqual(result.duration, 5)
        XCTAssertEqual(result.turns.map(\.seconds), [0, 1, 2.25, 3, 5])
        XCTAssertEqual(result.turns.map(\.speaker), ["Speaker 1", "Mic", "Speaker 2", "Mic", "Speaker 1"])
        XCTAssertEqual(result.turns.map(\.text), ["“Hello, Mia!”", "Hi.", "Thanks.", "Again!", "Bye."])
        XCTAssertTrue(result.text.contains("Speaker 2: Thanks."))
    }

    func testRestatementRetainsEarlierSpeakerMetadataAndLegitimateRepetitions() throws {
        var mic = AudioTranscript(source: .mic)
        mic.consume(try event(#"{"type":"transcript.partial","text":"Yes","is_final":true,"words":[{"text":"Yes","start":1,"speaker":0}]}"#))
        mic.consume(try event(#"{"type":"transcript.partial","text":"Yes.","speech_final":true,"start":1}"#))
        mic.consume(try event(#"{"type":"transcript.partial","text":"Yes.","speech_final":true,"start":3}"#))
        let result = AudioTranscript.result([.mic: mic], mode: .call, duration: 4)
        XCTAssertEqual(result.turns.map(\.speaker), ["Mic 1", "Mic"])
        XCTAssertEqual(result.turns.map(\.seconds), [1, 3])
        let plain = AudioTranscript.result([.mic: mic], mode: .dictation, duration: 4)
        XCTAssertEqual(plain.text, "Yes. Yes.")
        XCTAssertTrue(plain.turns.isEmpty)
    }
}
