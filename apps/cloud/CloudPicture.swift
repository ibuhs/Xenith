// The stream's picture in the cloud gaming pages (Xbox, GeForce NOW, Luna): Fit shows the service's own 16:9
// picture with black bars on a taller screen, Fill stretches it over the whole screen, Zoom keeps its shape and
// cuts off the edges, as Xenith's other picture settings.
// Compiled into each page (tools/build-apps.sh). Xenith's Settings and the Library tab write the choice to
// XenithCloudPicture in Xenith's defaults; a page follows it while it is open.
import Foundation
import WebKit

enum CloudPicture {
    static let key = "XenithCloudPicture"  // 0 Fit, 1 Fill, 2 Zoom

    static var mode: Int { min(max(UserDefaults.standard.integer(forKey: key), 0), 2) }

    // Scales each playing video with a CSS transform, so the service's own layout and its touch and mouse
    // mapping (which reads the transformed position) stay as they are. Measured without the transform, in one
    // go, so nothing is painted in between.
    static var userScript: WKUserScript {
        WKUserScript(source: """
            (() => {
              if (window.__xenithFit) return;
              window.__xenithFill = \(mode);
              // A picture: a <video>, or a large <canvas> that a service draws the stream into (GeForce NOW).
              const size = (e) => e.tagName === 'VIDEO' ? [e.videoWidth, e.videoHeight] : [e.width, e.height];
              const place = (video) => {
                // The service may set a transform of its own (GeForce NOW does in the Steam menu): it stays, with
                // this script's scale after it. Only what this script added is taken off.
                if (video.__xenithScaled && video.style.transform === video.__xenithSet) {
                  video.style.transform = video.__xenithBase;
                }
                video.__xenithScaled = false;
                const base = video.style.transform;
                const [w, h] = size(video);
                if (!window.__xenithFill || !w || !h) return;
                const box = video.getBoundingClientRect();
                if (box.width * box.height < innerWidth * innerHeight / 4) return;  // not the stream
                // 'fill' (a canvas's default) stretches the picture over its box; otherwise it keeps its shape in it.
                const stretched = getComputedStyle(video).objectFit === 'fill';
                const shown = Math.min(box.width / w, box.height / h);
                const width = stretched ? box.width : w * shown, height = stretched ? box.height : h * shown;
                let across = innerWidth / width, down = innerHeight / height;
                if (window.__xenithFill === 2) across = down = Math.max(across, down);  // Zoom: one scale, edges cut
                if (Math.abs(across - 1) < 0.001 && Math.abs(down - 1) < 0.001) return;
                const x = innerWidth / 2 - (box.left + box.width / 2), y = innerHeight / 2 - (box.top + box.height / 2);
                video.style.transformOrigin = '50% 50%';
                video.style.transform = `${base} translate(${x}px, ${y}px) scale(${across}, ${down})`.trim();
                video.__xenithBase = base;
                video.__xenithSet = video.style.transform;  // as the browser writes it back
                video.__xenithScaled = true;
              };
              // Puts the scale back at once when the service rewrites a video's style, so nothing flickers.
              const watch = new MutationObserver((changes) => changes.forEach(({ target }) => {
                if (target.__xenithScaled && target.style.transform !== target.__xenithSet) place(target);
              }));
              window.__xenithFit = () => {
                const videos = [...document.querySelectorAll('video, canvas')];
                videos.forEach((v) => {
                  if (!v.__xenithWatched) { v.__xenithWatched = true; watch.observe(v, { attributes: true, attributeFilter: ['style'] }); }
                  place(v);
                });
                const middle = document.elementFromPoint(innerWidth / 2, innerHeight / 2);
                const name = (e) => e ? `${e.tagName.toLowerCase()}${e.id ? '#' + e.id : ''}${typeof e.className === 'string' && e.className ? '.' + e.className.trim().split(/\\s+/).slice(0, 2).join('.') : ''}` : 'none';
                // What was found, for Documents/cloud-picture.log: a service's player may differ from what this expects.
                const clipped = (v) => { const out = []; for (let e = v.parentElement; e; e = e.parentElement) {
                  const s = getComputedStyle(e); if (s.overflow !== 'visible') { const r = e.getBoundingClientRect();
                  out.push(`${e.tagName.toLowerCase()}${e.id ? '#' + e.id : ''} ${s.overflow} ${Math.round(r.width)}x${Math.round(r.height)}`); } }
                  return out.slice(0, 4); };
                try { window.webkit.messageHandlers.xenithPicture.postMessage(JSON.stringify({
                  host: location.host, fill: window.__xenithFill, screen: [innerWidth, innerHeight],
                  fullscreen: !!document.fullscreenElement || !!document.webkitFullscreenElement,
                  middle: [name(middle), name(middle && middle.parentElement)],
                  videos: videos.map(v => { const r = v.getBoundingClientRect(), s = getComputedStyle(v); return { tag: name(v),
                    size: size(v), shown: [s.display, s.visibility, s.opacity],
                    box: [Math.round(r.left), Math.round(r.top), Math.round(r.width), Math.round(r.height)],
                    fit: getComputedStyle(v).objectFit, transform: v.style.transform, clipped: clipped(v) }; }) })); } catch (e) {}
              };
              let last = '';
              setInterval(() => {
                // Again whenever the screen, a video's size or the choice changes.
                const now = [innerWidth, innerHeight, window.__xenithFill,
                             ...[...document.querySelectorAll('video, canvas')].map(v => size(v).join('x') + ' ' +
                               Math.round(v.getBoundingClientRect().width) + ' ' + v.style.transform)].join();
                if (now !== last) { last = now; window.__xenithFit(); }
              }, 500);
            })();
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    }

    // Writes what the script found to Documents/cloud-picture.log (a line per change, the last 200 kept).
    final class Notes: NSObject, WKScriptMessageHandler {
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let text = message.body as? String,
                  let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
            let file = folder.appendingPathComponent("cloud-picture.log")
            var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            lines.append("\(Date()) \(text)")
            try? (lines.suffix(200).joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
    }

    static func install(in configuration: WKWebViewConfiguration) {
        configuration.userContentController.addUserScript(userScript)
        configuration.userContentController.add(Notes(), name: "xenithPicture")
    }

    // Keeps an open page in step with the setting.
    static func follow(_ webView: WKWebView) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) {
            [weak webView] _ in
            MainActor.assumeIsolated {
                webView?.evaluateJavaScript("window.__xenithFill = \(mode); window.__xenithFit && window.__xenithFit();")
            }
        }
    }
}
