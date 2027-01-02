import Foundation

public struct WebMonitorStatus: Codable, Equatable {
    public let isRecording: Bool
    public let elapsedSeconds: Int
    public let iso: String
    public let shutter: String
    public let aperture: String
    public let fps: String
    public let lutName: String
    public let batteryPercent: Int?
    public let thermalLabel: String

    public init(
        isRecording: Bool,
        elapsedSeconds: Int = 0,
        iso: String = "",
        shutter: String = "",
        aperture: String = "",
        fps: String = "",
        lutName: String = "",
        batteryPercent: Int? = nil,
        thermalLabel: String = "nominal"
    ) {
        self.isRecording = isRecording
        self.elapsedSeconds = max(0, elapsedSeconds)
        self.iso = iso
        self.shutter = shutter
        self.aperture = aperture
        self.fps = fps
        self.lutName = lutName
        self.batteryPercent = batteryPercent
        self.thermalLabel = thermalLabel
    }
}

public enum WebMonitorRoute: Equatable {
    case index
    case stream
    case status
    case notFound
}

/// Pure Foundation HTTP/1.1 + MJPEG framing helper for zero-install iPad Safari live monitoring and Tally.
public struct WebMonitorProtocol {
    public static let defaultPort: UInt16 = 8080
    public static let mjpegBoundary: String = "r8control_frame"

    public static func parseRequestPath(from requestHead: String) -> String? {
        guard let firstLine = requestHead.components(separatedBy: "\r\n").first else { return nil }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else { return nil }
        let raw = String(parts[1])
        guard raw.hasPrefix("/"), !raw.contains("..") else { return nil }
        return raw.components(separatedBy: "?").first ?? raw
    }

    public static func route(path: String?) -> WebMonitorRoute {
        switch path {
        case "/", "/index.html":
            return .index
        case "/stream.mjpeg":
            return .stream
        case "/status.json":
            return .status
        default:
            return .notFound
        }
    }

    public static func httpResponse(statusCode: Int, statusText: String, contentType: String, body: Data) -> Data {
        let header = [
            "HTTP/1.1 \(statusCode) \(statusText)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var data = Data(header.utf8)
        data.append(body)
        return data
    }

    public static func mjpegStreamHeader() -> Data {
        let header = [
            "HTTP/1.1 200 OK",
            "Content-Type: multipart/x-mixed-replace; boundary=\(mjpegBoundary)",
            "Cache-Control: no-store, no-cache, must-revalidate",
            "Pragma: no-cache",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        return Data(header.utf8)
    }

    public static func mjpegFramePacket(jpegData: Data) -> Data {
        let partHeader = [
            "--\(mjpegBoundary)",
            "Content-Type: image/jpeg",
            "Content-Length: \(jpegData.count)",
            "",
            ""
        ].joined(separator: "\r\n")
        var packet = Data(partHeader.utf8)
        packet.append(jpegData)
        packet.append(Data("\r\n".utf8))
        return packet
    }

    public static func statusJSONResponse(_ status: WebMonitorStatus) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let body = try encoder.encode(status)
        return httpResponse(
            statusCode: 200,
            statusText: "OK",
            contentType: "application/json; charset=utf-8",
            body: body
        )
    }

    public static func indexHTMLResponse(title: String = "R8 Control Monitor") -> Data {
        let html = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
        <title>\(title)</title>
        <style>
          html,body{margin:0;padding:0;background:#0D1117;color:#E6EDF3;font-family:-apple-system,system-ui,sans-serif;height:100%;overflow:hidden}
          #wrap{position:relative;width:100vw;height:100vh;display:flex;align-items:center;justify-content:center;box-sizing:border-box;border:6px solid transparent}
          #wrap.rec{border-color:#F85149}
          img{max-width:100%;max-height:100%;object-fit:contain}
          #hud{position:fixed;top:12px;left:12px;right:12px;display:flex;justify-content:space-between;align-items:center;pointer-events:none}
          .pill{background:rgba(13,17,23,0.78);padding:6px 12px;border-radius:10px;font-size:14px;font-weight:600}
          #tally.rec{background:#F85149;color:#fff}
        </style>
        </head>
        <body>
        <div id="wrap">
          <img src="/stream.mjpeg" alt="Live Feed">
        </div>
        <div id="hud">
          <div id="tally" class="pill">STBY</div>
          <div id="meta" class="pill">--</div>
        </div>
        <script>
        async function poll(){
          try{
            const r=await fetch('/status.json',{cache:'no-store'});
            const s=await r.json();
            const wrap=document.getElementById('wrap');
            const tally=document.getElementById('tally');
            const m=Math.floor(s.elapsedSeconds/60),sec=String(s.elapsedSeconds%60).padStart(2,'0');
            if(s.isRecording){wrap.classList.add('rec');tally.classList.add('rec');tally.textContent='REC '+m+':'+sec;}
            else{wrap.classList.remove('rec');tally.classList.remove('rec');tally.textContent='STBY';}
            const parts=[s.iso&&('ISO '+s.iso),s.shutter,s.aperture,s.fps&&(s.fps+'p'),s.lutName].filter(Boolean);
            document.getElementById('meta').textContent=parts.join(' • ')||'--';
          }catch(e){}
        }
        poll();setInterval(poll,500);
        </script>
        </body>
        </html>
        """
        return httpResponse(
            statusCode: 200,
            statusText: "OK",
            contentType: "text/html; charset=utf-8",
            body: Data(html.utf8)
        )
    }
}
