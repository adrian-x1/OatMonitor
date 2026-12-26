import XCTest
@testable import FanCore

final class SMCReadOnlyTests: XCTestCase {
    func testPowerTypesUsePerTypeByteOrder() {
        let decode = SMCReadOnlyClient.decode
        XCTAssertEqual(decode("PSTR", 0x666C7420, [0, 0, 0xCA, 0x41]), 25.25)
        XCTAssertEqual(decode("B0AV", 0x75693136, [0x58, 0x30]), 12376)
        XCTAssertEqual(decode("B0AC", 0x73693136, [0xE1, 0xFF]), -31)
        XCTAssertEqual(decode("TB0T", 0x73703738, [0xFC, 0x80]), -3.5)
        XCTAssertEqual(decode("TB0T", 0x66706532, [0, 135]), 33.75)
    }

    func testRejectsMismatchedTypesLengthsAndInvalidValues() {
        let decode = SMCReadOnlyClient.decode
        XCTAssertNil(decode("B0AV", 0x73693136, [0x58, 0x30]))
        XCTAssertNil(decode("PSTR", 0x666C7420, [0, 0, 0]))
        XCTAssertNil(decode("PSTR", 0x666C7420, [0, 0, 0, 0]))
        XCTAssertEqual(decode("PDTR", 0x666C7420, [0, 0, 0, 0]), 0)
        XCTAssertNil(decode("PDBR", 0x666C7420, [0, 0, 0, 0]))
        XCTAssertNil(decode("PDBR", 0x666C7420, [0xCD, 0xCC, 0x4C, 0x3D])) // exactly 0.05 W in flt
        XCTAssertNil(decode("TB0T", 0x73703738, [81, 0]))
        XCTAssertNil(decode("B0AC", 0x73693136, [0, 128]))
        XCTAssertNil(decode("D4JI", 0x666C7420, [0, 0, 0xC0, 0x7F]))
        XCTAssertTrue(SMCReadOnlyClient.read(["F0Ac", "D5JV", "PSTRextra"]).isEmpty)
    }
}
