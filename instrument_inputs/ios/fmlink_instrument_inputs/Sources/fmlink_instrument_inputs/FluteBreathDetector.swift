import Foundation

struct FluteBreathReading: Equatable {
  let level: Double
  let state: String
}

// Signal processing only. The capture bridge provides PCM synchronously and
// publishes the most recent reading. No PCM leaves the audio callback.
struct FluteBreathDetector {
  private let window: Int
  private let stride: Int
  private let lags: ClosedRange<Int>
  private static let attack = 1 - exp(-20.0 / 25.0)
  private static let release = 1 - exp(-20.0 / 140.0)
  private let highPass, lowPass, voicedLowPass: Double
  private var correlation: [Double]
  private var dc = 0.0, filtered = 0.0, voicedBand = 0.0
  private var count = 0, points = 0, untilPoint = 0
  private var power = 0.0, voicedPower = 0.0
  private var floorDB = -62.0
  private var calibrationPower = 0.0
  private var remaining = 25
  private var envelope = 0.0

  init(sampleRate: Double) {
    window = Int(sampleRate * 0.020)
    let step = max(1, Int(sampleRate / 6000))
    stride = step
    let points = (window + step - 1) / step
    let analysisRate = sampleRate / Double(step)
    lags = max(2, Int(analysisRate / 370))...min(points / 2, Int(analysisRate / 85))
    highPass = 1 - exp(-2 * .pi * 70 / sampleRate)
    lowPass = 1 - exp(-2 * .pi * 4200 / sampleRate)
    voicedLowPass = 1 - exp(-2 * .pi * 1500 / sampleRate)
    correlation = Array(repeating: 0, count: points)
  }

  mutating func process(
    _ samples: UnsafeBufferPointer<Float>, step: Int = 1
  ) -> FluteBreathReading? {
    var reading: FluteBreathReading?
    for index in Swift.stride(from: 0, to: samples.count, by: step) {
      let sample = Double(samples[index])
      dc += highPass * (sample - dc)
      filtered += lowPass * ((sample - dc) - filtered)
      voicedBand += voicedLowPass * (filtered - voicedBand)
      power += filtered * filtered
      voicedPower += voicedBand * voicedBand
      if untilPoint == 0 {
        correlation[points] = voicedBand
        points += 1
        untilPoint = stride
      }
      untilPoint -= 1
      count += 1
      if count == window {
        reading = measure()
        count = 0
        points = 0
        untilPoint = 0
        power = 0
        voicedPower = 0
      }
    }
    return reading
  }

  private mutating func measure() -> FluteBreathReading {
    let meanPower = power / Double(window)
    let db = 10 * log10(max(meanPower, 1e-12))
    if remaining > 0 {
      calibrationPower += meanPower
      remaining -= 1
      if remaining == 0 {
        floorDB = min(-30, max(-80, 10 * log10(max(calibrationPower / 25, 1e-12))))
      }
      return FluteBreathReading(level: 0, state: "calibrating")
    }

    // Periodic vowels and tonal room noise are attenuated. Broadband
    // microphone turbulence survives the filter.
    let periodicity = db > floorDB + 4 && voicedPower > 1e-10 ? peakPeriodicity() : 0
    let tonalPenalty = min(1, max(0, (periodicity - 0.45) / 0.45))
    let reference = max(-64, floorDB + 7)
    let aboveFloor = max(0, (db - reference) / 32)
    let sensitivity = 0.7
    let threshold = 0.10
    let signal = aboveFloor * sensitivity * (1 - 0.98 * tonalPenalty)
    // Map the signal above the noise threshold continuously onto 0...1.
    let target = min(1, max(0, (signal - threshold) / (1 - threshold)))
    if db < floorDB + 4 {
      floorDB += 0.015 * (max(-80, db) - floorDB)
    }
    let gain = target > envelope ? Self.attack : Self.release
    envelope += gain * (target - envelope)
    if target == 0 && envelope < 0.003 { envelope = 0 }
    return FluteBreathReading(level: envelope, state: "ready")
  }

  private func peakPeriodicity() -> Double {
    correlation.withUnsafeBufferPointer { band in
      let total = band.reduce(0) { $0 + $1 * $1 }
      var head = total, tail = total, peak = 0.0
      for lag in 1...lags.upperBound {
        // Each additional lag shortens both overlapping windows by one sample.
        let first = band[lag - 1], last = band[band.count - lag]
        head -= first * first
        tail -= last * last
        if lag < lags.lowerBound { continue }
        var product = 0.0
        for i in lag..<band.count { product += band[i] * band[i - lag] }
        peak = max(peak, product / sqrt(max(1e-20, head * tail)))
      }
      return peak
    }
  }
}
