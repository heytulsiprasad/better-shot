import CryptoKit
import Foundation

/// The signatures for uploads and for links that end, against the examples in the Amazon S3 Developer Guide.
@main
enum R2SigV4Check {
    /// The secret key of the published examples.
    static let publishedSecret = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
    static let secret = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLE"

    static func hex(_ key: SymmetricKey) -> String {
        key.withUnsafeBytes { Data($0).map { String(format: "%02x", $0) }.joined() }
    }

    @MainActor
    static func main() {
        checkAWSOfficialGetObjectVector()
        checkR2UploadStyleVector()
        checkAWSOfficialPresignedURL()
        checkLinkForR2()
        print("All R2 SigV4 checks passed.")
    }

    /// "Example: GET Object" in "Signature Calculations for the Authorization Header".
    @MainActor
    static func checkAWSOfficialGetObjectVector() {
        let canonicalRequest = [
            "GET",
            "/test.txt",
            "",
            "host:examplebucket.s3.amazonaws.com\nrange:bytes=0-9\nx-amz-content-sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\nx-amz-date:20130524T000000Z\n",
            "host;range;x-amz-content-sha256;x-amz-date",
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        ].joined(separator: "\n")

        let canonicalRequestHash = R2SigV4.sha256Hex(canonicalRequest)
        precondition(canonicalRequestHash == "7344ae5b7ee6c3e7e6b0fe0640412a37625d1fbfff95c48bbb2dc43964946972", "canonical request hash mismatch")

        let stringToSign = [
            "AWS4-HMAC-SHA256",
            "20130524T000000Z",
            "20130524/us-east-1/s3/aws4_request",
            canonicalRequestHash,
        ].joined(separator: "\n")

        let signingKey = R2SigV4.deriveSigningKey(secretAccessKey: publishedSecret, dateStamp: "20130524", region: "us-east-1")
        let signature = R2SigV4.hmacHex(key: signingKey, message: stringToSign)
        precondition(signature == "f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41", "final signature mismatch")

        print("PASS: AWS official GET Object SigV4 test vector")
    }

    @MainActor
    static func checkR2UploadStyleVector() {
        let canonicalURI = R2SigV4.uriEncodePath("/mybucket/recordings/abc-123/My File (final).mp4")
        precondition(canonicalURI == "/mybucket/recordings/abc-123/My%20File%20%28final%29.mp4", "URI encoding mismatch")
        precondition(hex(R2SigV4.deriveSigningKey(secretAccessKey: secret, dateStamp: "20240115"))
            == "5a9eda12430c696b70e82fb9774d9d09a92532fb81e1bf096c22eec47cc6b2fc", "R2 signs for the region auto")

        let signature = R2SigV4.sign(
            method: "PUT",
            host: "test-account.r2.cloudflarestorage.com",
            canonicalURI: canonicalURI,
            accessKeyID: "AKIDEXAMPLE",
            secretAccessKey: secret,
            contentType: "video/quicktime",
            date: ISO8601DateFormatter().date(from: "2024-01-15T10:30:00Z")!
        )
        precondition(signature.amzDate == "20240115T103000Z" && signature.contentSHA256 == "UNSIGNED-PAYLOAD", "unexpected signed headers")
        precondition(signature.authorizationHeader == "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20240115/auto/s3/aws4_request, SignedHeaders=content-type;host;x-amz-content-sha256;x-amz-date, Signature=91c4717ab69ef61db3fe119f890325d5c7ce8c19f0c8df7b4e85521e70214491", "authorization header mismatch")

        print("PASS: R2 upload-style SigV4 vector (UNSIGNED-PAYLOAD, region=auto)")
    }

    /// "An Example" in "Authenticating Requests: Using Query Parameters".
    @MainActor
    static func checkAWSOfficialPresignedURL() {
        let link = R2SigV4.presignedURL(
            host: "examplebucket.s3.amazonaws.com",
            canonicalURI: "/test.txt",
            accessKeyID: "AKIAIOSFODNN7EXAMPLE",
            secretAccessKey: publishedSecret,
            seconds: 86_400,
            date: ISO8601DateFormatter().date(from: "2013-05-24T00:00:00Z")!,
            region: "us-east-1"
        )
        precondition(link?.absoluteString == "https://examplebucket.s3.amazonaws.com/test.txt"
            + "?X-Amz-Algorithm=AWS4-HMAC-SHA256"
            + "&X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20130524%2Fus-east-1%2Fs3%2Faws4_request"
            + "&X-Amz-Date=20130524T000000Z&X-Amz-Expires=86400&X-Amz-SignedHeaders=host"
            + "&X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404",
            "the presigned URL differs from the AWS example: \(link?.absoluteString ?? "nil")")

        print("PASS: AWS official presigned GET URL")
    }

    @MainActor
    static func checkLinkForR2() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func link(_ seconds: Int, _ secret: String = secret, name: String = "Shot.png") -> URL {
            R2SigV4.presignedURL(
                host: "test-account.r2.cloudflarestorage.com",
                canonicalURI: R2SigV4.uriEncodePath("/private/s/slug/\(name)"),
                accessKeyID: "AKIDEXAMPLE", secretAccessKey: secret, seconds: seconds, date: start
            )!
        }
        precondition(link(3_600).absoluteString.contains("%2Fauto%2Fs3%2Faws4_request&"), "R2 signs for the region auto")
        precondition(!link(3_600).absoluteString.contains(R2SigV4.uriEncodePath(secret)) && !link(3_600).absoluteString.contains(secret),
                     "the secret must never be in the link")
        let signature = { (link: URL) in link.absoluteString.components(separatedBy: "X-Amz-Signature=").last! }
        precondition(Set([link(3_600), link(3_601), link(3_600, "other"), link(3_600, name: "Other.png")].map(signature)).count == 4,
                     "time, key, and file are all part of the signature")

        precondition(R2SigV4.end(of: link(3_600)) == start.addingTimeInterval(3_600), "the end is the start plus the time")
        precondition(R2SigV4.end(of: link(604_800)) == start.addingTimeInterval(604_800))
        for other in ["https://bettershot.site/s/slug?b=aHR0cHM", "https://share.example.com/s/slug/capture.html",
                      "https://share.example.com/a?X-Amz-Date=soon&X-Amz-Expires=60", "https://share.example.com/a?X-Amz-Date=20130524T000000Z"] {
            precondition(R2SigV4.end(of: URL(string: other)!) == nil, "\(other) has no end")
        }

        print("PASS: links for R2, their signature, and their end")
    }
}
