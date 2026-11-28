import CoreGraphics
import Testing
@testable import AdaptiveMusicPlayer

@Suite("WindowScreenFitting Tests")
struct WindowScreenFittingTests {
    private let visibleFrame = CGRect(x: 0, y: 70, width: 1440, height: 830)

    @Test("Leaves window unchanged when already inside visible frame")
    func unchangedWhenInsideVisibleFrame() {
        let frame = CGRect(x: 200, y: 150, width: 520, height: 600)
        #expect(WindowScreenFitting.fittedFrame(for: frame, within: visibleFrame) == frame)
    }

    @Test("Shifts window up when bottom extends below visible frame")
    func shiftsUpWhenBottomOverflows() {
        let frame = CGRect(x: 300, y: -120, width: 520, height: 700)
        #expect(
            WindowScreenFitting.fittedFrame(for: frame, within: visibleFrame)
                == CGRect(x: 300, y: 70, width: 520, height: 700)
        )
    }

    @Test("Caps height and aligns inside visible frame when taller than screen")
    func capsHeightWhenTallerThanVisibleFrame() {
        let frame = CGRect(x: 300, y: -50, width: 520, height: 950)
        #expect(
            WindowScreenFitting.fittedFrame(for: frame, within: visibleFrame)
                == CGRect(x: 300, y: 70, width: 520, height: 830)
        )
    }

    @Test("Clamps horizontal overflow on left and right edges")
    func clampsHorizontally() {
        let rightOverflow = CGRect(x: 1100, y: 200, width: 520, height: 400)
        #expect(
            WindowScreenFitting.fittedFrame(for: rightOverflow, within: visibleFrame)
                == CGRect(x: 920, y: 200, width: 520, height: 400)
        )

        let leftOverflow = CGRect(x: -100, y: 200, width: 520, height: 400)
        #expect(
            WindowScreenFitting.fittedFrame(for: leftOverflow, within: visibleFrame)
                == CGRect(x: 0, y: 200, width: 520, height: 400)
        )
    }
}
