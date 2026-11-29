import Foundation
import CoreGraphics
import ImageIO
import Darwin

/// Zero-jitter-buffer UDP Motion-JPEG receiver for Panasonic Lumix DC-G9 Wi-Fi Live View.
/// Strips Panasonic's variable UDP header by scanning directly for JPEG SOI (0xFF 0xD8) -> EOI (0xFF 0xD9)
/// and delivers decoded CGImages immediately on a high-priority queue (drops stale frames if busy).
final class LumixUDPStream {
    private var sockFD: Int32 = -1
    private var running = false
    private let queue = DispatchQueue(label: "local.lumix.g9monitor.udp", qos: .userInteractive)
    private let decodeBusyLock = NSLock()
    private var decoding = false

    var onFrame: ((CGImage, Double, Int) -> Void)?
    var onError: ((String) -> Void)?

    func start(port: UInt16 = 49199) {
        stop()
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            onError?("Failed to create UDP socket")
            return
        }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var rcvBuf: Int32 = 512 * 1024
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcvBuf, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: 0, tv_usec: 250_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            close(fd)
            onError?("Failed to bind UDP port \(port) (errno \(errno))")
            return
        }

        sockFD = fd
        running = true

        queue.async { [weak self] in
            guard let self else { return }
            var buf = [UInt8](repeating: 0, count: 65536)
            var lastFrameTime = CFAbsoluteTimeGetCurrent()

            while self.running {
                let n = recv(fd, &buf, buf.count, 0)
                if n <= 32 { continue }

                // Skip busy frames instead of queuing -> minimum possible Wi-Fi latency!
                self.decodeBusyLock.lock()
                if self.decoding {
                    self.decodeBusyLock.unlock()
                    continue
                }
                self.decoding = true
                self.decodeBusyLock.unlock()

                // Locate JPEG SOI (0xFF 0xD8) in Panasonic Live View UDP payload
                var soi = -1
                let scanLimit = min(n - 2, 512)
                for i in 0..<scanLimit {
                    if buf[i] == 0xFF && buf[i + 1] == 0xD8 {
                        soi = i
                        break
                    }
                }
                guard soi >= 0 else {
                    self.releaseDecode()
                    continue
                }

                // Trim trailing padding after EOI (0xFF 0xD9) if present
                var end = n
                if n >= soi + 4 {
                    var j = n - 2
                    let minEnd = max(soi + 2, n - 64)
                    while j >= minEnd {
                        if buf[j] == 0xFF && buf[j + 1] == 0xD9 {
                            end = j + 2
                            break
                        }
                        j -= 1
                    }
                }

                guard end > soi + 2 else {
                    self.releaseDecode()
                    continue
                }
                let jpegData = buf.withUnsafeBytes { raw -> Data in
                    guard let base = raw.baseAddress else { return Data() }
                    return Data(bytes: base.advanced(by: soi), count: end - soi)
                }
                let now = CFAbsoluteTimeGetCurrent()
                let deltaMs = (now - lastFrameTime) * 1000.0
                lastFrameTime = now

                if let src = CGImageSourceCreateWithData(jpegData as CFData, nil),
                   let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                    self.onFrame?(cg, deltaMs, jpegData.count)
                }
                self.releaseDecode()
            }
        }
    }

    private func releaseDecode() {
        decodeBusyLock.lock()
        decoding = false
        decodeBusyLock.unlock()
    }

    func stop() {
        running = false
        if sockFD >= 0 {
            close(sockFD)
            sockFD = -1
        }
    }

    deinit { stop() }
}
