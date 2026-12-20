// XboxLEDToggle: press the Share button to toggle the Xbox button's LED.
//
// Apple's XboxGamepad driver forwards HID output reports to the controller as raw
// GIP packets, but only report 0x01 (13 bytes) and 0x05 (5 bytes). The LED command
// (GIP 0x0A) is blocked, so it is packed after a short 0x01 message in one report.
// Input reports are also raw GIP: report 0x20 carries buttons, triggers and sticks.
//
// The LED state is remembered and re-applied when the controller reconnects.

import Foundation
import IOKit.hid

let vendorID = 0x045E
let productIDs = [0x0B12]          // Xbox Series X|S controller (wired)
let verbose = CommandLine.arguments.contains("--verbose")
let defaults = UserDefaults(suiteName: "local.xboxledtoggle")!

func log(_ s: String) {
    let ts = ISO8601DateFormatter().string(from: Date())
    print("\(ts) \(s)")
    fflush(stdout)
}

var ledOn: Bool {
    get { defaults.object(forKey: "ledOn") as? Bool ?? true }
    set { defaults.set(newValue, forKey: "ledOn") }
}

var seq: UInt8 = 0x10
func nextSeq() -> UInt8 { seq = seq == 0xFF ? 1 : seq + 1; return seq }

func setLED(_ device: IOHIDDevice, on: Bool) {
    let mode: UInt8 = on ? 0x01 : 0x00        // 0x01 = steady on, 0x00 = off
    let brightness: UInt8 = on ? 0x14 : 0x00  // 0x14 = controller default
    let packet: [UInt8] = [
        0x01, 0x20, nextSeq(), 0x02, 0x00, 0x00,           // GIP 0x01, body length 2
        0x0A, 0x20, nextSeq(), 0x03, 0x00, mode, brightness // GIP 0x0A LED
    ]
    let r = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(packet[0]),
                                 packet, packet.count)
    log("LED \(on ? "on" : "off") -> \(r == kIOReturnSuccess ? "ok" : String(format: "error 0x%08x", r))")
}

// Apple's driver cuts input reports to 19 bytes, which drops the Share button's bit.
// The controller still sends a report when Share goes down and another when it comes
// up, so a press looks like two reports identical to the one before them (apart from
// the sequence number). A press made while a stick or trigger is moving is missed.
//
// A stick pushed to its limit also repeats reports, because its value can't go any
// higher. Those are ignored: an axis is at its limit, and they come only 8 ms after
// the previous report.
struct ShareDetector {
    private var last: [UInt8] = []
    private var lastAt = 0.0
    private var downAt: Double?

    private static func atLimit(_ r: [UInt8]) -> Bool {
        func word(_ i: Int) -> UInt16 { UInt16(r[i]) | UInt16(r[i + 1]) << 8 }
        return [6, 8].contains { word($0) >= 0x03FF }                                   // triggers
            || [10, 12, 14, 16].contains { word($0) == 0x7FFF || word($0) == 0x8000 }   // sticks
    }

    /// Feed every 0x20 report; returns true when a Share press completes.
    mutating func isPress(_ report: [UInt8], at time: Double) -> Bool {
        guard report.count >= 18 else { return false }
        var current = report
        current[2] = 0                                  // ignore the sequence number
        let gap = time - lastAt
        defer { last = current; lastAt = time }
        let buttonsUp = current[4] == 0 && current[5] == 0
        guard current == last, buttonsUp else {
            if !buttonsUp { downAt = nil }
            return false
        }
        guard gap > 0.012, !Self.atLimit(current) else { return false }
        if let down = downAt, time - down < 0.8 {
            guard time - down > 0.03 else { return false }  // too quick for a finger
            downAt = nil
            return true
        }
        downAt = time
        return false
    }
}

final class DeviceState {
    let device: IOHIDDevice
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    var share = ShareDetector()
    init(_ d: IOHIDDevice) { device = d }
}
var devices: [DeviceState] = []

let inputCallback: IOHIDReportCallback = { context, _, _, _, reportID, report, length in
    let st = Unmanaged<DeviceState>.fromOpaque(context!).takeUnretainedValue()
    let bytes = Array(UnsafeBufferPointer(start: report, count: length))
    if verbose && reportID != 0x20 {
        log("report 0x\(String(reportID, radix: 16)): \(bytes.map { String(format: "%02x", $0) }.joined(separator: " "))")
    }
    guard reportID == 0x20 else { return }
    if st.share.isPress(bytes, at: ProcessInfo.processInfo.systemUptime) {
        ledOn.toggle()
        setLED(st.device, on: ledOn)
    }
}

let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
IOHIDManagerSetDeviceMatchingMultiple(manager, productIDs.map {
    [kIOHIDVendorIDKey: vendorID, kIOHIDProductIDKey: $0] as CFDictionary
} as CFArray)

IOHIDManagerRegisterDeviceMatchingCallback(manager, { _, _, _, device in
    let st = DeviceState(device)
    devices.append(st)
    IOHIDDeviceRegisterInputReportCallback(device, st.buffer, 64, inputCallback,
                                           Unmanaged.passUnretained(st).toOpaque())
    log("controller connected; saved LED state: \(ledOn ? "on" : "off")")
    if !ledOn {
        // give the controller a moment to finish its own startup before re-applying
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if devices.contains(where: { $0 === st }) { setLED(device, on: false) }
        }
    }
}, nil)

IOHIDManagerRegisterDeviceRemovalCallback(manager, { _, _, _, device in
    devices.removeAll { $0.device === device }
    log("controller disconnected")
}, nil)

IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
let r = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) // non-exclusive
log("XboxLEDToggle started (open: \(r == kIOReturnSuccess ? "ok" : String(format: "0x%08x", r)))")
CFRunLoopRun()
