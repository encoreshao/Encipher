import CoreImage
import CoreImage.CIFilterBuiltins
import EncipherModels
import Foundation
import Testing
@testable import EncipherUtilities

@Suite struct QRCodeReaderTests {
    private func png(_ text: String) throws -> Data {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        let code = try #require(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let page = code.composited(over: CIImage(color: .white).cropped(to: code.extent.insetBy(dx: -80, dy: -80)))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        return try #require(CIContext().pngRepresentation(of: page, format: .RGBA8, colorSpace: space))
    }

    @Test func readsAVerificationCodeSetup() throws {
        let uri = "otpauth://totp/GitHub:octocat?secret=JBSWY3DPEHPK3PXP&issuer=GitHub"
        let texts = QRCodeReader.texts(inImage: try png(uri))
        #expect(texts == [uri])
        #expect(try OTPAuthURI(#require(texts.first)).issuer == "GitHub")
    }

    @Test func otherInputsGiveNoCode() throws {
        #expect(QRCodeReader.texts(inImage: Data("not an image".utf8)).isEmpty)
        #expect(QRCodeReader.texts(inImage: try png("https://example.com")) == ["https://example.com"])
    }
}
