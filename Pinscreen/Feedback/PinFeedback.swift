import AVFoundation
import UIKit

nonisolated enum Platform {
	/// Running on a Mac as the iPad app: no haptics.
	static let isMac = ProcessInfo.processInfo.isiOSAppOnMac
}

/// Light ticks as pins pop up under your finger.
final class PinHaptics {
	private let generator = UIImpactFeedbackGenerator(style: .rigid)
	private var last: CFTimeInterval = 0
	var enabled = true

	func prepare() {
		guard enabled, !Platform.isMac else { return }
		generator.prepare()
	}

	func pins(changed count: Int) {
		guard enabled, !Platform.isMac, count > 0 else { return }
		let now = CACurrentMediaTime()
		guard now - last > 0.032 else { return }
		last = now
		generator.impactOccurred(intensity: CGFloat(min(1, 0.3 + Float(count) / 24)))
	}
}

/// Soft metallic clicks, synthesised once at launch: higher and brighter as pins rise, lower and
/// duller as they drop. A small pool of players lets clicks overlap.
final class PinSounds {
	private var engine: AVAudioEngine?
	private var players: [AVAudioPlayerNode] = []
	private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
	private var upClicks: [AVAudioPCMBuffer] = []
	private var downClicks: [AVAudioPCMBuffer] = []
	private var next = 0
	private var last: CFTimeInterval = 0
	private var started = false
	private var starting = false
	/// After a failed start, wait a moment rather than retrying on every click.
	private var retryAfter: CFTimeInterval = 0
	private var configObserver: NSObjectProtocol?
	var enabled = true

	init() {
		for k in 0 ..< 6 {
			let t = Float(k) / 5
			if let b = Self.click(format: format, pitch: 1900 + t * 900, decay: 0.010, brightness: 1) { upClicks.append(b) }
			if let b = Self.click(format: format, pitch: 820 + t * 420, decay: 0.016, brightness: 0.55) { downClicks.append(b) }
		}
	}

	isolated deinit {
		if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
	}

	func play(risen: Int, fallen: Int, pan: Float) {
		guard enabled, risen + fallen > 0 else { return }
		let now = CACurrentMediaTime()
		guard now - last > 0.028 else { return }
		last = now
		startIfNeeded()
		guard started, let engine, engine.isRunning else { return }
		let up = risen >= fallen
		let pool = up ? upClicks : downClicks
		guard let buffer = pool.randomElement() else { return }
		let player = players[next]
		next = (next + 1) % players.count
		let count = Float(max(risen, fallen))
		player.volume = min(1, 0.25 + log2(1 + count) * 0.14) * (up ? 1 : 0.8)
		player.pan = max(-0.8, min(0.8, pan * 2 - 1))
		player.scheduleBuffer(buffer, at: nil, options: .interrupts)
		if !player.isPlaying { try? player.playAudio() }
	}

	/// The first click activates the audio session and only then builds the engine, so the mixer is wired to
	/// the real output (on a Mac, building it earlier leaves an output with no channels and no sound).
	/// That first click is silent, so the main thread never waits on the session.
	private func startIfNeeded() {
		guard !started, !starting, CACurrentMediaTime() >= retryAfter else { return }
		starting = true
		Self.activateSession { [weak self] ok in
			guard let self else { return }
			self.starting = false
			guard ok, self.buildAndStart() else {
				self.retryAfter = CACurrentMediaTime() + 2
				return
			}
			self.started = true
		}
	}

	private func buildAndStart() -> Bool {
		let engine = AVAudioEngine()
		var players: [AVAudioPlayerNode] = []
		// Mixer to output in the output's own format.
		let output = engine.outputNode.outputFormat(forBus: 0)
		guard output.channelCount > 0, output.sampleRate > 0 else { return false }
		do {
			for _ in 0 ..< 10 {
				let p = AVAudioPlayerNode()
				engine.attach(p)
				try engine.connectNode(p, to: engine.mainMixerNode, format: format)
				players.append(p)
			}
			try engine.connectNode(engine.mainMixerNode, to: engine.outputNode, format: output)
			engine.mainMixerNode.outputVolume = 0.55
			engine.prepare()
			try engine.start()
		} catch {
			return false
		}
		self.engine = engine
		self.players = players
		// Headphones, a new output device and so on stop the engine; build it again on the next click.
		if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
		configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.started = false
				self?.engine = nil
			}
		}
		return true
	}

	private static var sessionActive = false
	private static var sessionWaiters: [(Bool) -> Void] = []

	/// Activates the shared audio session once for the whole app, without blocking the main thread.
	private static func activateSession(_ done: @escaping (Bool) -> Void) {
		if sessionActive { done(true); return }
		sessionWaiters.append(done)
		guard sessionWaiters.count == 1 else { return }
		let session = AVAudioSession.sharedInstance()
		try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
		session.activate(options: []) { activated, _ in
			Task { @MainActor in
				sessionActive = activated
				let waiters = sessionWaiters
				sessionWaiters = []
				for w in waiters { w(activated) }
			}
		}
	}

	/// A struck-metal click: a few inharmonic partials with a fast decay and a noise transient.
	private static func click(format: AVAudioFormat, pitch: Float, decay: Float, brightness: Float) -> AVAudioPCMBuffer? {
		let sr = Float(format.sampleRate)
		let frames = AVAudioFrameCount(sr * 0.09)
		guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames), let data = buffer.floatChannelData?[0] else { return nil }
		buffer.frameLength = frames
		let partials: [(Float, Float, Float)] = [(1, 1, 1), (2.76, 0.55, 0.7), (5.4, 0.32 * brightness, 0.45), (8.93, 0.18 * brightness, 0.3)]
		var seed: UInt32 = 0x1234_5678 &+ UInt32(pitch)
		for i in 0 ..< Int(frames) {
			let t = Float(i) / sr
			var s: Float = 0
			for (ratio, amp, decayScale) in partials {
				s += sin(2 * .pi * pitch * ratio * t) * amp * exp(-t / (decay * decayScale))
			}
			seed = seed &* 1_664_525 &+ 1_013_904_223
			let noise = (Float(seed >> 8) / Float(1 << 24)) * 2 - 1
			s += noise * exp(-t / 0.0012) * 0.6 * brightness
			let attack = min(1, t / 0.0004)
			data[i] = s * attack * 0.3
		}
		return buffer
	}
}
