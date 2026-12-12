// XboxLEDToggle: press the Xbox (Home) button to toggle the button's LED.
//
// Apple's XboxGamepad driver forwards HID output reports to the controller as raw
// GIP packets, but only report 0x01 (13 bytes) and 0x05 (5 bytes). The LED command
// (GIP 0x0A) is blocked, so it is packed after a short 0x01 message in one report.
// Input reports are also raw GIP: report 0x07 is the Home/guide button.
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

final class DeviceState {
    let device: IOHIDDevice
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    var homeDown = false
    init(_ d: IOHIDDevice) { device = d }
}
var devices: [DeviceState] = []

let inputCallback: IOHIDReportCallback = { context, _, _, _, reportID, report, length in
    let st = Unmanaged<DeviceState>.fromOpaque(context!).takeUnretainedValue()
    let bytes = Array(UnsafeBufferPointer(start: report, count: length))
    if verbose && reportID != 0x20 {
        log("report 0x\(String(reportID, radix: 16)): \(bytes.map { String(format: "%02x", $0) }.joined(separator: " "))")
    }
    // GIP guide message: [0x07, flags, seq, len, state, ...]; state bit 0 = pressed
    guard reportID == 0x07, bytes.count >= 5, bytes[0] == 0x07 else { return }
    let down = bytes[4] & 0x01 != 0
    if down && !st.homeDown {
        ledOn.toggle()
        setLED(st.device, on: ledOn)
    }
    st.homeDown = down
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
