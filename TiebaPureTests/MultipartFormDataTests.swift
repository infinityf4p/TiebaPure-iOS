import SwiftProtobuf
import XCTest
@testable import TiebaPure

extension TiebaRequestBuilder {
    init(screenScale: Double, screenWidth: Int, screenHeight: Int, clientID: String) {
        self.init(
            screenScale: screenScale, screenWidth: screenWidth, screenHeight: screenHeight,
            clientID: clientID, systemVersion: "18.0", deviceModel: "iPhone"
        )
    }

    static let fixture = Self(screenScale: 3, screenWidth: 1179, screenHeight: 2556, clientID: "fixture")
}

final class MultipartFormDataTests: XCTestCase {
    func testEveryRequestUsesTheCapturedDeviceValues() {
        let builder = TiebaRequestBuilder(
            screenScale: 2, screenWidth: 1640, screenHeight: 2360,
            clientID: "fixture", systemVersion: "18.3.1", deviceModel: "iPad"
        )
        let common = builder.common(account: nil)
        XCTAssertEqual(common.osVersion, "18.3.1")
        XCTAssertEqual(common.model, "iPad")
        for fields in [builder.miniCommonFields(), builder.officialCommonFields()] {
            XCTAssertEqual(fields["_os_version"], "18.3.1")
            XCTAssertEqual(fields["model"], "iPad")
        }
    }

    func testMultipartContainsDataFileAndStoken() throws {
        let body = MultipartFormData(boundary: "--------7da3d81520810*")
        body.addField(name: "_client_version", value: "12.52.1.0")
        body.addField(name: "stoken", value: "stoken")
        body.addFile(name: "data", filename: "file", data: Data([0x08, 0x01]))

        let data = body.finalize()
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertTrue(text.contains("name=\"_client_version\""))
        XCTAssertTrue(text.contains("name=\"stoken\""))
        XCTAssertTrue(text.contains("name=\"data\"; filename=\"file\""))
        XCTAssertTrue(text.hasSuffix("--------7da3d81520810*--\r\n"))
    }

    func testRequestBuilderAddsSTokenAndSerializedProtobuf() throws {
        let builder = TiebaRequestBuilder(
            screenScale: 3,
            screenWidth: 1179,
            screenHeight: 2556,
            clientID: "client"
        )
        let account = Account(
            uid: "42",
            name: "raw",
            displayName: "Raw",
            portrait: "",
            bduss: "bduss",
            stoken: "stoken",
            baiduID: nil,
            tbs: "tbs"
        )

        var request = Tieba_CommonRequest()
        request.clientType = 2

        let multipart = try builder.multipart(protobuf: request, account: account, includeSToken: true)
        let text = try XCTUnwrap(String(data: multipart.body, encoding: .utf8))

        XCTAssertEqual(multipart.contentType, "multipart/form-data; boundary=\(TiebaRequestBuilder.boundary)")
        XCTAssertTrue(text.contains("name=\"stoken\""))
        XCTAssertTrue(text.contains("name=\"data\"; filename=\"file\""))
    }

    func testRequestBuilderCanMatchProtobufPartWithoutMIMEHeader() throws {
        let builder = TiebaRequestBuilder(
            screenScale: 3,
            screenWidth: 1179,
            screenHeight: 2556,
            clientID: "client"
        )
        var request = Tieba_CommonRequest()
        request.clientType = 2

        let multipart = try builder.multipart(
            protobuf: request,
            account: nil,
            includeSToken: false,
            fileContentType: nil
        )
        let expectedHeader = Data(
            "Content-Disposition: form-data; name=\"data\"; filename=\"file\"\r\n\r\n".utf8
        )

        XCTAssertNotNil(multipart.body.range(of: expectedHeader))
        XCTAssertNil(multipart.body.range(of: Data("Content-Type:".utf8)))
    }

    func testCommonRequestCopiesAccountAndDeviceFields() {
        let builder = TiebaRequestBuilder(
            screenScale: 3,
            screenWidth: 1179,
            screenHeight: 2556,
            clientID: "client"
        )
        let account = Account(
            uid: "42",
            name: "raw",
            displayName: "Raw",
            portrait: "",
            bduss: "bduss",
            stoken: "stoken",
            baiduID: nil,
            tbs: "tbs"
        )

        let common = builder.common(account: account)

        XCTAssertEqual(common.bduss, "bduss")
        XCTAssertEqual(common.stoken, "stoken")
        XCTAssertEqual(common.clientID, "client")
        XCTAssertEqual(common.clientVersion, "12.52.1.0")
        XCTAssertEqual(common.userAgent, "tieba/12.52.1.0")
        XCTAssertEqual(common.scrW, 1179)
        XCTAssertEqual(common.scrH, 2556)
        XCTAssertEqual(common.scrDip, 3)

        let reader = builder.common(account: account, version: .threadRead)
        XCTAssertEqual(reader.clientVersion, "22.12.1.0")
        XCTAssertEqual(reader.userAgent, "tieba/22.12.1.0")
        XCTAssertEqual(reader.clientID, common.clientID)
        XCTAssertEqual(reader.bduss, common.bduss)
    }
}
