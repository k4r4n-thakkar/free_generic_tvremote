# Free TV Remote

A free iOS TV remote, built first for **LG webOS** TVs. It talks to the TV on your local Wi-Fi. There is no account, no ads, and no cloud service.

## What you can do

- Scan the local network for LG TVs, or add a TV by IP
- Pair once by accepting the prompt on the TV
- Power, volume, mute, channels, D-pad, Home/Back, media keys, number pad
- Launch apps, switch inputs, type text, and use the LG pointer touchpad
- Try a **Demo TV** in the iPhone Simulator with no hardware

## Requirements

- A Mac with Xcode 16 or newer
- An LG webOS TV on the same Wi-Fi as the phone (2014 or newer)
- For Simulator testing: Xcode’s iPhone Simulator

## Run on the iPhone Simulator

1. Open `TVRemote.xcodeproj` in Xcode.
2. Choose an iPhone simulator, such as **iPhone 16**.
3. Press Run.

The Demo TV is always available so you can tap every remote button without a physical television.

On first launch, allow Local Network access if iOS asks. Tap **Scan for LG TVs** if the list is empty.

### Test the real LG protocol without a TV

A mock LG TV is included. In Terminal:

```bash
python3 Tools/mock_lg_tv.py
```

Then in the Simulator:

1. Tap **Add IP**
2. Enter `127.0.0.1`
3. Connect and use the remote

The mock server prints each command in Terminal.

## Use with a real LG TV

1. Turn the TV on and connect the iPhone (or Simulator Mac) to the same Wi-Fi.
2. Open the app and allow Local Network access.
3. Tap **Scan for LG TVs**, or add the TV IP from the TV’s network settings.
4. Accept the pairing prompt on the TV.
5. For power-on from standby, enable **Mobile TV On** / **Turn on via Wi-Fi** on the TV.

Newer LG TVs use `wss://TV_IP:3001`. Older sets may use `ws://TV_IP:3000`. The app tries both.

## Notes

- This app is independent and is not affiliated with LG Electronics.
- TV control uses LG’s local webOS remote protocol. Firmware updates can change pairing behavior.
- Other TV brands can be added later behind the same remote screen. LG is the first fully supported platform.
