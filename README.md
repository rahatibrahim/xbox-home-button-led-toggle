# Xbox Home Button LED Toggle

A small macOS background tool: press the **Xbox (Home) button** on a wired Xbox
Series X|S controller to turn the button's light **off**, press it again to turn it
**on**. The choice is remembered and re-applied whenever the controller reconnects.

- Source: `xbox-home-button-led-toggle.swift` (one file, no dependencies)
- Runs as a macOS **launch agent** (starts at login, restarts if it crashes)
- Shares the controller with macOS, so games keep working while it runs

---

## Requirements

- macOS on Apple silicon or Intel
- Xcode Command Line Tools, which provide `swiftc`. Check with `swiftc --version`;
  install with `xcode-select --install` if missing.
- An Xbox Series X|S controller connected by USB (product ID `0x0B12`).
  Other models need a code change, see [Supporting another controller](#supporting-another-controller).

---

## Install

Run these from this folder (`~/Developer/tools/xbox-controller`).

**1. Build and copy the program into place**

```bash
mkdir -p ~/Library/Application\ Support/XboxLEDToggle
swiftc -O -swift-version 5 xbox-home-button-led-toggle.swift -o ~/Library/Application\ Support/XboxLEDToggle/xbox-led-toggle
```

**2. Create the launch agent** (tells macOS to start it at login and keep it running)

```bash
cat > ~/Library/LaunchAgents/local.xboxledtoggle.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>local.xboxledtoggle</string>
    <key>ProgramArguments</key><array><string>$HOME/Library/Application Support/XboxLEDToggle/xbox-led-toggle</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ProcessType</key><string>Interactive</string>
    <key>StandardOutPath</key><string>/dev/null</string>
    <key>StandardErrorPath</key><string>/dev/null</string>
</dict>
</plist>
EOF
```

**3. Start it now**

```bash
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.xboxledtoggle.plist
```

**4. Check it is running**

```bash
launchctl print gui/$(id -u)/local.xboxledtoggle | grep -E 'state =|pid ='
```

You should see `state = running`. Press the Home button to test.

### Files it uses

| File | Purpose |
|---|---|
| `~/Library/Application Support/XboxLEDToggle/xbox-led-toggle` | The compiled program |
| `~/Library/LaunchAgents/local.xboxledtoggle.plist` | Starts it at login |
| `~/Library/Preferences/local.xboxledtoggle.plist` | Remembers whether the light should be on or off (created automatically) |

---

## Turn it on or off without uninstalling

**System Settings → General → Login Items & Extensions → Allow in the Background**,
then switch **xbox-led-toggle** off or on. It may appear with a generic icon and
"Unknown Developer" because it is self-built and unsigned.

When it is switched off, the light stays as it was until the controller reconnects
(then it comes back on, the controller's default).

---

## Editing it in the future

### The edit, rebuild, restart loop

1. Edit `xbox-home-button-led-toggle.swift`.
2. Rebuild over the installed copy and restart the running tool:

```bash
swiftc -O -swift-version 5 xbox-home-button-led-toggle.swift -o ~/Library/Application\ Support/XboxLEDToggle/xbox-led-toggle && launchctl kickstart -k gui/$(id -u)/local.xboxledtoggle
```

`kickstart -k` kills the old process and starts the new build. No need to touch the plist.

### Testing a change before installing it

Build to a temporary file and run it in Terminal with logging. Pause the installed
copy first so the two don't both toggle the light on every press:

```bash
launchctl bootout gui/$(id -u)/local.xboxledtoggle
swiftc -O -swift-version 5 xbox-home-button-led-toggle.swift -o /tmp/xbox-led-test && /tmp/xbox-led-test --verbose
```

`--verbose` prints every message the controller sends (except the constant stick and
trigger stream), so you can see button presses as they happen. Stop with **Ctrl+C**,
then put the installed copy back:

```bash
rm /tmp/xbox-led-test
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.xboxledtoggle.plist
```

### Where to change common things

| Want to change | Look for in the source |
|---|---|
| Light brightness when on | `let brightness: UInt8 = on ? 0x14 : 0x00`. `0x14` is the default; higher is brighter (up to around `0x32`). |
| Blinking instead of steady | `let mode: UInt8 = on ? 0x01 : 0x00`. GIP LED modes include `0x01` on, `0x02` fast blink, `0x03` slow blink, `0x04` charging-style pulse. Not all were tested on this controller. |
| Delay before re-applying "off" after reconnect | `.now() + 1.5`, in seconds |
| Which button toggles the light | The `inputCallback`, see [Using a different button](#using-a-different-button) |
| Reset the remembered state | `defaults write local.xboxledtoggle ledOn -bool true` (or `false`) |

### Supporting another controller

Add its product ID to the list near the top:

```swift
let productIDs = [0x0B12]          // Xbox Series X|S controller (wired)
```

Find a controller's ID with:

```bash
ioreg -p IOUSB -l -w0 | grep -E '"USB Product Name"|"idProduct"'
```

`idProduct` is shown in decimal; convert it to hex (for example `2834` is `0x0B12`).
Other Xbox models handled by Apple's driver probably accept the same trick, but that
is untested.

### Using a different button

The Home button arrives as its own message, report `0x07`:

```
07 30 da 02 01 5b   pressed   (byte 4 = 01)
07 30 db 02 00 5b   released  (byte 4 = 00)
```

Other buttons arrive inside the main input report `0x20`, which is skipped in
`--verbose` output because it streams constantly. To find another button, temporarily
remove the `reportID != 0x20` check in `inputCallback`, run with `--verbose`, press the
button, and watch which byte and bit change.

---

## How it works

Xbox controllers speak **GIP** (Gaming Input Protocol). Every message is:

```
[command] [flags] [sequence] [length] [body...]
```

The LED command is `0x0A` with body `00 <mode> <brightness>`.

macOS's built-in Xbox driver (`/System/Library/DriverExtensions/XboxGamepad.dext`)
owns the USB connection, so other programs can only talk to the controller through it.
Disassembling the driver showed that it forwards what you send **unchanged** to the
controller, but only allows two shapes: command `0x01` at exactly 13 bytes, or command
`0x05` at exactly 5 bytes. The LED command is rejected.

The trick is to send an allowed `0x01` message that says its body is only 2 bytes,
and use the remaining 7 bytes for a complete LED message:

```
01 20 10 02 00 00 | 0A 20 11 03 00 00 00
cmd 01, length 2  | cmd 0A (LED), mode 00 = off, brightness 00
```

The driver checks only the first byte and the total length, so it lets the packet
through. The controller reads the first message, sees it is finished after 6 bytes,
then reads the LED message from the rest.

Each message gets a new sequence number (`nextSeq()`), so the controller never sees
a repeat and drops it as a duplicate.

**Caveat:** this depends on two undocumented behaviours (Apple's driver not inspecting
the contents, and the controller reading a second message from one transfer). A macOS
or controller firmware update could break it. If that happens it fails harmlessly: the
light stays on and the Home button works normally.

---

## Uninstall

```bash
launchctl bootout gui/$(id -u)/local.xboxledtoggle
rm -rf ~/Library/Application\ Support/XboxLEDToggle ~/Library/LaunchAgents/local.xboxledtoggle.plist
defaults delete local.xboxledtoggle
```

This removes everything except this folder with the source and README.

---

## Troubleshooting

| Symptom | Try |
|---|---|
| Home button does nothing | `launchctl print gui/$(id -u)/local.xboxledtoggle` should show `state = running`. Check the switch in Allow in the Background. |
| Light comes back on after reconnecting | Normal for ~1.5 s; if it stays on, the remembered state is "on". Press Home once. |
| One press does nothing visible | The remembered state got out of step with the light (for example after unplugging while the tool was off). Press Home again. |
| `swiftc: command not found` | `xcode-select --install` |
| Stopped working after a macOS update | Run the test build with `--verbose`. If `LED off -> error ...` appears, Apple's driver now rejects the packet. |
