// Which game is streamed in a cloud gaming page, and a still of it, for the library's Continue row (ios-app/cloud_games.mm).
// Compiled into each page (tools/build-apps.sh). The game's name and address come from what the service shows in its own page:
//   GeForce NOW  the title "<game> on GeForce NOW"; its number (cmsId) from the address or, as that seldom has it, from the page's
//                request for a session; opened again as its own share links do
//   Xbox         /stream/<product>/<name>, /launch/<name>/<product>
//   Luna         /game/<name>/<product>
// Pages of other hosts (signing in) are never looked at.
import UIKit
import WebKit

enum CloudGame {
    struct Found: Equatable {
        var name: String
        var open: String  // the address that brings the player back to it; empty for the service's first page
    }

    // Set before the page is made (XenithAppStart): a game's address instead of the service's first page.
    static var start: URL?

    // The address that also starts the game. GeForce NOW's and Xbox's do; Luna's is the game's page, which presses its own
    // Play button when it is asked to, in the browser instead of looking for an app. The card keeps the plain address.
    static func playing(_ url: URL) -> URL {
        guard service(of: url.host ?? "") == "luna", url.path.contains("/game/"),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.queryItems = [URLQueryItem(name: "autoplay", value: "1"), URLQueryItem(name: "target", value: "browser")]
        return parts.url ?? url
    }

    private static weak var streaming: WKWebView?
    private static var game: Found?
    private static var visited: Found?  // the game's page seen last, for a stream whose own page does not name it
    private static var lastLine = ""

    // MARK: What a page says

    static func service(of host: String) -> String? {
        let host = host.lowercased()
        if host == "play.geforcenow.com" { return "geforce" }
        if host == "play.xbox.com" || host == "www.xbox.com" { return "xbox" }
        if host.hasPrefix("luna.amazon.") { return "luna" }
        return nil
    }

    private static func plain(_ text: String) -> String {
        String(text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
        })
    }

    // "assassins-creed-iii" as a name, for a page that says it nowhere else.
    static func name(fromSlug slug: String) -> String {
        let words = slug.split(whereSeparator: { "-_ +".contains($0) }).map { $0.lowercased() }
        let numerals: Set = ["ii", "iii", "iv", "vi", "vii", "viii", "ix", "xi", "xii", "xiii", "xiv", "xv", "xvi"]
        let small: Set = ["of", "the", "and", "a", "an", "in", "on", "to", "for", "at", "from"]
        let letters: Set = ["ea", "fc", "nba", "nfl", "nhl", "mlb", "ufc", "wwe", "gta", "pga", "f1", "lego", "dlc", "2k"]
        return words.enumerated().map { at, word in
            numerals.contains(word) || letters.contains(word) ? word.uppercased() : at > 0 && small.contains(word) ? word : word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    private static func tidy(_ text: String) -> String {
        text.replacingOccurrences(of: "[™®©]", with: "", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // The name as the page writes it when it is the slug's game, else made from the slug.
    private static func name(slug: String, from texts: [String]) -> String {
        for text in texts {
            for part in [text] + text.components(separatedBy: CharacterSet(charactersIn: "|–—")) + text.components(separatedBy: " - ") {
                if !slug.isEmpty, plain(part) == plain(slug) { return tidy(part) }
            }
        }
        return name(fromSlug: slug)
    }

    static func identify(url: URL, title: String, media: String, tapped: String, session: String = "") -> Found? {
        guard let host = url.host, let service = service(of: host) else { return nil }
        let parts = url.path.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
        let texts = [title, media, tapped]
        switch service {
        case "xbox":
            if parts.contains("consoles") || parts.contains("remoteplay") { return nil }  // the player's own console
            guard let at = parts.firstIndex(where: { ["stream", "launch", "game-hub", "products", "games"].contains($0) }) else { return nil }
            let rest = parts[(at + 1)...]
            guard let product = rest.first(where: { $0.range(of: "^[0-9A-Za-z]{12}$", options: .regularExpression) != nil && $0.contains(where: \.isNumber) })
            else { return nil }
            let slug = rest.first { $0 != product } ?? ""
            let name = slug.isEmpty ? fromTitle(title, service: "Xbox") : name(slug: slug, from: texts)
            guard let name, !name.isEmpty else { return nil }
            let end = slug.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(["-"])) ?? ""
            return Found(name: name, open: "https://play.xbox.com/stream/\(product.uppercased())\(end.isEmpty ? "" : "/" + end)")
        case "luna":
            guard let at = parts.firstIndex(of: "game"), at + 1 < parts.count else { return nil }
            let name = name(slug: parts[at + 1], from: texts)
            guard !name.isEmpty else { return nil }
            return Found(name: name, open: "https://\(host)" + url.path)
        default:
            let query = URLComponents(string: "https://x/?" + (url.fragment?.split(separator: "?", maxSplits: 1).dropFirst().first.map(String.init) ?? ""))
            let value = { (key: String) in query?.queryItems?.first { $0.name == key }?.value ?? "" }
            let streams = url.fragment?.contains("streamer") == true
            let number = [value("cmsId"), value("cms-id"), streams ? session : ""].first { !$0.isEmpty } ?? ""
            let short = value("shortName").replacingOccurrences(  // "hogwarts_legacy_steam": without the shop
                of: "_(steam|epic|egs|uplay|ubisoft|gog|xbox|origin|ea|battlenet|battle_net|ncsoft|wargaming|gfn_pc)$", with: "", options: .regularExpression)
            // What was tapped last can be a button: only when it fits the page's short name, if there is one.
            let fits = !tapped.isEmpty && (short.isEmpty || plain(short).contains(plain(tapped)) || plain(tapped).contains(plain(short)))
            var name = fromTitle(title, service: "GeForce NOW")
            if name == nil, streams {
                name = fromTitle(media, service: "GeForce NOW") ?? (fits ? tidy(tapped) : nil) ?? (short.isEmpty ? nil : Self.name(fromSlug: short))
            }
            guard let name, !name.isEmpty else { return nil }
            let known = !number.isEmpty && number.allSatisfy(\.isNumber)
            return Found(name: name, open: known ? "https://play.geforcenow.com/mall/#/deeplink?cms-id=\(number)&action=play-game" : "")
        }
    }

    // "Hogwarts Legacy on GeForce NOW": the game; nil for a title that is only the service's.
    private static func fromTitle(_ title: String, service: String) -> String? {
        var text = tidy(title).replacingOccurrences(of: "^\\[[^\\]]*\\] *", with: "", options: .regularExpression)  // a waiting time
        for ending in [" on \(service)", " | \(service)", " - \(service)"] {
            if let range = text.range(of: ending, options: .caseInsensitive) { text = String(text[..<range.lowerBound]) }
        }
        text = text.trimmingCharacters(in: .whitespaces)
        let own = ["", "home", "play", "games", "library", "nvidiageforcenow", "xboxcloudgaming", "amazonluna", plain(service)]
        return own.contains(plain(text)) || text.range(of: service, options: .caseInsensitive) != nil ? nil : text
    }

    // MARK: The script

    static let userScript = WKUserScript(source: """
        (() => {
          if (window.__xenithStill) return;
          if (!/^(play\\.geforcenow\\.com|play\\.xbox\\.com|www\\.xbox\\.com|luna\\.amazon\\.[a-z.]+)$/.test(location.hostname)) return;
          let tapped = '', wasIn = false, times = new Map(), since = 0, stilled = 0, before = '';
          const post = (what) => { try { window.webkit.messageHandlers.xenithGame.postMessage(what); } catch (e) {} };
          // The cover tapped last, by the name it has for VoiceOver.
          document.addEventListener('click', (event) => {
            for (let e = event.target, n = 0; e && e.getAttribute && n < 7; e = e.parentElement, ++n) {
              const image = e.querySelector && n < 3 ? e.querySelector('img[alt]') : null;
              const name = (e.getAttribute('aria-label') || e.getAttribute('alt') || (image && image.alt) || '').trim();
              if (name && name.length < 90 && !/^(play|close|back|menu|search|ok|continue|resume|start|library|home|settings|more|cancel|sign in|log in)\\b/i.test(name) && !name.includes('@')) {
                tapped = name;
                return;
              }
            }
          }, true);
          // A game's stream is a live one (WebRTC); trailers and backgrounds are files.
          const stream = () => [...document.querySelectorAll('video')]
            .filter((v) => v.srcObject && v.videoWidth >= 480 && v.readyState >= 2 && !v.paused)
            .sort((a, b) => b.videoWidth * b.videoHeight - a.videoWidth * a.videoHeight)[0];
          window.__xenithStill = async () => {
            const video = stream();
            if (!video) return '';
            const by = Math.min(1, 1600 / video.videoWidth), canvas = document.createElement('canvas');
            canvas.width = Math.round(video.videoWidth * by);
            canvas.height = Math.round(video.videoHeight * by);
            try {
              canvas.getContext('2d').drawImage(video, 0, 0, canvas.width, canvas.height);
              const file = await new Promise((done) => canvas.toBlob(done, 'image/jpeg', 0.85));
              return await new Promise((done) => {
                const reader = new FileReader();
                reader.onload = () => done(String(reader.result).split(',')[1] || 'none');
                reader.onerror = () => done('none');
                reader.readAsDataURL(file);
              });
            } catch (e) { return 'none'; }  // Xenith takes its own picture of the page
          };
          setInterval(async () => {
            const video = stream(), now = Date.now();
            const runs = !!video && video.currentTime !== times.get(video);
            if (video) times.set(video, video.currentTime);
            since = runs ? since || now : video ? since : 0;
            const isIn = location.hash.includes('streamer');
            if (wasIn && !isIn && window.__xenithSession) window.__xenithSession = '';  // the next game has its own
            wasIn = isIn;
            const media = navigator.mediaSession && navigator.mediaSession.metadata;
            const page = { url: location.href, title: document.title, media: (media && media.title) || '', tapped, session: window.__xenithSession || '',
                           streams: !!since, size: video ? [video.videoWidth, video.videoHeight] : [] };
            const text = JSON.stringify(page);
            if (text !== before) { before = text; post(page); }
            // The first after the logos, then one a minute.
            if (runs && now - since > \(firstStill) && now - stilled > 60000) {
              stilled = now;
              post({ ...page, still: await window.__xenithStill() });
            }
          }, 1000);
        })();
        """, injectionTime: .atDocumentEnd, forMainFrameOnly: true)

    // GeForce NOW asks for a session with {"sessionRequestData": {"appId": <the game's number>, …}}. Only that number is read; the
    // request goes on as it is. Before the page's own scripts, which keep the functions they find.
    static let sessionScript = WKUserScript(source: """
        (() => {
          if (location.hostname !== 'play.geforcenow.com' || window.__xenithSession !== undefined) return;
          window.__xenithSession = '';
          const look = (address, body) => {
            try {
              if (typeof body !== 'string' || !String(address).includes('/v2/session')) return;
              const number = String(JSON.parse(body).sessionRequestData.appId);
              if (/^[1-9][0-9]{0,11}$/.test(number)) window.__xenithSession = number;
            } catch (e) {}
          };
          const ask = window.fetch, open = XMLHttpRequest.prototype.open, send = XMLHttpRequest.prototype.send, addresses = new WeakMap();
          window.fetch = function (what, how) {
            look(what && what.url || what, how && how.body);
            return ask.apply(this, arguments);
          };
          XMLHttpRequest.prototype.open = function (method, address) {
            addresses.set(this, address);
            return open.apply(this, arguments);
          };
          XMLHttpRequest.prototype.send = function (body) {
            look(addresses.get(this), body);
            return send.apply(this, arguments);
          };
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)

    private static var firstStill: Int { testPage == nil ? 20000 : 3000 }

    // MARK: From the page to the library

    final class Listener: NSObject, WKScriptMessageHandler {
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let page = message.body as? [String: Any], let text = page["url"] as? String,
                  let url = URL(string: text), service(of: url.host ?? "") != nil, let view = message.webView else { return }
            let streams = page["streams"] as? Bool == true
            let said = { (key: String) in page[key] as? String ?? "" }
            let found = identify(url: url, title: said("title"), media: said("media"), tapped: said("tapped"), session: said("session"))
            CloudPad.shared.stream(streams)
            if !streams {
                if let found, !found.open.isEmpty || visited == nil { visited = found }
                game = nil
                if streaming === view { streaming = nil }
            } else {
                streaming = view
                game = found ?? game ?? visited
            }
            note(url, page, found)
            if let still = page["still"] as? String { keep(still, from: view) }
        }
    }

    private static func keep(_ still: String, from view: WKWebView, done: @escaping () -> Void = {}) {
        guard let game else { return done() }
        if let data = Data(base64Encoded: still), let picture = UIImage(data: data) {
            tell(game, picture)
            return done()
        }
        let settings = WKSnapshotConfiguration()
        settings.afterScreenUpdates = false
        view.takeSnapshot(with: settings) { picture, _ in
            tell(game, picture)
            done()
        }
    }

    private static func tell(_ game: Found, _ picture: UIImage?) {
        typealias Tell = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafeRawPointer?) -> Void
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "XenithCloudGame") else { return }
        withExtendedLifetime(picture) {
            unsafeBitCast(symbol, to: Tell.self)(game.name, game.open, picture.map { UnsafeRawPointer(Unmanaged.passUnretained($0).toOpaque()) })
        }
    }

    // The player leaves for the library: where they are now, if the game still runs. `done` comes at once when it does not.
    static func leave(_ done: @escaping () -> Void) {
        guard let view = streaming, game != nil else { return done() }
        view.callAsyncJavaScript("return window.__xenithStill ? await window.__xenithStill() : ''", in: nil, in: .page) { result in
            guard case .success(let value) = result, let still = value as? String, !still.isEmpty else { return done() }
            keep(still, from: view, done: done)
        }
    }

    static func install(in configuration: WKWebViewConfiguration) {
        streaming = nil
        game = nil
        visited = nil
        configuration.userContentController.addUserScript(sessionScript)
        configuration.userContentController.addUserScript(userScript)
        configuration.userContentController.add(Listener(), name: "xenithGame")
    }

    // Documents/cloud-games.log: what the services' pages say about a game, the last 200 changes. Without account names, and of an
    // address only the parts that name a game.
    private static func note(_ url: URL, _ page: [String: Any], _ found: Found?) {
        let keys: Set = ["cmsId", "cms-id", "game-id", "parentGameId", "shortName", "action", "launchSource"]
        let shown = { (text: String) in
            text.replacingOccurrences(of: "\\S*@\\S*", with: "…", options: .regularExpression)
                .replacingOccurrences(of: "[0-9]{13,}", with: "…", options: .regularExpression).prefix(120)
        }
        let query = { (text: String?) in
            (text ?? "").split(separator: "&").map { item -> String in
                let key = item.split(separator: "=").first.map(String.init) ?? ""
                return keys.contains(key) ? String(shown(String(item))) : key
            }.joined(separator: "&")
        }
        let fragment = (url.fragment ?? "").split(separator: "?", maxSplits: 1).map(String.init)
        let address = "\(url.host ?? "")\(shown(url.path)) ?\(query(url.query)) #\(shown(fragment.first ?? ""))?\(query(fragment.dropFirst().first))"
        let size = (page["size"] as? [Int] ?? []).map(String.init).joined(separator: "x")
        let still = (page["still"] as? String).map { $0.count > 10 ? "picture \($0.count * 3 / 4096) KB" : "picture refused" } ?? ""
        let line = "\(address) title=\(shown(page["title"] as? String ?? "")) media=\(shown(page["media"] as? String ?? "")) "
            + "tapped=\(shown(page["tapped"] as? String ?? "")) stream=\(page["streams"] as? Bool == true) \(size) "
            + "number=\(shown(page["session"] as? String ?? "")) game=\(found?.name ?? "?") remembered=\(game?.name ?? visited?.name ?? "?") \(still)"
        guard line != lastLine, let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        lastLine = line
        let file = folder.appendingPathComponent("cloud-games.log")
        var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        lines.append("\(Date()) \(line)")
        try? (lines.suffix(200).joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    // In the simulator a made-up service page with a live picture, as nobody can be signed in there: XENITH_CLOUD_TEST=<address>.
    static var testPage: URL? {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["XENITH_CLOUD_TEST"].flatMap(URL.init(string:))
        #else
        return nil
        #endif
    }

    static func load(_ url: URL, in view: WKWebView) {
        guard let test = testPage else {
            view.load(URLRequest(url: url))
            return
        }
        try? url.absoluteString.write(toFile: NSHomeDirectory() + "/Documents/cloud-opened.txt", atomically: true, encoding: .utf8)
        view.loadHTMLString("""
            <meta name="viewport" content="width=device-width"><title>\(ProcessInfo.processInfo.environment["XENITH_CLOUD_TITLE"] ?? "")</title><body style="margin:0;background:#000">
            <canvas id=c width=1280 height=720 style="display:none"></canvas><video id=v autoplay muted playsinline style="width:100%"></video><script>
            const c = document.getElementById('c').getContext('2d'); let n = 0;
            setInterval(() => { ++n; for (let i = 0; i < 8; ++i) { c.fillStyle = `hsl(${i * 45 + n},80%,${20 + i * 6}%)`; c.fillRect(i * 160, 0, 160, 720); }
              c.fillStyle = '#fff'; c.font = 'bold 120px sans-serif'; c.fillText('streamed ' + n, 200, 400); }, 50);
            document.getElementById('v').srcObject = document.getElementById('c').captureStream(20);
            document.getElementById('v').play(); \(ProcessInfo.processInfo.environment["XENITH_CLOUD_SCRIPT"] ?? "")</script>
            """, baseURL: test)
    }
}

// Called by Xenith before the page is made, with a game's address or an empty text.
@_cdecl("XenithAppStart")
public func xenithAppStart(_ address: UnsafePointer<CChar>) {
    let url = URL(string: String(cString: address))
    CloudGame.start = url.flatMap { $0.scheme == "https" && CloudGame.service(of: $0.host ?? "") != nil ? CloudGame.playing($0) : nil }
}

// Called by Xenith before it closes the page.
@_cdecl("XenithAppLeaving")
public func xenithAppLeaving(_ done: @escaping @convention(block) () -> Void) {
    CloudGame.leave { done() }
}
