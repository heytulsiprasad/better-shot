import CommonCrypto
import CryptoKit
import Foundation

/// One HTML page with an encrypted picture or video inside. It asks for the password and decrypts in the browser, so
/// the bucket never holds anything readable: not the file, its name, its type, or its title.
nonisolated enum ProtectedPage {
    static let fileName = "capture.html"
    static let minimumPasswordLength = 8
    static let maximumFileSize = 100_000_000
    static let rounds = 600_000
    private static let saltLength = 16

    /// What the page needs to show the file. It is encrypted together with the file.
    struct Header: Codable, Equatable {
        let name: String
        let type: String
        let title: String?
    }

    enum Problem: LocalizedError {
        case tooLarge(Int)
        case shortPassword
        case noKey

        var errorDescription: String? {
            switch self {
            case .tooLarge(let size):
                "With a password a share can have at most 100 MB. This one has \(size / 1_000_000) MB."
            case .shortPassword: "The password needs at least \(ProtectedPage.minimumPasswordLength) characters."
            case .noKey: "macOS could not make a key from this password. Nothing was uploaded."
            }
        }
    }

    /// Writes the page for `file` to `page`. Salt and nonce are new each time, so two shares never look alike.
    static func write(_ file: URL, header: Header, password: String, to page: URL) throws {
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        guard size <= maximumFileSize else { throw Problem.tooLarge(size) }
        let sealed = try seal(Data(contentsOf: file), header: header, password: password)
        let (head, tail) = html()
        try Data(head.utf8).write(to: page)
        let handle = try FileHandle(forWritingTo: page)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: sealed.base64EncodedData())
        try handle.write(contentsOf: Data(tail.utf8))
    }

    /// Salt, nonce, ciphertext, and tag in one row. Inside: the length of the header in four bytes, the header, the file.
    static func seal(_ file: Data, header: Header, password: String) throws -> Data {
        guard acceptable(password) else { throw Problem.shortPassword }
        let salt = (0..<saltLength).map { _ in UInt8.random(in: .min ... .max) }
        guard let key = key(password: password, salt: salt) else { throw Problem.noKey }
        let about = try JSONEncoder().encode(header)
        var plain = Data(capacity: 4 + about.count + file.count)
        withUnsafeBytes(of: UInt32(about.count).bigEndian) { plain.append(contentsOf: $0) }
        plain.append(about)
        plain.append(file)
        guard let box = try AES.GCM.seal(plain, using: key).combined else { throw Problem.noKey }
        return Data(salt) + box
    }

    static func key(password: String, salt: [UInt8], rounds: Int = rounds) -> SymmetricKey? {
        let secret = normalized(password).utf8.map { CChar(bitPattern: $0) }
        var key = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret, secret.count, salt, salt.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &key, key.count)
        return status == kCCSuccess ? SymmetricKey(data: key) : nil
    }

    // MARK: - Password

    /// The page does the same, so an accent typed in another way and a space from copying do not matter.
    static func normalized(_ password: String) -> String {
        password.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n")).precomposedStringWithCanonicalMapping
    }

    static func acceptable(_ password: String) -> Bool {
        normalized(password).count >= minimumPasswordLength
    }

    /// Four groups of four, without letters that look alike. That is about 79 bits.
    static func generatePassword() -> String {
        let letters = Array("abcdefghjkmnpqrstuvwxyz23456789")
        return (0..<4).map { _ in String((0..<4).map { _ in letters.randomElement()! }) }.joined(separator: "-")
    }

    // MARK: - Page

    /// The page before and after the encrypted data. The policy names the only script and the only style by their
    /// hashes and allows no connection at all, so nothing can be added or sent.
    static func html() -> (head: String, tail: String) {
        func hash(_ text: String) -> String {
            "'sha256-\(Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString())'"
        }
        let policy = "default-src 'none'; script-src \(hash(script)); style-src \(hash(style)); img-src blob:; media-src blob:; form-action 'none'; base-uri 'none'"
        let head = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(policy)">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="robots" content="noindex, nofollow">
        <meta name="referrer" content="no-referrer">
        <title>Protected capture</title>
        <style>\(style)</style>
        </head>
        <body>
        <form id="form">
        <h1>This capture has a password</h1>
        <p>The person who sent you the link also has the password for it.</p>
        <label for="password">Password</label>
        <input id="password" type="password" autocomplete="off" autocapitalize="off" spellcheck="false" required autofocus>
        <button id="open">Open</button>
        <p id="status" role="status"></p>
        <noscript><p>Turn on JavaScript to open this capture. It is decrypted here in your browser.</p></noscript>
        </form>
        <main id="capture" hidden></main>
        <script id="data" type="application/octet-stream">
        """
        let tail = """
        </script>
        <script>\(script)</script>
        </body>
        </html>

        """
        return (head, tail)
    }

    private static let style = """
    :root { color-scheme: light dark; font: 16px/1.45 system-ui, sans-serif; }
    * { box-sizing: border-box; }
    body { margin: 0; min-height: 100vh; min-height: 100dvh; display: grid; place-items: center; padding: 24px; background: Canvas; color: CanvasText; }
    [hidden] { display: none; }
    form { width: 100%; max-width: 340px; display: grid; gap: 12px; }
    h1 { margin: 0; font-size: 20px; line-height: 1.25; }
    p { margin: 0; opacity: 0.72; }
    label { margin-top: 8px; font-size: 14px; font-weight: 600; }
    input, button, a { font: inherit; border-radius: 8px; padding: 10px 12px; }
    input { width: 100%; border: 1px solid GrayText; background: Field; color: FieldText; }
    button, a { border: 0; background: #0a66d6; color: #fff; font-weight: 600; text-align: center; text-decoration: none; cursor: pointer; }
    button:disabled { opacity: 0.55; cursor: default; }
    :focus-visible { outline: 3px solid #0a66d6; outline-offset: 2px; }
    #status { min-height: 2.9em; }
    #status.problem { color: light-dark(#b3261e, #ff8a80); opacity: 1; }
    main { width: 100%; display: grid; gap: 16px; justify-items: center; }
    main h1 { overflow-wrap: anywhere; text-align: center; }
    img, video { display: block; max-width: 100%; border-radius: 8px; }
    video { max-height: calc(100vh - 170px); }
    """

    /// `unlock` is the counterpart of `seal`. `Tests/ProtectedPageCheck.swift` runs it as it stands here.
    private static let script = """
    'use strict';

    function decode(text) {
      const data = text.trim();
      const padding = data.endsWith('==') ? 2 : data.endsWith('=') ? 1 : 0;
      const bytes = new Uint8Array(data.length / 4 * 3 - padding);
      const step = 1 << 20;
      for (let start = 0, at = 0; start < data.length; start += step) {
        const part = atob(data.slice(start, start + step));
        for (let index = 0; index < part.length; index++) bytes[at++] = part.charCodeAt(index);
      }
      return bytes;
    }

    async function unlock(text, password) {
      const bytes = decode(text);
      const secret = new TextEncoder().encode(password.replace(/^[ \\t\\r\\n]+|[ \\t\\r\\n]+$/g, '').normalize('NFC'));
      const material = await crypto.subtle.importKey('raw', secret, 'PBKDF2', false, ['deriveKey']);
      const key = await crypto.subtle.deriveKey(
        { name: 'PBKDF2', hash: 'SHA-256', salt: bytes.subarray(0, \(saltLength)), iterations: \(rounds) },
        material, { name: 'AES-GCM', length: 256 }, false, ['decrypt']);
      const plain = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: bytes.subarray(\(saltLength), \(saltLength + 12)) },
        key, bytes.subarray(\(saltLength + 12)));
      const length = new DataView(plain).getUint32(0);
      const header = JSON.parse(new TextDecoder().decode(new Uint8Array(plain, 4, length)));
      return { header, file: new Uint8Array(plain, 4 + length) };
    }

    function show({ header, file }) {
      const type = /^(image|video)\\/[\\w.+-]+$/.test(header.type) ? header.type : 'application/octet-stream';
      const address = URL.createObjectURL(new Blob([file], { type }));
      const capture = document.getElementById('capture');
      if (header.title) {
        const title = document.createElement('h1');
        title.textContent = header.title;
        capture.append(title);
      }
      if (type.startsWith('image/')) {
        const image = document.createElement('img');
        image.alt = header.title || header.name;
        image.src = address;
        capture.append(image);
      } else if (type.startsWith('video/')) {
        const video = document.createElement('video');
        video.controls = true;
        video.playsInline = true;
        video.src = address;
        capture.append(video);
      }
      const download = document.createElement('a');
      download.href = address;
      download.download = header.name;
      download.textContent = 'Download';
      capture.append(download);
      document.title = header.title || header.name;
      document.getElementById('form').remove();
      document.getElementById('data').remove();
      capture.hidden = false;
      capture.tabIndex = -1;
      capture.focus();
    }

    async function submit(event) {
      event.preventDefault();
      const field = document.getElementById('password');
      const button = document.getElementById('open');
      const status = document.getElementById('status');
      status.className = '';
      status.textContent = 'Opening\\u2026';
      button.disabled = true;
      await new Promise(resolve => setTimeout(resolve, 30));
      try {
        if (!globalThis.crypto || !crypto.subtle) throw new Error('This page needs an https address.');
        show(await unlock(document.getElementById('data').textContent, field.value));
      } catch (error) {
        status.className = 'problem';
        status.textContent = error.name === 'OperationError'
          ? 'That is not the password. Check it and try again.'
          : 'This browser could not open the capture. ' + error.message;
        button.disabled = false;
        field.select();
      }
    }

    if (globalThis.document) document.getElementById('form').addEventListener('submit', submit);
    """
}
