# Xbox Home Button LED Toggle

Press the **Share button** on a wired Xbox Series X|S controller to turn the Xbox
button's light off. Press it again to turn it back on. macOS only.

Keep the sticks and triggers still when you press Share, or the press may be missed.

## Install

Needs the Xcode Command Line Tools (`xcode-select --install`).

```bash
mkdir -p ~/Library/Application\ Support/XboxLEDToggle
swiftc -O xbox-home-button-led-toggle.swift -o ~/Library/Application\ Support/XboxLEDToggle/xbox-led-toggle

cat > ~/Library/LaunchAgents/local.xboxledtoggle.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.xboxledtoggle</string>
  <key>ProgramArguments</key><array><string>$HOME/Library/Application Support/XboxLEDToggle/xbox-led-toggle</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
</dict></plist>
EOF

launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.xboxledtoggle.plist
```

It now runs in the background and starts at login. To pause it, go to
**System Settings → General → Login Items & Extensions → Allow in the Background**.

## Update after editing

```bash
swiftc -O xbox-home-button-led-toggle.swift -o ~/Library/Application\ Support/XboxLEDToggle/xbox-led-toggle
launchctl kickstart -k gui/$(id -u)/local.xboxledtoggle
```

## Uninstall

```bash
launchctl bootout gui/$(id -u)/local.xboxledtoggle
rm -rf ~/Library/Application\ Support/XboxLEDToggle ~/Library/LaunchAgents/local.xboxledtoggle.plist
```

## How it works

macOS's built-in Xbox driver blocks the controller's LED command. The tool hides
that command inside a message the driver does allow, and the controller still
reads it.

The driver also cuts off the Share button's data, so the tool recognises a press by
the two unchanged messages the controller sends when Share goes down and up.

A macOS or controller update could stop either part from working.
