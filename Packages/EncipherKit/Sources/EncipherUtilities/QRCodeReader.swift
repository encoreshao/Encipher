import Foundation
import Vision

public enum QRCodeReader {
    /// The text of every QR code in an image file's data; empty if there is none or it isn't an image.
    public static func texts(inImage data: Data) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try? VNImageRequestHandler(data: data).perform([request])
        return (request.results ?? []).compactMap(\.payloadStringValue)
    }
}
