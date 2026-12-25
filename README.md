# SoundTap

SoundTap is a driver-free macOS menu bar mixer using Core Audio Process Taps. It has no external dependencies or virtual audio driver.

## Requirements

macOS 14.2 or later and Apple command-line developer tools are required to build. SoundTap requests System Audio Recording access to capture app audio.

## Build and run

In VS Code's integrated terminal, run `./build.sh`. The script builds a release executable, bundles and ad-hoc signs `SoundTap.app`, then opens it. Click the speaker icon in the menu bar to open the mixer.

Allow System Audio Recording when macOS requests it. If capture cannot start, use the audio access callout in SoundTap to open System Settings, then refresh. Rebuilding an ad-hoc signed app may trigger a new permission prompt.

## Use

Each active app has a volume slider, mute button, peak indicator and pin. Pinning keeps a paused app visible. Multiple tabs inside the same browser share one row: helper audio processes are grouped under their parent browser. Separate apps have separate rows.

The output picker changes the default output device. SoundTap rebuilds its taps when the output changes. Per-app levels and pins are stored in UserDefaults. The master slider affects audio routed through SoundTap, not other system sounds.

## License

See `LICENSE`.