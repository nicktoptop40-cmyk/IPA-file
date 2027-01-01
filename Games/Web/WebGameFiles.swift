import UniformTypeIdentifiers
import WebKit

/// Entrega ao WKWebView os arquivos de um jogo web que vão dentro do app, sem servidor nem rede.
final class WebGameFiles: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "vrbox"

    struct Reply {
        var response: HTTPURLResponse
        var data: Data
    }

    /// Pasta do Cilla dentro do app, posta ali por `Scripts/adicionar_cilla.py`. Nil quando o jogo não foi incluído.
    nonisolated static let cilla = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Cilla")?
        .deletingLastPathComponent()

    private let folder: URL
    private var active: Set<ObjectIdentifier> = []

    init(folder: URL) {
        self.folder = folder
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        active.insert(id)
        let request = task.request
        let folder = folder
        Task { @MainActor [weak self] in
            let reply = await Self.load(request, in: folder)
            // Responder a um pedido cancelado derruba o app.
            guard let self, self.active.remove(id) != nil else { return }
            task.didReceive(reply.response)
            task.didReceive(reply.data)
            task.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        active.remove(ObjectIdentifier(task))
    }

    private nonisolated static func load(_ request: URLRequest, in folder: URL) async -> Reply {
        reply(to: request, in: folder)
    }

    nonisolated static func reply(to request: URLRequest, in folder: URL) -> Reply {
        let url = request.url ?? folder
        func make(_ status: Int, _ data: Data, _ headers: [String: String] = [:]) -> Reply {
            var headers = headers
            headers["Content-Length"] = String(data.count)
            headers["Cache-Control"] = "no-cache"
            return Reply(
                response: HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!, data: data
            )
        }
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path
        let name = url.path.isEmpty || url.path == "/" ? "/index.html" : url.path
        let file = folder.appendingPathComponent(name).standardizedFileURL.resolvingSymlinksInPath()
        // Nada fora da pasta do jogo.
        guard file.path.hasPrefix(root + "/"), let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            return make(404, Data())
        }
        var headers = ["Content-Type": mimeType(file.pathExtension), "Accept-Ranges": "bytes"]
        // O jogo retoma um arquivo cortado pedindo "bytes=N-".
        if let range = request.value(forHTTPHeaderField: "Range"), let start = firstByte(range), start < data.count {
            headers["Content-Range"] = "bytes \(start)-\(data.count - 1)/\(data.count)"
            return make(206, data.subdata(in: start..<data.count), headers)
        }
        return make(200, data, headers)
    }

    private nonisolated static func firstByte(_ range: String) -> Int? {
        guard range.hasPrefix("bytes="), range.hasSuffix("-") else { return nil }
        return Int(range.dropFirst(6).dropLast())
    }

    private nonisolated static func mimeType(_ name: String) -> String {
        switch name.lowercased() {
        case "html": "text/html; charset=utf-8"
        case "js": "text/javascript; charset=utf-8"
        case "json": "application/json"
        case "wasm": "application/wasm"
        case "ogg": "audio/ogg"
        default: UTType(filenameExtension: name)?.preferredMIMEType ?? "application/octet-stream"
        }
    }
}
