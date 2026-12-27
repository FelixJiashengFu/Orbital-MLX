import Foundation
import Metal

/// Separate read/write queues keep the UI responsive when sending multi-megabyte images.
final class Bridge {
  private let outQueue = DispatchQueue(label: "orbital.commands")
  private let readQueue = DispatchQueue(label: "orbital.events")
  private let proc = Process(), input = Pipe(), output = Pipe()
  private(set) var stopped = false
  var onEvent: ((Data) -> Void)?
  var onExit: (() -> Void)?
  func launch(_ folder: URL) throws {
    guard let resources = Bundle.main.resourceURL else { throw AppFailure("没有找到应用资源。") }
    let exe = resources.appendingPathComponent("runtime/bin/python3.12")
    let main = resources.appendingPathComponent("engine/main.py")
    let fm = FileManager.default
    guard fm.fileExists(atPath: main.path), fm.isExecutableFile(atPath: exe.path) else {
      throw AppFailure("缺少内置 MLX 运行时。请完整解压应用。")
    }
    try fm.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    proc.executableURL = exe
    proc.arguments = ["-I", "-B", "-u", main.path, folder.path]
    proc.currentDirectoryURL = folder
    let metal = MTLCreateSystemDefaultDevice()?.recommendedMaxWorkingSetSize ?? 0
    let cores = DeviceSensors.readGPU().1 ?? 0
    proc.environment = [
      "ORBITAL_METAL_BUDGET": String(metal), "ORBITAL_GPU_CORES": String(cores),
      "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
      "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8", "LC_CTYPE": "UTF-8",
    ]
    proc.standardOutput = output
    proc.standardInput = input
    proc.standardError = FileHandle.nullDevice
    proc.terminationHandler = { [weak self] _ in
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.stopped else { return }
        self.onExit?()
      }
    }
    try proc.run()
    let reader = output.fileHandleForReading
    readQueue.async { [weak self] in
      var buffer = Data()
      while true {
        let part = reader.availableData
        if part.isEmpty { break }
        buffer.append(part)
        while let nl = buffer.firstIndex(of: 10) {
          let frame = Data(buffer.prefix(upTo: nl))
          buffer.removeSubrange(...nl)
          DispatchQueue.main.async { [weak self] in self?.onEvent?(frame) }
        }
      }
    }
  }
  func post(_ packet: JSON) {
    guard !stopped else { return }
    let writer = input.fileHandleForWriting
    outQueue.async {
      do {
        var bytes = try JSONSerialization.data(
          withJSONObject: packet, options: [.withoutEscapingSlashes])
        bytes.append(10)
        try writer.write(contentsOf: bytes)
      } catch {}
    }
  }
  func close() {
    guard !stopped else { return }
    if proc.isRunning {
      post(["op": "quit"])
      let writer = input.fileHandleForWriting
      outQueue.async { try? writer.close() }
    }
    stopped = true
  }
  func waitForExit() {
    close()
    // The application may be quitting from a nested AppKit modal loop.
    // Complete a bounded shutdown here, without relying on the main dispatch queue.
    for _ in 0..<30 {
      if !proc.isRunning { return }
      Thread.sleep(forTimeInterval: 0.05)
    }
    if proc.isRunning { proc.terminate() }
  }
}
