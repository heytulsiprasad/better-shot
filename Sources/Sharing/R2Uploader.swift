import CryptoKit
import Foundation

struct R2UploadError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Hand-rolled AWS SigV4 signing for direct-to-R2 uploads. No SDK dependency.
enum R2SigV4 {
    static let algorithm = "AWS4-HMAC-SHA256"
    static let unsignedPayload = "UNSIGNED-PAYLOAD"
    static let region = "auto"
    static let service = "s3"

    struct Signature {
        let amzDate: String
        let contentSHA256: String
        let authorizationHeader: String
    }

    static func sign(
        method: String,
        host: String,
        canonicalURI: String,
        accessKeyID: String,
        secretAccessKey: String,
        contentType: String,
        date: Date = Date()
    ) -> Signature {
        let (dateStamp, amzDate) = formattedDates(from: date)
        let payloadHash = unsignedPayload

        let headerLines = [
            "content-type:\(contentType)",
            "host:\(host)",
            "x-amz-content-sha256:\(payloadHash)",
            "x-amz-date:\(amzDate)",
        ]
        let canonicalHeaders = headerLines.map { $0 + "\n" }.joined()
        let signedHeaders = "content-type;host;x-amz-content-sha256;x-amz-date"

        let canonicalRequest = [
            method,
            canonicalURI,
            "",
            canonicalHeaders,
            signedHeaders,
            payloadHash,
        ].joined(separator: "\n")

        let credentialScope = "\(dateStamp)/\(region)/\(service)/aws4_request"
        let stringToSign = [
            algorithm,
            amzDate,
            credentialScope,
            sha256Hex(canonicalRequest),
        ].joined(separator: "\n")

        let signingKey = deriveSigningKey(secretAccessKey: secretAccessKey, dateStamp: dateStamp)
        let signature = hmacHex(key: signingKey, message: stringToSign)

        let authorizationHeader = "\(algorithm) Credential=\(accessKeyID)/\(credentialScope), SignedHeaders=\(signedHeaders), Signature=\(signature)"

        return Signature(amzDate: amzDate, contentSHA256: payloadHash, authorizationHeader: authorizationHeader)
    }

    /// A link to one object for everybody who has it. It works for `seconds` from `date`, seven days at most.
    static func presignedURL(
        host: String,
        canonicalURI: String,
        accessKeyID: String,
        secretAccessKey: String,
        seconds: Int,
        date: Date = Date(),
        region: String = region
    ) -> URL? {
        let (dateStamp, amzDate) = formattedDates(from: date)
        let credentialScope = "\(dateStamp)/\(region)/\(service)/aws4_request"
        let credential = uriEncodePath("\(accessKeyID)/\(credentialScope)").replacingOccurrences(of: "/", with: "%2F")
        let query = [
            "X-Amz-Algorithm=\(algorithm)",
            "X-Amz-Credential=\(credential)",
            "X-Amz-Date=\(amzDate)",
            "X-Amz-Expires=\(seconds)",
            "X-Amz-SignedHeaders=host",
        ].joined(separator: "&")

        let canonicalRequest = [
            "GET",
            canonicalURI,
            query,
            "host:\(host)\n",
            "host",
            unsignedPayload,
        ].joined(separator: "\n")
        let stringToSign = [
            algorithm,
            amzDate,
            credentialScope,
            sha256Hex(canonicalRequest),
        ].joined(separator: "\n")

        let signingKey = deriveSigningKey(secretAccessKey: secretAccessKey, dateStamp: dateStamp, region: region)
        let signature = hmacHex(key: signingKey, message: stringToSign)
        return URL(string: "https://\(host)\(canonicalURI)?\(query)&X-Amz-Signature=\(signature)")
    }

    /// When a signed link stops working; nil for every other link.
    static func end(of link: URL) -> Date? {
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let start = items.first(where: { $0.name == "X-Amz-Date" })?.value.flatMap(dateFormatter().date(from:)),
              let seconds = items.first(where: { $0.name == "X-Amz-Expires" })?.value.flatMap(TimeInterval.init) else { return nil }
        return start.addingTimeInterval(seconds)
    }

    static func deriveSigningKey(secretAccessKey: String, dateStamp: String, region: String = region) -> SymmetricKey {
        let kSecret = SymmetricKey(data: Data("AWS4\(secretAccessKey)".utf8))
        let kDate = hmac(key: kSecret, message: dateStamp)
        let kRegion = hmac(key: SymmetricKey(data: kDate), message: region)
        let kService = hmac(key: SymmetricKey(data: kRegion), message: service)
        return SymmetricKey(data: hmac(key: SymmetricKey(data: kService), message: "aws4_request"))
    }

    static func hmac(key: SymmetricKey, message: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key))
    }

    static func hmacHex(key: SymmetricKey, message: String) -> String {
        hmac(key: key, message: message).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(_ string: String) -> String {
        SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static let unreservedCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")

    static func uriEncodePath(_ path: String) -> String {
        var encoded = ""
        for scalar in path.unicodeScalars {
            if unreservedCharacters.contains(scalar) {
                encoded.unicodeScalars.append(scalar)
            } else if scalar == "/" {
                encoded += "/"
            } else {
                for byte in String(scalar).utf8 {
                    encoded += String(format: "%%%02X", byte)
                }
            }
        }
        return encoded
    }

    private static func formattedDates(from date: Date) -> (dateStamp: String, amzDate: String) {
        let amzDate = dateFormatter().string(from: date)
        return (String(amzDate.prefix(8)), amzDate)
    }

    private static func dateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter
    }
}

/// Where a share goes and what its link opens.
nonisolated enum ShareDelivery: Equatable, Sendable {
    /// The public bucket. The link opens the viewer page, or the file itself with "Copy direct file links".
    case viewer
    /// The public bucket. The uploaded file is a page itself, so nothing may lie beside it that tells more about it.
    case page
    /// The private bucket. The link opens the file itself until it ends.
    case signed(seconds: Int)
}

@MainActor
@Observable
final class R2Uploader {
    static let shared = R2Uploader()

    private(set) var uploadProgress: [UUID: Double] = [:]
    private(set) var uploadingItems: Set<UUID> = []
    private(set) var uploadedURLs: [UUID: String] = [:]
    private(set) var failedItems: [UUID: String] = [:]

    private var activeTasks: [UUID: Task<URL, Error>] = [:]
    /// Carries the uploads. A check puts one here that answers by itself.
    @ObservationIgnored var session = URLSession(configuration: .default)

    private init() {}

    func uploadShare(itemID: UUID, fileURL: URL, title: String?, delivery: ShareDelivery = .viewer) async throws -> URL {
        let credentials = R2CredentialStore.shared.snapshot()
        if let blocker = credentials.shareBlocker {
            throw R2UploadError(message: blocker)
        }

        uploadingItems.insert(itemID)
        uploadProgress[itemID] = 0
        failedItems.removeValue(forKey: itemID)

        let session = session
        let task = Task<URL, Error> {
            try await Self.performShareUpload(
                itemID: itemID,
                fileURL: fileURL,
                title: title,
                delivery: delivery,
                credentials: credentials,
                session: session
            ) { fraction in
                Task { @MainActor in
                    guard R2Uploader.shared.uploadingItems.contains(itemID) else { return }
                    R2Uploader.shared.uploadProgress[itemID] = fraction
                }
            }
        }
        activeTasks[itemID] = task

        do {
            let result = try await task.value
            uploadingItems.remove(itemID)
            uploadProgress.removeValue(forKey: itemID)
            uploadedURLs[itemID] = result.absoluteString
            activeTasks.removeValue(forKey: itemID)
            return result
        } catch {
            uploadingItems.remove(itemID)
            uploadProgress.removeValue(forKey: itemID)
            activeTasks.removeValue(forKey: itemID)
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            failedItems[itemID] = message
            throw error
        }
    }

    func cancel(itemID: UUID) {
        activeTasks[itemID]?.cancel()
        activeTasks.removeValue(forKey: itemID)
        uploadingItems.remove(itemID)
        uploadProgress.removeValue(forKey: itemID)
    }

    nonisolated static func testConnection(credentials: R2Credentials) async throws {
        try await probe(credentials)
        guard !credentials.privateBucket.isEmpty else { return }
        if let blocker = credentials.endDateBlocker { throw R2UploadError(message: blocker) }
        do {
            try await probe(credentials.forPrivateBucket)
        } catch {
            throw R2UploadError(message: "Private bucket: \(error.localizedDescription)")
        }
    }

    nonisolated private static func probe(_ credentials: R2Credentials) async throws {
        guard credentials.isConfigured else {
            throw R2UploadError(message: "Fill in all fields before testing.")
        }

        let probeKey = "bettershot-connection-probe"
        let host = credentials.host
        let canonicalURI = "/" + uriEncodePath(credentials.bucket) + "/" + uriEncodePath(probeKey)
        guard let url = URL(string: "https://\(host)\(canonicalURI)") else {
            throw R2UploadError(message: "Invalid R2 endpoint URL.")
        }

        let contentType = "application/octet-stream"
        let signature = R2SigV4.sign(
            method: "GET",
            host: host,
            canonicalURI: canonicalURI,
            accessKeyID: credentials.accessKeyID,
            secretAccessKey: credentials.secretAccessKey,
            contentType: contentType
        )

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(signature.amzDate, forHTTPHeaderField: "x-amz-date")
        request.setValue(signature.contentSHA256, forHTTPHeaderField: "x-amz-content-sha256")
        request.setValue(signature.authorizationHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw R2UploadError(message: "No response from R2.")
        }
        if (200..<300).contains(http.statusCode) { return }
        if http.statusCode == 404, errorCode(data: data) != "NoSuchBucket" { return }
        throw R2UploadError(message: parseErrorMessage(data: data, statusCode: http.statusCode, credentials: credentials))
    }

    nonisolated static func slug(fromShareLink link: String) -> String? {
        guard let components = URL(string: link)?.pathComponents,
              let index = components.firstIndex(of: "s"),
              index + 1 < components.count else {
            return nil
        }
        return components[index + 1]
    }

    /// What a link to a file itself points at: a direct link, a protected page, or a signed link. Nil for a viewer link
    /// and for storage that is not in Settings.
    nonisolated static func sharedFile(
        behind link: URL,
        credentials: R2Credentials
    ) -> (slug: String, name: String, credentials: R2Credentials)? {
        let path = Array(link.pathComponents.suffix(3))
        guard path.count == 3, path[0] == "s" else { return nil }
        let (slug, name) = (path[1], path[2])
        guard ShareBundle.sanitizedFilename(slug) == slug, ShareBundle.sanitizedFilename(name) == name else { return nil }
        if ShareBundle.directURL(id: slug, filename: name, publicBaseURL: credentials.publicBaseURL) == link {
            return (slug, name, credentials)
        }
        guard credentials.endDateBlocker == nil, link.scheme == "https", link.host == credentials.host,
              link.path == "/\(credentials.privateBucket)/\(ShareBundle.objectPrefix(id: slug))\(name)" else { return nil }
        return (slug, name, credentials.forPrivateBucket)
    }

    /// Removes every object behind a share link: media, poster, and manifest. `file` names the media of a share that
    /// has no manifest.
    nonisolated static func deleteShare(slug: String, file: String? = nil, credentials: R2Credentials) async throws {
        guard credentials.isConfigured else {
            throw R2UploadError(message: "R2 sharing is not configured. Add your credentials in Settings > Sharing.")
        }

        let prefix = ShareBundle.objectPrefix(id: slug)
        var keys = [prefix + ShareBundle.posterFilename, prefix + ShareBundle.manifestFilename]
        if let media = try await manifestMediaFilename(prefix: prefix, credentials: credentials) ?? file {
            guard media != ".", media != "..", !media.isEmpty,
                  ShareBundle.sanitizedFilename(media) == media else {
                throw R2UploadError(message: "The cloud manifest has an invalid media filename. Check this share in your R2 bucket.")
            }
            keys.insert(prefix + media, at: 0)
        }
        for key in keys {
            try await deleteObject(key: key, credentials: credentials)
        }
    }

    nonisolated private static func manifestMediaFilename(
        prefix: String,
        credentials: R2Credentials
    ) async throws -> String? {
        let request = try objectRequest(method: "GET", key: prefix + ShareBundle.manifestFilename, credentials: credentials)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw R2UploadError(message: "No response from R2.")
        }
        if http.statusCode == 404 { return nil }
        guard (200..<300).contains(http.statusCode) else {
            throw R2UploadError(message: parseErrorMessage(data: data, statusCode: http.statusCode, credentials: credentials))
        }
        return (try? JSONDecoder().decode(ShareManifest.self, from: data))?.media
    }

    nonisolated private static func deleteObject(key: String, credentials: R2Credentials) async throws {
        let request = try objectRequest(method: "DELETE", key: key, credentials: credentials)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw R2UploadError(message: "No response from R2.")
        }
        guard (200..<300).contains(http.statusCode) || http.statusCode == 404 else {
            throw R2UploadError(message: parseErrorMessage(data: data, statusCode: http.statusCode, credentials: credentials))
        }
    }

    nonisolated private static func objectRequest(
        method: String,
        key: String,
        credentials: R2Credentials
    ) throws -> URLRequest {
        let host = credentials.host
        let canonicalURI = "/" + uriEncodePath(credentials.bucket) + "/" + uriEncodePath(key)
        guard let url = URL(string: "https://\(host)\(canonicalURI)") else {
            throw R2UploadError(message: "Invalid R2 endpoint URL.")
        }

        let contentType = "application/octet-stream"
        let signature = R2SigV4.sign(
            method: method,
            host: host,
            canonicalURI: canonicalURI,
            accessKeyID: credentials.accessKeyID,
            secretAccessKey: credentials.secretAccessKey,
            contentType: contentType
        )

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(signature.amzDate, forHTTPHeaderField: "x-amz-date")
        request.setValue(signature.contentSHA256, forHTTPHeaderField: "x-amz-content-sha256")
        request.setValue(signature.authorizationHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 60
        return request
    }

    nonisolated static func performShareUpload(
        itemID: UUID,
        fileURL: URL,
        title: String?,
        delivery: ShareDelivery,
        credentials: R2Credentials,
        session: URLSession,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        guard delivery == .viewer else {
            return try await uploadAlone(fileURL, delivery: delivery, credentials: credentials, session: session, progress: progress)
        }
        let id = ShareBundle.slug(for: itemID)
        guard let pageURL = ShareBundle.pageURL(id: id, publicBaseURL: credentials.publicBaseURL) else {
            throw R2UploadError(message: "The Public Bucket URL must start with https:// to build a share link.")
        }

        let contents = await ShareBundle.make(id: id, fileURL: fileURL, title: title)
        let prefix = ShareBundle.objectPrefix(id: id)

        let shareURL: URL
        if credentials.useDirectLinks {
            guard let directURL = ShareBundle.directURL(
                id: id,
                filename: contents.mediaFilename,
                publicBaseURL: credentials.publicBaseURL
            ) else {
                throw R2UploadError(message: "Could not build a direct link to \(contents.mediaFilename).")
            }
            shareURL = directURL
        } else {
            shareURL = pageURL
        }

        try await putObject(
            key: prefix + contents.mediaFilename,
            payload: .file(fileURL),
            contentType: contents.mediaMimeType,
            credentials: credentials,
            session: session,
            progress: progress
        )

        if let posterData = contents.posterData {
            try await putObject(
                key: prefix + ShareBundle.posterFilename,
                payload: .data(posterData),
                contentType: "image/jpeg",
                credentials: credentials,
                session: session
            )
        }

        let manifestData = try JSONEncoder().encode(contents.manifest)
        try await putObject(
            key: prefix + ShareBundle.manifestFilename,
            payload: .data(manifestData),
            contentType: "application/json",
            credentials: credentials,
            session: session
        )

        progress(1)
        return shareURL
    }

    /// Uploads the file and nothing else. The address is always a new one: a recording shared before with the same
    /// `itemID` would lie beside it, open to everybody.
    nonisolated private static func uploadAlone(
        _ fileURL: URL,
        delivery: ShareDelivery,
        credentials: R2Credentials,
        session: URLSession,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let id = ShareBundle.slug(for: UUID())
        let filename = ShareBundle.sanitizedFilename(fileURL.lastPathComponent)
        let key = ShareBundle.objectPrefix(id: id) + filename
        var target = credentials
        if case .signed = delivery {
            if let blocker = credentials.endDateBlocker { throw R2UploadError(message: blocker) }
            target = credentials.forPrivateBucket
        }
        guard let publicURL = ShareBundle.directURL(id: id, filename: filename, publicBaseURL: credentials.publicBaseURL) else {
            throw R2UploadError(message: "The Public Bucket URL must start with https:// to build a share link.")
        }

        try await putObject(
            key: key,
            payload: .file(fileURL),
            contentType: ShareBundle.mimeType(for: fileURL),
            credentials: target,
            session: session,
            progress: progress
        )
        progress(1)

        guard case .signed(let seconds) = delivery else { return publicURL }
        // Signed after the upload, so a slow connection does not use up the time.
        guard let link = R2SigV4.presignedURL(
            host: target.host,
            canonicalURI: "/" + uriEncodePath(target.bucket) + "/" + uriEncodePath(key),
            accessKeyID: target.accessKeyID,
            secretAccessKey: target.secretAccessKey,
            seconds: seconds
        ) else {
            throw R2UploadError(message: "Invalid R2 endpoint URL.")
        }
        return link
    }

    private enum Payload: Sendable {
        case file(URL)
        case data(Data)
    }

    nonisolated private static func putObject(
        key: String,
        payload: Payload,
        contentType: String,
        credentials: R2Credentials,
        session: URLSession,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let host = credentials.host
        let canonicalURI = "/" + uriEncodePath(credentials.bucket) + "/" + uriEncodePath(key)
        guard let uploadURL = URL(string: "https://\(host)\(canonicalURI)") else {
            throw R2UploadError(message: "Invalid R2 endpoint URL.")
        }

        let signature = R2SigV4.sign(
            method: "PUT",
            host: host,
            canonicalURI: canonicalURI,
            accessKeyID: credentials.accessKeyID,
            secretAccessKey: credentials.secretAccessKey,
            contentType: contentType
        )

        var request = URLRequest(url: uploadURL)
        request.httpMethod = "PUT"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(signature.amzDate, forHTTPHeaderField: "x-amz-date")
        request.setValue(signature.contentSHA256, forHTTPHeaderField: "x-amz-content-sha256")
        request.setValue(signature.authorizationHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 600

        let data: Data
        let response: URLResponse
        switch payload {
        case .file(let url):
            let delegate = R2UploadProgressDelegate(onProgress: progress ?? { _ in })
            (data, response) = try await session.upload(for: request, fromFile: url, delegate: delegate)
        case .data(let body):
            (data, response) = try await session.upload(for: request, from: body)
        }

        guard let http = response as? HTTPURLResponse else {
            throw R2UploadError(message: "No response from R2.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw R2UploadError(message: parseErrorMessage(data: data, statusCode: http.statusCode, credentials: credentials))
        }
    }

    nonisolated private static func uriEncodePath(_ path: String) -> String {
        R2SigV4.uriEncodePath(path)
    }

    nonisolated private static func parseErrorMessage(data: Data, statusCode: Int, credentials: R2Credentials) -> String {
        guard let text = String(data: data, encoding: .utf8), let code = extractXMLValue(tag: "Code", from: text) else {
            return "R2 request failed with status \(statusCode)."
        }
        var message = code
        if let detail = extractXMLValue(tag: "Message", from: text), !detail.isEmpty {
            message = "\(code): \(detail)"
        }
        guard code == "AccessDenied" else { return message }
        return "\(message). If the keys are correct, set Jurisdiction in Settings > Sharing to match the bucket (requests went to \(credentials.host))."
    }

    nonisolated private static func errorCode(data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return extractXMLValue(tag: "Code", from: text)
    }

    nonisolated private static func extractXMLValue(tag: String, from xml: String) -> String? {
        guard let openRange = xml.range(of: "<\(tag)>"), let closeRange = xml.range(of: "</\(tag)>"),
              openRange.upperBound <= closeRange.lowerBound else {
            return nil
        }
        return String(xml[openRange.upperBound..<closeRange.lowerBound])
    }
}

private final class R2UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard totalBytesExpectedToSend > 0 else { return }
        onProgress(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
    }
}
