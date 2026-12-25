import Foundation

/// Answers every request locally, so nothing reaches Cloudflare, and records what was asked for.
final class ShareStubProtocol: URLProtocol, @unchecked Sendable {
    struct Call: Equatable {
        let method: String
        let address: String
        let contentType: String
    }

    nonisolated(unsafe) static var calls: [Call] = []
    nonisolated(unsafe) static var uploadStatus = 200

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let method = request.httpMethod ?? ""
        Self.calls.append(Call(method: method, address: request.url!.absoluteString,
                               contentType: request.value(forHTTPHeaderField: "Content-Type") ?? ""))
        // Nothing has a manifest here, as for a file that was uploaded alone.
        let status = ["GET": 404, "DELETE": 204][method] ?? Self.uploadStatus
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Which bucket a share goes to, what lies beside it, and what its link opens.
@main
enum ShareDeliveryCheck {
    static let storage = "https://acct.r2.cloudflarestorage.com"

    @MainActor
    static func main() async throws {
        precondition(ProcessInfo.processInfo.environment["BETTERSHOT_TESTING"] == "1",
                     "Run through scripts/run-checks.sh to keep the real Keychain isolated")
        URLProtocol.registerClass(ShareStubProtocol.self)
        checkPrivateBucketNames()
        try await checkConnectionTest()
        try await checkUploads()
        try await checkDeletion()
        print("Shares reach the right bucket alone, and links lead back to exactly their own file")
    }

    @MainActor
    static func credentials(bucket: String = "public-shots", privateBucket: String = "private-shots") -> R2Credentials {
        R2Credentials(accountID: "acct", bucket: bucket, publicBaseURL: "https://share.example.com/", useDirectLinks: false,
                      accessKeyID: "test-only-key", secretAccessKey: "test-only-secret", enabled: true, jurisdiction: .standard,
                      privateBucket: privateBucket)
    }

    /// A name that leads into the public bucket would make the end date worthless.
    @MainActor
    static func checkPrivateBucketNames() {
        precondition(credentials().endDateBlocker == nil && credentials(privateBucket: "a1b").endDateBlocker == nil)
        for name in ["", "public-shots", "public-shots/", "public-shots/private", "/public-shots", "../public-shots", "Public-Shots",
                     "public-shots ", "public-shots?x", "public%2Dshots", "ab", "-private", "private-", "priv\u{00E4}t",
                     String(repeating: "a", count: 64)] {
            precondition(credentials(privateBucket: name).endDateBlocker != nil, "\"\(name)\" must not pass as a private bucket")
        }
        // Some people name a folder with the public bucket. All of that bucket is public then.
        for bucket in ["my-shots/public", "/my-shots", "my-shots/", "My-Shots/a/b"] {
            precondition(credentials(bucket: bucket, privateBucket: "my-shots").endDateBlocker?.contains("must not be the public one") == true, bucket)
            precondition(credentials(bucket: bucket, privateBucket: "my-shots-private").endDateBlocker == nil, bucket)
        }
        precondition(credentials().forPrivateBucket.bucket == "private-shots" && credentials().bucket == "public-shots")
        precondition(R2Credentials(accountID: "acct", bucket: "b", publicBaseURL: "", useDirectLinks: false, accessKeyID: "",
                                   secretAccessKey: "", enabled: true, jurisdiction: .eu).endDateBlocker != nil, "no private bucket by default")
    }

    @MainActor
    static func checkConnectionTest() async throws {
        func probed(_ credentials: R2Credentials) async throws -> [String] {
            ShareStubProtocol.calls = []
            try await R2Uploader.testConnection(credentials: credentials)
            return ShareStubProtocol.calls.map(\.address)
        }
        let probe = "bettershot-connection-probe"
        let one = try await probed(credentials(privateBucket: ""))
        precondition(one == ["\(storage)/public-shots/\(probe)"], "without a private bucket the test stays as it was: \(one)")
        let both = try await probed(credentials())
        precondition(both == ["\(storage)/public-shots/\(probe)", "\(storage)/private-shots/\(probe)"], "the test must reach both buckets: \(both)")
        do {
            _ = try await probed(credentials(privateBucket: "public-shots"))
            preconditionFailure("a private bucket that is the public one must fail the test")
        } catch is R2UploadError {}

        let key = "bs_r2_privateBucket"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let store = R2CredentialStore.shared
        precondition(store.privateBucket.isEmpty && store.snapshot().endDateBlocker != nil, "links that end need a choice first")
        store.privateBucket = "private-shots"
        precondition(UserDefaults.standard.string(forKey: key) == "private-shots" && store.snapshot().privateBucket == "private-shots",
                     "the private bucket persists and reaches every upload through the snapshot")
        store.privateBucket = ""
    }

    @MainActor
    static func upload(_ file: URL, itemID: UUID, _ delivery: ShareDelivery, _ credentials: R2Credentials) async throws -> URL {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ShareStubProtocol.self]
        ShareStubProtocol.calls = []
        return try await R2Uploader.performShareUpload(
            itemID: itemID, fileURL: file, title: "Secret title", delivery: delivery, credentials: credentials,
            session: URLSession(configuration: configuration)) { _ in }
    }

    @MainActor
    static func checkUploads() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ShareDeliveryCheck-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let shot = folder.appendingPathComponent("My shot.png"), page = folder.appendingPathComponent("capture.html")
        try Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!.write(to: shot)
        try Data("<!doctype html>".utf8).write(to: page)
        let itemID = UUID()
        let ownSlug = ShareBundle.slug(for: itemID)

        // As it always was: three files at the address of the capture, and a link to the viewer.
        let viewer = try await upload(shot, itemID: itemID, .viewer, credentials())
        precondition(viewer == ShareBundle.pageURL(id: ownSlug, publicBaseURL: "https://share.example.com"))
        precondition(ShareStubProtocol.calls.map(\.address)
            == ["My-shot.png", "poster.jpg", "meta.json"].map { "\(storage)/public-shots/s/\(ownSlug)/\($0)" },
            "a plain share must stay as it is: \(ShareStubProtocol.calls)")

        // A page with a password: nothing beside it, nothing in its address that belongs to the capture.
        let protected = try await upload(page, itemID: itemID, .page, credentials())
        let slug = R2Uploader.slug(fromShareLink: protected.absoluteString)!
        precondition(protected.absoluteString == "https://share.example.com/s/\(slug)/capture.html" && slug != ownSlug)
        precondition(ShareStubProtocol.calls == [.init(method: "PUT", address: "\(storage)/public-shots/s/\(slug)/capture.html", contentType: "text/html")],
                     "a protected page must be uploaded alone: \(ShareStubProtocol.calls)")
        let again = try await upload(page, itemID: itemID, .page, credentials())
        precondition(again != protected, "every protected share has an address of its own")

        // A link that ends: only the private bucket, and a signed address of the same file.
        for (file, name, type) in [(shot, "My-shot.png", "image/png"), (page, "capture.html", "text/html")] {
            let link = try await upload(file, itemID: itemID, .signed(seconds: 3_600), credentials())
            let slug = R2Uploader.slug(fromShareLink: link.absoluteString)!
            let address = "\(storage)/private-shots/s/\(slug)/\(name)"
            precondition(ShareStubProtocol.calls == [.init(method: "PUT", address: address, contentType: type)],
                         "a share that ends must reach only the private bucket: \(ShareStubProtocol.calls)")
            precondition(slug != ownSlug && link.absoluteString.hasPrefix(address + "?X-Amz-Algorithm="))
            precondition(!link.absoluteString.contains("test-only-secret") && !link.absoluteString.contains("share.example.com"))
            precondition(abs(R2SigV4.end(of: link)!.timeIntervalSinceNow - 3_600) < 60, "the hour starts after the upload")
        }

        for name in ["", "public-shots", "public-shots/private"] {
            do {
                _ = try await upload(shot, itemID: itemID, .signed(seconds: 3_600), credentials(privateBucket: name))
                preconditionFailure("\"\(name)\" must stop the upload")
            } catch let error as R2UploadError {
                precondition(ShareStubProtocol.calls.isEmpty, "nothing may leave the Mac without a private bucket: \(error.message)")
            }
        }

        ShareStubProtocol.uploadStatus = 403
        defer { ShareStubProtocol.uploadStatus = 200 }
        for delivery in [ShareDelivery.viewer, .page, .signed(seconds: 3_600)] {
            do {
                _ = try await upload(shot, itemID: itemID, delivery, credentials())
                preconditionFailure("a refused upload must not give a link")
            } catch is R2UploadError {}
        }
    }

    @MainActor
    static func checkDeletion() async throws {
        let own = credentials()
        func file(_ link: String, _ credentials: R2Credentials) -> String? {
            R2Uploader.sharedFile(behind: URL(string: link)!, credentials: credentials).map { "\($0.credentials.bucket)/\($0.slug)/\($0.name)" }
        }
        precondition(file("https://share.example.com/s/abc_-1/capture.html", own) == "public-shots/abc_-1/capture.html")
        precondition(file("\(storage)/private-shots/s/abc/My-shot.png?X-Amz-Date=20130524T000000Z", own) == "private-shots/abc/My-shot.png")
        for link in ["https://bettershot.site/s/abc?b=aHR0cHM6Ly9zaGFyZS5leGFtcGxlLmNvbQ", "https://share.example.com/s/abc",
                     "https://other.example.com/s/abc/capture.html", "http://share.example.com/s/abc/capture.html",
                     "https://share.example.com/s/abc/capture.html?x=1", "https://share.example.com/x/abc/capture.html",
                     "https://share.example.com/s/a%2Fb/capture.html", "https://share.example.com/s/abc/a%20b.png",
                     "https://other.r2.cloudflarestorage.com/private-shots/s/abc/My-shot.png", "\(storage)/other/s/abc/My-shot.png",
                     "\(storage)/public-shots/s/abc/My-shot.png", "\(storage)/private-shots/x/s/abc/My-shot.png",
                     "http://acct.r2.cloudflarestorage.com/private-shots/s/abc/My-shot.png"] {
            precondition(file(link, own) == nil, "\(link) is not a file of this storage")
        }
        precondition(file("\(storage)/private-shots/s/abc/My-shot.png", credentials(privateBucket: "")) == nil)

        ShareStubProtocol.calls = []
        let shared = R2Uploader.sharedFile(behind: URL(string: "\(storage)/private-shots/s/abc/My-shot.png")!, credentials: own)!
        try await R2Uploader.deleteShare(slug: shared.slug, file: shared.name, credentials: shared.credentials)
        let deleted = ShareStubProtocol.calls.filter { $0.method == "DELETE" }.map(\.address)
        precondition(deleted.first == "\(storage)/private-shots/s/abc/My-shot.png"
            && deleted.allSatisfy { $0.hasPrefix("\(storage)/private-shots/s/abc/") }, "deletion must stay with this share: \(deleted)")
        do {
            try await R2Uploader.deleteShare(slug: "abc", file: "..", credentials: own)
            preconditionFailure("a file name that leaves the folder of the share must be refused")
        } catch is R2UploadError {}
    }
}
