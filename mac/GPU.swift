import Foundation
import IOKit

/// IOAccelerator exposes counters on some Macs. An unavailable metric is never drawn as zero.
enum DeviceSensors {
  static func readGPU() -> (Double?, Int?) {
    let service = IOServiceGetMatchingService(
      kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
    guard service != IO_OBJECT_NULL else { return (nil, nil) }
    defer { IOObjectRelease(service) }
    let cores =
      (IORegistryEntryCreateCFProperty(
        service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
      as? NSNumber)?.intValue
    guard
      let stats = IORegistryEntryCreateCFProperty(
        service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        as? [String: Any],
      let u = stats["Device Utilization %"] as? NSNumber, (0...100).contains(u.doubleValue)
    else { return (nil, cores) }
    return (u.doubleValue, cores)
  }
}
