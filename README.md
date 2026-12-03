# Sony Control

A small Mac menu bar app for Sony noise-canceling headphones, so you don't need the phone app.

From the headphones icon in the menu bar you can:

- switch between Noise Cancel, Ambient and Off, and set the ambient level and voice focus
- pick an equalizer preset or adjust the six bands
- turn on speak-to-chat, DSEE Extreme, pause when taken off, and voice prompts
- set auto power off and run the noise-canceling optimizer
- check the battery level

**Works with:** WH-1000XM4 (tested). It should also work with other Sony models from the same generation, like the WH-1000XM3 and WF-1000XM4.
**Doesn't work with:** WH-1000XM5 and newer. Those use a different command set, and the app will tell you so.

Needs macOS 13 or later. Runs on Apple Silicon and Intel Macs.

## Install

1. Download `Sony-Control.zip` from the [Releases](../../releases) page and unzip it.
2. Drag **Sony Control** into your Applications folder and open it.
3. macOS will block it the first time because it isn't from a registered Apple developer. Click **Done**, go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
4. Click **Allow** when it asks for Bluetooth access.
5. Connect your headphones to the Mac in Bluetooth settings. The app finds them on its own.

To have it start when you log in: **System Settings → General → Login Items → +** and pick Sony Control.

## Privacy

The app makes no internet connections and collects nothing. It only talks to your headphones over Bluetooth. It keeps a small troubleshooting log at `~/Library/Logs/SonyControl.log` on your Mac, which resets once it passes 1 MB.

## Build it yourself

You need Xcode's command line tools (`xcode-select --install`). Then run:

```
./build.sh
```

The app ends up in `build/` and `~/Applications`, and `build/Sony-Control.zip` is ready to share.

## Notes

This is an unofficial project and isn't affiliated with or endorsed by Sony. Sony and WH-1000XM4 are trademarks of Sony Group Corporation.
