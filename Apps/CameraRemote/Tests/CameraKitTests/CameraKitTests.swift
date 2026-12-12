@testable import CameraKit
import Foundation
import Testing

struct EOSValuesTests {
    @Test func apertures() {
        #expect(EOSValues.aperture(0x08) == "f1.0")
        #expect(EOSValues.aperture(0x20) == "f2.8")
        #expect(EOSValues.aperture(0x28) == "f4.0")
        #expect(EOSValues.aperture(0x30) == "f5.6")
        #expect(EOSValues.aperture(0x40) == "f11")
        #expect(EOSValues.aperture(0x50) == "f22")
    }

    @Test func shutterSpeeds() {
        #expect(EOSValues.shutterSpeed(0x0C) == "BULB")
        #expect(EOSValues.shutterSpeed(0x10) == "30\"")
        #expect(EOSValues.shutterSpeed(0x38) == "1\"")
        #expect(EOSValues.shutterSpeed(0x68) == "1/60")
        #expect(EOSValues.shutterSpeed(0x70) == "1/125")
        #expect(EOSValues.shutterSpeed(0xA0) == "1/8000")
    }

    @Test func isoValues() {
        #expect(EOSValues.iso(0) == "Auto")
        #expect(EOSValues.iso(0x48) == "100")
        #expect(EOSValues.iso(0x4B) == "125")
        #expect(EOSValues.iso(0x68) == "1600")
        #expect(EOSValues.iso(0x80) == "12800")
    }

    @Test func exposureCompensation() {
        #expect(EOSValues.exposureCompensation(0x00) == "0")
        #expect(EOSValues.exposureCompensation(0x08) == "+1")
        #expect(EOSValues.exposureCompensation(0x03) == "+1/3")
        #expect(EOSValues.exposureCompensation(0x0D) == "+1 2/3")
        #expect(EOSValues.exposureCompensation(0xF8) == "-1")
        #expect(EOSValues.exposureCompensation(0xFB) == "-2/3")
    }
}

struct PTPTests {
    @Test func commandContainer() {
        let data = PTP.command(code: PTP.Operation.eosRemoteReleaseOn, transactionID: 7, params: [3, 0])
        #expect([UInt8](data) == [20, 0, 0, 0, 1, 0, 0x28, 0x91, 7, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0])
    }

    @Test func responseCode() {
        var response = Data()
        response.appendLE(UInt32(12))
        response.appendLE(UInt16(3))
        response.appendLE(UInt16(0x2001))
        response.appendLE(UInt32(7))
        #expect(PTP.responseCode(response) == PTP.Response.ok)
        #expect(PTP.responseCode(Data([1, 2, 3])) == nil)
    }

    @Test func eosEvents() {
        var data = Data()
        // Aperture changed to f/2.8
        data.appendLE(UInt32(16)); data.appendLE(UInt32(0xC189)); data.appendLE(UInt32(0xD101)); data.appendLE(UInt32(0x20))
        // ISO list: Auto, 100, 200
        data.appendLE(UInt32(32)); data.appendLE(UInt32(0xC18A)); data.appendLE(UInt32(0xD103))
        data.appendLE(UInt32(3)); data.appendLE(UInt32(3))
        data.appendLE(UInt32(0)); data.appendLE(UInt32(0x48)); data.appendLE(UInt32(0x50))
        // Terminator
        data.appendLE(UInt32(8)); data.appendLE(UInt32(0))
        #expect(PTP.parseEOSEvents(data) == [
            .propertyChanged(property: 0xD101, value: 0x20),
            .availableListChanged(property: 0xD103, values: [0, 0x48, 0x50]),
        ])
    }

    @Test func viewfinderJPEG() {
        let jpeg: [UInt8] = [0xFF, 0xD8, 0x01, 0x02, 0xFF, 0xD9]
        var data = Data()
        data.appendLE(UInt32(8 + jpeg.count)); data.appendLE(UInt32(1)); data.append(contentsOf: jpeg)
        data.appendLE(UInt32(12)); data.appendLE(UInt32(4)); data.appendLE(UInt32(0))
        #expect(PTP.viewfinderJPEG(data) == Data(jpeg))
    }
}

struct CCAPITests {
    @Test func endpointsPickNewestVersion() {
        var endpoints = CCAPI.Endpoints(base: URL(string: "http://192.168.1.2:8080")!)
        endpoints.load(listing: [
            "ver100": [
                ["path": "http://192.168.1.2:8080/ccapi/ver100/deviceinformation", "get": true],
                ["path": "http://192.168.1.2:8080/ccapi/ver100/devicestatus/battery", "get": true],
            ],
            "ver110": [
                ["path": "http://192.168.1.2:8080/ccapi/ver110/devicestatus/battery", "get": true],
            ],
        ])
        #expect(endpoints.url("/devicestatus/battery").absoluteString == "http://192.168.1.2:8080/ccapi/ver110/devicestatus/battery")
        #expect(endpoints.url("/deviceinformation").absoluteString == "http://192.168.1.2:8080/ccapi/ver100/deviceinformation")
        #expect(
            endpoints.url("/shooting/liveview/flip").absoluteString
                == "http://192.168.1.2:8080/ccapi/ver100/shooting/liveview/flip"
        )
        #expect(
            endpoints.contentURL("http://10.0.0.9:8080/ccapi/ver110/contents/sd/100CANON/IMG_0001.JPG")?.absoluteString
                == "http://192.168.1.2:8080/ccapi/ver110/contents/sd/100CANON/IMG_0001.JPG"
        )
    }

    @Test func pollingParsesSettingsAndContents() {
        let result = CCAPI.parsePolling([
            "av": ["value": "f4.0", "ability": ["f2.8", "f4.0", "f5.6"]],
            "iso": ["value": "auto", "ability": ["auto", "100"]],
            "addedcontents": ["/ccapi/ver110/contents/sd/100CANON/IMG_0002.CR3"],
            "battery": ["name": "LP-E6NH", "kind": "battery", "level": "full"],
            "unknown": 1,
        ])
        #expect(result.properties.count == 2)
        #expect(result.properties.first { $0.0 == .aperture }?.1 == PropertyState(value: "f4.0", options: ["f2.8", "f4.0", "f5.6"]))
        #expect(result.addedContents == ["/ccapi/ver110/contents/sd/100CANON/IMG_0002.CR3"])
        #expect(result.battery == "Full")
    }

    @Test func displayValues() {
        #expect(CCAPI.displayValue("+1_1/3") == "+1 1/3")
    }

    @Test func blePairingPayload() {
        #expect([UInt8](CanonBLE.pairingPayload(name: "Remote")) == [0x03] + Array("Remote".utf8))
    }
}

struct CanonBLEDetectionTests {
    @Test func recognisesCanonCameras() {
        #expect(CanonBLE.isCanonCamera(name: "EOS R6", services: []))
        #expect(CanonBLE.isCanonCamera(name: nil, services: [CanonBLE.service]))
        #expect(!CanonBLE.isCanonCamera(name: "AirPods", services: []))
        #expect(!CanonBLE.isCanonCamera(name: nil, services: []))
    }
}

struct EOSObjectAddedTests {
    @Test func parsesNewFile() {
        var record = Data()
        let name = Array("IMG_0042.JPG".utf8) + [0]
        let size = 8 + 4 * 7 + name.count
        record.appendLE(UInt32(size)); record.appendLE(UInt32(0xC181))
        record.appendLE(UInt32(0x9000_0042))  // object handle
        record.appendLE(UInt32(0x0001_0001))  // storage
        record.appendLE(UInt32(0x3801))       // format: JPEG
        record.appendLE(UInt32(0)); record.appendLE(UInt32(8_000_000))
        record.appendLE(UInt32(0x9000_0001)); record.appendLE(UInt32(0))
        record.append(contentsOf: name)
        record.appendLE(UInt32(8)); record.appendLE(UInt32(0))
        #expect(PTP.parseEOSEvents(record) == [.objectAdded(handle: 0x9000_0042, filename: "IMG_0042.JPG")])
    }
}
