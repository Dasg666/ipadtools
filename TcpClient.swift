import Foundation

/// 简单 TCP 客户端 —— 对应 com.meter.collector.TcpClient
class TcpClient {
    private var input: InputStream?
    private var output: OutputStream?
    private let queue = DispatchQueue(label: "tcp.client", qos: .userInitiated)

    private(set) var connected = false

    func connect(host: String, port: UInt16, timeout: TimeInterval = 3.0) -> String? {
        var readStream: Unmanaged<CFReadStream>?
        var writeStream: Unmanaged<CFWriteStream>?
        CFStreamCreatePairWithSocketToHost(nil, host as CFString, UInt32(port), &readStream, &writeStream)
        input = readStream?.takeRetainedValue()
        output = writeStream?.takeRetainedValue()
        guard let i = input, let o = output else { return "无法创建连接流" }

        i.schedule(in: .main, forMode: .common)
        o.schedule(in: .main, forMode: .common)
        i.open()
        o.open()
        connected = true
        return nil
    }

    /// 发送帧并等待应答（带超时）
    func sendAndWait(_ frame: Data, timeout: TimeInterval = 3.0,
                     completion: @escaping (Result<Data, String>) -> Void) {
        queue.async {
            guard let o = self.output, self.connected else {
                completion(.failure("未连接")); return
            }
            let sent = frame.withUnsafeBytes { (buf: UnsafeRawBufferPointer) -> Int in
                o.write(buf.baseAddress!.assumingMemoryBound(to: UInt8.self), maxLength: frame.count)
            }
            if sent < 0 {
                completion(.failure("发送失败")); return
            }

            let deadline = Date().addingTimeInterval(timeout)
            var result = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while Date() < deadline {
                guard let i = self.input else { break }
                if i.streamStatus != .open { break }
                let n = i.read(&buffer, maxLength: buffer.count)
                if n > 0 {
                    result.append(contentsOf: buffer[0..<n])
                    // 收到结束符 0x16 即认为一帧完成
                    if result.contains(0x16) { break }
                } else if n == 0 {
                    Thread.sleep(forTimeInterval: 0.05)
                } else {
                    break
                }
            }
            if result.isEmpty {
                completion(.failure("超时未收到应答（可能设备不在线或地址错误）"))
            } else {
                completion(.success(result))
            }
        }
    }

    func close() {
        input?.close()
        output?.close()
        input = nil
        output = nil
        connected = false
    }

    deinit { close() }
}
