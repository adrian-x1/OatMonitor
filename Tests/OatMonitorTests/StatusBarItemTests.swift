import AppKit
import XCTest
@testable import OatMonitor

final class StatusBarItemTests: XCTestCase {
    @MainActor
    func testStatusBadgeWidthAndTemperatureValueAcrossAllModes() {
        let temps = Temperatures(cpu: 68.4, gpu: 72.8)
        let paused = StatusBadge(system: nil, temperatures: temps, paused: true, showMemory: true, fanRPM: 3200)
        let tempOnly = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: false, fanRPM: nil)
        let memAndTemp = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: true, fanRPM: nil)
        let tempAndFan = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: false, fanRPM: 2418)
        let allThree = StatusBadge(system: nil, temperatures: temps, paused: false, showMemory: true, fanRPM: 3512)

        XCTAssertEqual(paused.width, 48)
        XCTAssertEqual(tempOnly.width, 48)
        XCTAssertEqual(memAndTemp.width, 106)
        XCTAssertEqual(tempAndFan.width, 104)
        XCTAssertEqual(allThree.width, 162)

        XCTAssertEqual(paused.width, paused.image().size.width)
        XCTAssertEqual(tempOnly.width, tempOnly.image().size.width)
        XCTAssertEqual(memAndTemp.width, memAndTemp.image().size.width)
        XCTAssertEqual(tempAndFan.width, tempAndFan.image().size.width)
        XCTAssertEqual(allThree.width, allThree.image().size.width)

        XCTAssertEqual(tempOnly.temperatureValue ?? -1, 72.8, accuracy: 0.001)
        XCTAssertEqual(memAndTemp.temperature, "73°C")
        XCTAssertEqual(allThree.temperatureValue ?? -1, 72.8, accuracy: 0.001)

        let missing = StatusBadge(system: nil, temperatures: .init(cpu: .nan, gpu: .infinity), paused: false, showMemory: false)
        XCTAssertNil(missing.temperatureValue)
        XCTAssertEqual(missing.temperature, "—")

        let a = StatusBadge(system: nil, temperatures: .init(cpu: 52.05, gpu: 50.0), paused: false, showMemory: false)
        let b = StatusBadge(system: nil, temperatures: .init(cpu: 52.45, gpu: 49.0), paused: false, showMemory: false)
        XCTAssertEqual(a, b, "Fractional temperature changes that round to the same °C must remain equal")
        XCTAssertNotEqual(a.temperatureValue, b.temperatureValue)
    }

    @MainActor
    func testWattsRoundOnceAndReuseLayerTree() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var options = StatusBarPreferences.load(from: defaults)
        XCTAssertFalse(options.showPowerWatts)
        options.showPowerWatts = true
        options.save(to: defaults)
        XCTAssertEqual(StatusBarPreferences.load(from: defaults), options)

        func badge(_ watts: Double?, enabled: Bool = true) -> StatusBadge {
            StatusBadge(system: nil, temperatures: .empty, paused: false,
                        showPowerWatts: enabled, powerWatts: watts)
        }
        let off = badge(25, enabled: false)
        XCTAssertEqual(off, badge(nil, enabled: false))
        XCTAssertEqual(off.width, 106)
        XCTAssertEqual(badge(25.49), badge(24.5))
        XCTAssertNotEqual(badge(25.49), badge(25.5))
        XCTAssertEqual(badge(25.5).powerWatts, 26)
        XCTAssertTrue(badge(25.5).description.contains("整机功耗 26 W"))
        XCTAssertGreaterThan(badge(nil).width, off.width)
        for invalid: Double in [0, -1, .nan, .infinity, 1001] {
            XCTAssertEqual(badge(invalid), badge(nil))
        }

        let model = StatusBarModel(badge: off)
        let view = StatusBarContentView(model: model)
        let root = try XCTUnwrap(view.layer)
        func tree(_ layer: CALayer) -> [CALayer] {
            [layer] + (layer.sublayers ?? []).flatMap(tree)
        }
        let layers = tree(root)
        let atlas = view.currentAtlasKey
        let digits = try XCTUnwrap(layers.first { $0.name == "powerDigits" } as? RollingDigitsLayer)
        for value: Double? in [nil, 1, 25, 100, 1000, 25] {
            let next = badge(value)
            XCTAssertEqual(next.width, badge(25).width)
            XCTAssertEqual(next.image().size.width, next.width)
            view.update(badge: next, animated: false)
            XCTAssertEqual(view.currentAtlasKey, atlas)
            XCTAssertEqual(tree(root).map(ObjectIdentifier.init), layers.map(ObjectIdentifier.init))
        }
        view.update(badge: badge(26), animated: true)
        let cells = (digits.sublayers ?? []).filter { $0.masksToBounds && !$0.isHidden }
        XCTAssertEqual(cells.count, 2)
        let ones = try XCTUnwrap(cells.last?.sublayers?.first)
        XCTAssertNotNil(ones.animation(forKey: "roll"))
        view.update(badge: badge(26.1), animated: true)
        XCTAssertNotNil(ones.animation(forKey: "roll"), "An unchanged whole watt must not restart the roll")
    }

    func testFanSpinStepperBoundsAndMonotonicity() {
        XCTAssertEqual(FanSpinStepper.stepAngle(for: nil, maxRPM: 6000), 0)
        XCTAssertEqual(FanSpinStepper.stepAngle(for: 0, maxRPM: 6000), 0)
        XCTAssertEqual(FanSpinStepper.stepAngle(for: -100, maxRPM: 6000), 0)

        let belowFloor = FanSpinStepper.stepAngle(for: 900, maxRPM: 6000)   // 0.15 -> clamped to 0.25
        let atFloor = FanSpinStepper.stepAngle(for: 1500, maxRPM: 6000)     // 0.25
        let midLow = FanSpinStepper.stepAngle(for: 2400, maxRPM: 6000)      // 0.40
        let midHigh = FanSpinStepper.stepAngle(for: 4200, maxRPM: 6000)     // 0.70
        let full = FanSpinStepper.stepAngle(for: 6000, maxRPM: 6000)        // 1.00
        let aboveMax = FanSpinStepper.stepAngle(for: 7500, maxRPM: 6000)    // 1.25 -> clamped to 1.00

        XCTAssertEqual(belowFloor, 45, accuracy: 0.001)
        XCTAssertEqual(atFloor, 45, accuracy: 0.001)
        XCTAssertEqual(full, 150, accuracy: 0.001)
        XCTAssertEqual(aboveMax, 150, accuracy: 0.001)
        XCTAssertLessThan(atFloor, midLow)
        XCTAssertLessThan(midLow, midHigh)
        XCTAssertLessThan(midHigh, full)

        // Missing or invalid maxRPM falls back safely and still stays within [45, 150]
        let fallbackLow = FanSpinStepper.stepAngle(for: 1200, maxRPM: nil)
        let fallbackMid = FanSpinStepper.stepAngle(for: 3600, maxRPM: 0)
        let fallbackHigh = FanSpinStepper.stepAngle(for: 6800, maxRPM: -1)
        XCTAssertGreaterThanOrEqual(fallbackLow, 45)
        XCTAssertLessThan(fallbackLow, fallbackMid)
        XCTAssertLessThan(fallbackMid, fallbackHigh)
        XCTAssertLessThanOrEqual(fallbackHigh, 150)
    }

    func testDigitStripLayoutDigitsAndMonotonicUpwardScroll() {
        XCTAssertEqual(DigitStripLayout.digits(of: 0), [0])
        XCTAssertEqual(DigitStripLayout.digits(of: -5), [0])
        XCTAssertEqual(DigitStripLayout.digits(of: 42), [4, 2])
        XCTAssertEqual(DigitStripLayout.digits(of: 2505), [2, 5, 0, 5])

        let h: CGFloat = 18
        // Strip height = 10*h, anchor = 0.5 -> d=0 aligns top cell [0, h] at y = -4*h, d=9 aligns bottom cell at y = +5*h.
        XCTAssertEqual(DigitStripLayout.stripPositionY(for: 0, slotHeight: h), -4 * h, accuracy: 0.001)
        XCTAssertEqual(DigitStripLayout.stripPositionY(for: 9, slotHeight: h), 5 * h, accuracy: 0.001)
        for d in 0..<9 {
            let y1 = DigitStripLayout.stripPositionY(for: d, slotHeight: h)
            let y2 = DigitStripLayout.stripPositionY(for: d + 1, slotHeight: h)
            XCTAssertEqual(y2 - y1, h, accuracy: 0.001)
        }
        // Clamps out-of-range inputs cleanly
        XCTAssertEqual(DigitStripLayout.stripPositionY(for: -3, slotHeight: h), -4 * h, accuracy: 0.001)
        XCTAssertEqual(DigitStripLayout.stripPositionY(for: 15, slotHeight: h), 5 * h, accuracy: 0.001)
    }

    func testRollingDigitsPlanOnlyAnimatesChangedLowOrderSlots() {
        // 2505 -> 2512: '2' and '5' stay still, only tens and ones animate
        let plan = RollingDigitsPlan.plan(from: [2, 5, 0, 5], to: [2, 5, 1, 2], animated: true)
        XCTAssertEqual(plan.slots, [
            .init(fromDigit: 2, digit: 2, shouldAnimate: false),
            .init(fromDigit: 5, digit: 5, shouldAnimate: false),
            .init(fromDigit: 0, digit: 1, shouldAnimate: true),
            .init(fromDigit: 5, digit: 2, shouldAnimate: true)
        ])

        // 99 -> 100: rightmost two digits animate from 9 -> 0, newly introduced leading '1' snaps without bogus jump
        let carry = RollingDigitsPlan.plan(from: [9, 9], to: [1, 0, 0], animated: true)
        XCTAssertEqual(carry.slots, [
            .init(fromDigit: nil, digit: 1, shouldAnimate: false),
            .init(fromDigit: 9, digit: 0, shouldAnimate: true),
            .init(fromDigit: 9, digit: 0, shouldAnimate: true)
        ])

        // Initial render or reduceMotion: zero animations
        let initial = RollingDigitsPlan.plan(from: nil, to: [4, 6], animated: true)
        XCTAssertTrue(initial.slots.allSatisfy { !$0.shouldAnimate })

        let reduced = RollingDigitsPlan.plan(from: [4, 5], to: [4, 6], animated: false)
        XCTAssertTrue(reduced.slots.allSatisfy { !$0.shouldAnimate })
    }

    @MainActor
    func testStatusBarModelAccumulatesSpinOnlyWhileActiveAndUnpaused() {
        let initial = StatusBadge(system: nil, temperatures: .init(cpu: 50, gpu: 48), paused: false, showMemory: true, fanRPM: nil)
        let barModel = StatusBarModel(badge: initial)
        XCTAssertEqual(barModel.fanSpinAngle, 0)

        let idle = StatusBadge(system: nil, temperatures: .init(cpu: 52, gpu: 48), paused: false, showMemory: true, fanRPM: 0)
        XCTAssertEqual(barModel.update(badge: idle, maxFanRPM: 6000), 0)
        XCTAssertEqual(barModel.fanSpinAngle, 0)

        let spin1 = StatusBadge(system: nil, temperatures: .init(cpu: 68, gpu: 60), paused: false, showMemory: true, fanRPM: 2400)
        let delta1 = barModel.update(badge: spin1, maxFanRPM: 6000)
        XCTAssertGreaterThan(delta1, 0)
        let angle1 = barModel.fanSpinAngle
        XCTAssertEqual(angle1, delta1, accuracy: 0.001)

        let spin2 = StatusBadge(system: nil, temperatures: .init(cpu: 72, gpu: 65), paused: false, showMemory: true, fanRPM: 4800)
        let delta2 = barModel.update(badge: spin2, maxFanRPM: 6000)
        XCTAssertGreaterThan(delta2, delta1, "Faster fan RPM should advance angle by a larger step")
        let angle2 = barModel.fanSpinAngle

        let paused = StatusBadge(system: nil, temperatures: .init(cpu: 72, gpu: 65), paused: true, showMemory: true, fanRPM: 4800)
        XCTAssertEqual(barModel.update(badge: paused, maxFanRPM: 6000), 0)
        XCTAssertEqual(barModel.fanSpinAngle, angle2)

        let stopped = StatusBadge(system: nil, temperatures: .init(cpu: 45, gpu: 42), paused: false, showMemory: true, fanRPM: nil)
        XCTAssertEqual(barModel.update(badge: stopped, maxFanRPM: 6000), 0)
        XCTAssertEqual(barModel.fanSpinAngle, angle2)
    }

    @MainActor
    func testStatusBarContentViewSupportsVibrancyPassesThroughHitsAndReusesAtlas() {
        let initial = StatusBadge(system: nil, temperatures: .init(cpu: 46, gpu: 44), paused: false, showMemory: true, fanRPM: 2505)
        let model = StatusBarModel(badge: initial)
        let view = StatusBarContentView(model: model)
        XCTAssertTrue(view.allowsVibrancy)
        XCTAssertNil(view.hitTest(NSPoint(x: 10, y: 10)))

        let initialKey = view.currentAtlasKey
        let next = StatusBadge(system: nil, temperatures: .init(cpu: 47, gpu: 45), paused: false, showMemory: true, fanRPM: 2512)
        view.update(badge: next, maxFanRPM: 6000, animated: true)
        XCTAssertEqual(view.currentAtlasKey, initialKey, "Value updates must reuse the pre-rasterized atlas")

        let aqua = NSAppearance(named: .aqua)!
        let atlas = StatusBarGlyphAtlas(appearance: aqua, scale: 2)
        for style in StatusBarGlyphAtlas.DigitStyle.allCases {
            let strip = atlas.strips[style]
            XCTAssertNotNil(strip)
            XCTAssertGreaterThan(strip?.image.width ?? 0, 0)
            XCTAssertEqual(strip?.image.height, Int(ceil((strip?.slotHeight ?? 0) * 10 * 2)))
        }
        XCTAssertGreaterThan(atlas.fanSprite.image.width, 0)
        XCTAssertGreaterThan(atlas.thermometerSprite.image.width, 0)

        // Verify RollingDigitsLayer only animates changed digits and skips animation when disabled
        let digits = RollingDigitsLayer()
        digits.bounds = CGRect(x: 0, y: 0, width: 38, height: 21)
        digits.applyAtlas(atlas)
        digits.update(value: 2505, style: .medium, suffix: .none, atlas: atlas, animated: false)
        digits.update(value: 2512, style: .medium, suffix: .none, atlas: atlas, animated: true)

        let slotViewports = (digits.sublayers ?? []).filter { $0.masksToBounds && !$0.isHidden }
        XCTAssertEqual(slotViewports.count, 4)
        XCTAssertNil(slotViewports[0].sublayers?.first?.animation(forKey: "roll"))
        XCTAssertNil(slotViewports[1].sublayers?.first?.animation(forKey: "roll"))
        XCTAssertNotNil(slotViewports[2].sublayers?.first?.animation(forKey: "roll"))
        XCTAssertNotNil(slotViewports[3].sublayers?.first?.animation(forKey: "roll"))

        // Reduced motion / animated: false removes any active roll animation
        digits.update(value: 2599, style: .medium, suffix: .none, atlas: atlas, animated: false)
        for viewport in slotViewports {
            XCTAssertNil(viewport.sublayers?.first?.animation(forKey: "roll"))
        }
    }
}
