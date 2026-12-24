import CryptoKit
import Foundation

@main
enum ProtectedPageCheck {
    static let password = "Straße-42 ünd mehr"
    static let header = ProtectedPage.Header(name: "Quarter report.png", type: "image/png", title: "Figures \u{201C}Q3\u{201D} </script><b>")

    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ProtectedPageCheck-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        checkKeys()
        checkPasswords()
        try checkSeal()
        try checkPage(in: folder)
        try checkLimit(in: folder)
        print("PASS a protected page keeps its secret and opens again")
    }

    static func hex(_ key: SymmetricKey?) -> String {
        key?.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() } ?? "none"
    }

    /// The vectors for PBKDF2-HMAC-SHA256 from RFC 7914.
    static func checkKeys() {
        precondition(ProtectedPage.rounds == 600_000, "OWASP asks for at least this many rounds")
        precondition(hex(ProtectedPage.key(password: "passwd", salt: Array("salt".utf8), rounds: 1))
            == "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc")
        precondition(hex(ProtectedPage.key(password: "Password", salt: Array("NaCl".utf8), rounds: 80_000))
            == "4ddcd8f60b98be21830cee5ef22701f9641a4418d04c0414aeff08876b34ab56")
    }

    static func checkPasswords() {
        for refused in ["", "1234567", "       ", "  1234567  ", "\n\t1234567\r\n"] {
            precondition(!ProtectedPage.acceptable(refused), "too short: \(refused.debugDescription)")
        }
        for accepted in ["12345678", " 12345678 ", "pass word", "\u{1F600}\u{1F600}\u{1F600}\u{1F600}\u{1F600}\u{1F600}\u{1F600}\u{1F600}"] {
            precondition(ProtectedPage.acceptable(accepted), "long enough: \(accepted)")
        }
        precondition(ProtectedPage.normalized("u\u{308}ber alles") == ProtectedPage.normalized(" \u{FC}ber alles\n"))

        let generated = (0..<200).map { _ in ProtectedPage.generatePassword() }
        precondition(Set(generated).count == generated.count, "every generated password is new")
        for password in generated {
            let groups = password.split(separator: "-")
            precondition(groups.count == 4 && groups.allSatisfy { $0.count == 4 }, password)
            precondition(!password.contains { "0o1liIO".contains($0) }, "letters that look alike: \(password)")
            precondition(ProtectedPage.acceptable(password) && ProtectedPage.normalized(password) == password)
        }
    }

    /// What the page does, written a second time with CryptoKit.
    static func open(_ sealed: Data, password: String) throws -> (header: ProtectedPage.Header, file: Data) {
        let bytes = [UInt8](sealed)
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: bytes[16..<28]), ciphertext: bytes[28..<(bytes.count - 16)], tag: bytes.suffix(16))
        let plain = [UInt8](try AES.GCM.open(box, using: ProtectedPage.key(password: password, salt: Array(bytes[..<16]))!))
        let length = plain[..<4].reduce(0) { $0 << 8 | Int($1) }
        return (try JSONDecoder().decode(ProtectedPage.Header.self, from: Data(plain[4..<(4 + length)])), Data(plain[(4 + length)...]))
    }

    static func fails(_ sealed: Data, password: String) -> Bool {
        (try? open(sealed, password: password)) == nil
    }

    static func checkSeal() throws {
        let file = Data((0..<5_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let sealed = try ProtectedPage.seal(file, header: header, password: password)
        let opened = try open(sealed, password: password)
        precondition(opened.header == header && opened.file == file, "the right password gives back the file, its name, type, and title")
        let typedDifferently = try open(sealed, password: "  Straße-42 u\u{308}nd mehr\n")
        precondition(typedDifferently.file == file, "the same password typed or copied differently works too")
        let empty = try open(ProtectedPage.seal(Data(), header: header, password: password), password: password)
        precondition(empty.file.isEmpty)

        precondition(fails(sealed, password: "Straße-42 ünd meh"), "a wrong password must not open it")
        precondition(fails(sealed, password: password.uppercased()), "upper and lower case differ")
        for position in [0, 16, 28, sealed.count / 2, sealed.count - 1] {
            var damaged = sealed
            damaged[damaged.startIndex + position] ^= 1
            precondition(fails(damaged, password: password), "a changed byte at \(position) must be noticed")
        }

        let again = try ProtectedPage.seal(file, header: header, password: password)
        precondition(sealed.prefix(16) != again.prefix(16), "each upload has its own salt")
        precondition(sealed.dropFirst(16).prefix(12) != again.dropFirst(16).prefix(12), "each upload has its own nonce")
        precondition(sealed.dropFirst(28).prefix(64) != again.dropFirst(28).prefix(64))
        do {
            _ = try ProtectedPage.seal(file, header: header, password: " 1234567 ")
            preconditionFailure("a short password must be refused, whoever calls")
        } catch { precondition(error.localizedDescription.contains("at least 8")) }
    }

    static func text(in page: String, after start: String, before end: String) -> String {
        let from = page.range(of: start)!.upperBound
        return String(page[from..<page.range(of: end, range: from..<page.endIndex)!.lowerBound])
    }

    static func checkPage(in folder: URL) throws {
        // More than the page decodes in one step.
        let file = Data((0..<900_000).map { UInt8(truncatingIfNeeded: $0 &* 7 ^ $0 >> 9) })
        let source = folder.appendingPathComponent("source.png")
        try file.write(to: source)
        let url = folder.appendingPathComponent(ProtectedPage.fileName)
        try ProtectedPage.write(source, header: header, password: password, to: url)
        let page = try String(contentsOf: url, encoding: .utf8)

        let data = text(in: page, after: "<script id=\"data\" type=\"application/octet-stream\">", before: "</script>")
        let opened = try open(Data(base64Encoded: data.trimmingCharacters(in: .whitespacesAndNewlines))!, password: password)
        precondition(opened.header == header && opened.file == file, "the page carries the whole file")

        // Nothing readable outside the encrypted part, and nobody to talk to.
        let shell = page.replacingOccurrences(of: data, with: "")
        for secret in ["Quarter", "report", "Figures", "image/png", password, "42", "source.png"] {
            precondition(!shell.contains(secret), "the page shows \(secret)")
        }
        for address in ["http:", "https:", "//", "src=\"", "href=\"", "import ", "import(", "fetch", "XMLHttpRequest", "WebSocket", "sendBeacon", "eval", "innerHTML"] {
            precondition(!shell.contains(address), "the page contains \(address)")
        }
        precondition(shell.allSatisfy(\.isASCII), "the page reads the same in every encoding")

        // The policy comes before everything that it limits, and it fits the one script and the one style.
        let policy = text(in: page, after: "http-equiv=\"Content-Security-Policy\" content=\"", before: "\"")
        precondition(page.range(of: "Content-Security-Policy")!.lowerBound < page.range(of: "<style>")!.lowerBound)
        precondition(policy.hasPrefix("default-src 'none'; ") && !policy.contains("unsafe") && !policy.contains("*") && !policy.contains("'self'"))
        for (tag, directive) in [("script", "script-src"), ("style", "style-src")] {
            let content = text(in: page, after: "<\(tag)>", before: "</\(tag)>")
            let hash = Data(SHA256.hash(data: Data(content.utf8))).base64EncodedString()
            precondition(policy.contains("\(directive) 'sha256-\(hash)';"), "the policy must allow exactly this \(tag)")
            precondition(page.components(separatedBy: "<\(tag)>").count == 2, "there is one \(tag)")
        }
        try checkInNode(page: url, expected: file)
    }

    /// Runs the page's own function, when Node is installed.
    static func checkInNode(page: URL, expected: Data) throws {
        let program = """
        const page = require('fs').readFileSync(process.argv[1], 'utf8');
        const data = page.match(/<script id="data"[^>]*>([^]*?)<\\/script>/)[1];
        const unlock = new Function(page.match(/<script>([^]*?)<\\/script>/)[1] + '\\nreturn unlock;')();
        const digest = file => require('crypto').createHash('sha256').update(file).digest('hex');
        unlock(data, process.argv[2]).then(
          ({ header, file }) => console.log(JSON.stringify([header.name, header.type, header.title, digest(file)])),
          error => console.log(error.name));
        """
        func run(_ arguments: [String]) throws -> (status: Int32, output: String) {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["node"] + arguments
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: output, as: UTF8.self).trimmingCharacters(in: .newlines))
        }
        guard try run(["--version"]).status == 0 else {
            print("Node is not installed, so the page's own script was not run")
            return
        }
        let digest = SHA256.hash(data: expected).map { String(format: "%02x", $0) }.joined()
        for accepted in [password, "\t Straße-42 u\u{308}nd mehr \n"] {
            let result = try run(["-e", program, page.path, accepted])
            let values = try JSONDecoder().decode([String].self, from: Data(result.output.utf8))
            precondition(values == [header.name, header.type, header.title!, digest], "the page's script gives \(result.output)")
        }
        let refused = try run(["-e", program, page.path, "Straße-42 und mehr"])
        precondition(refused.output == "OperationError", "the page tells a wrong password by this name, got \(refused.output)")
        print("The page's own script opens it in Node")
    }

    static func checkLimit(in folder: URL) throws {
        let large = folder.appendingPathComponent("large.mp4")
        precondition(FileManager.default.createFile(atPath: large.path, contents: nil))
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(ProtectedPage.maximumFileSize) + 14_000_000)
        try handle.close()
        let page = folder.appendingPathComponent("large.html")
        do {
            try ProtectedPage.write(large, header: header, password: password, to: page)
            preconditionFailure("a file above the limit must be refused")
        } catch {
            precondition(error.localizedDescription.contains("limit is 100 MB") && error.localizedDescription.contains("114 MB"), error.localizedDescription)
        }
        precondition(!FileManager.default.fileExists(atPath: page.path), "a refused file leaves no page behind")
    }
}
